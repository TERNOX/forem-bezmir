module Giveaways
  module Pool
    # The cards a member chooses from. They are on the participation, so a reload or
    # another device shows the same ones.
    #
    # For a few minutes (Giveaway#offer_hold_minutes) they are kept for the member: a
    # hold on one key of every game on the cards. A game with two free keys can be held
    # by two members; whoever comes third gets it neither on a card nor to take. The time
    # starts when the cards change and never by itself, or somebody could keep games for
    # as long as they like. When it is over the cards stay, but others may get them too.
    #
    # Nothing is kept for somebody who can't take a game now anyway (they wait for the
    # next one or have too few credits), and with offer_hold_minutes 0 for nobody: such
    # cards may be gone by the time the member decides.
    #
    # Whoever changes cards or takes a game needs the lock of Pool::MemberAction.
    class Offer
      SIZE = 3

      # @param allowance [Allowance] of the same member
      def initialize(giveaway, participation, allowance)
        @giveaway = giveaway
        @participation = participation
        @allowance = allowance
      end

      def item_ids
        participation.offer_item_ids
      end

      # Games the member could take now. Whoever only looks at the cards sees also the
      # games that are kept for others.
      def candidates
        @candidates ||= can_hold? ? free_units.keys.reject { |id| held_by_others?(id) } : free_units.keys
      end

      # Games a reroll could bring.
      def others
        candidates - item_ids
      end

      # There is a key, but it is kept for somebody else.
      def held_by_others?(item_id)
        return false unless free_units.key?(item_id)
        return false if participation.holding? && item_ids.include?(item_id)

        free_units[item_id] <= holds_of_others.fetch(item_id, []).size
      end

      # Would #refresh! change anything?
      def stale?
        alive = item_ids & candidates
        alive.size < item_ids.size || (alive.size < SIZE && others.any?) || hold_due?
      end

      # Keeps every card that can still be taken in its place, replaces the others
      # and fills up to SIZE.
      #
      # @return [Boolean] whether the cards changed
      def refresh!
        return false if participation.offer_started? && !stale?

        alive = item_ids & candidates
        fresh = draw(SIZE - alive.size)
        cards = item_ids.filter_map { |id| alive.include?(id) ? id : fresh.shift } + fresh
        changed = !participation.offer_started? || cards != item_ids
        show!(cards)
        changed
      end

      # Other games instead of the cards. When fewer than SIZE are left, some of
      # the current cards stay: a reroll never leaves the member with less choice.
      # The caller charges for it.
      def reroll!
        fresh = draw(SIZE)
        show!(fresh + (item_ids & candidates).first(SIZE - fresh.size))
      end

      def clear!
        show!([])
      end

      # @return [Integer, nil] seconds the cards are still kept for the member
      def hold_seconds
        seconds_until(participation.offer_held_until) if kept? && participation.offer_held_until.future?
      end

      # The cards were kept, and the time is over.
      def hold_over?
        kept? && !participation.offer_held_until.future?
      end

      # There would be more games to show, or to reroll into, if others were not choosing
      # from them.
      #
      # @return [Integer, nil] seconds until the first of those games may become free
      def busy_seconds
        return if !can_hold? || others.any?

        waiting = free_units.keys.select { |id| held_by_others?(id) }
        ends = holds_of_others.values_at(*waiting).flatten.min
        seconds_until(ends + GiveawayParticipation::HOLD_GRACE) if ends
      end

      private

      attr_reader :giveaway, :participation, :allowance

      # Free keys of the games the member doesn't have yet: item id => how many.
      def free_units
        @free_units ||= begin
          own = giveaway.awards.current.where(user_id: participation.user_id).pluck(:giveaway_item_id)
          giveaway.available_units.group(:giveaway_item_id).count.except(*own)
        end
      end

      # Item id => when the holds of other members on it end.
      def holds_of_others
        @holds_of_others ||= begin
          holds = Hash.new { |hash, id| hash[id] = [] }
          held_offers.each { |item_ids, held_until| item_ids.each { |id| holds[id] << held_until } }
          holds
        end
      end

      def held_offers
        return [] unless giveaway.holds_offers?

        giveaway.participations.holding.where.not(user_id: participation.user_id)
          .pluck(:offer_item_ids, :offer_held_until)
      end

      def can_hold?
        return @can_hold if defined?(@can_hold)

        @can_hold = giveaway.holds_offers? && allowance.can_take_now?
      end

      # Cards from the time when the member could not take a game yet.
      def hold_due?
        can_hold? && item_ids.any? && participation.offer_held_until.nil?
      end

      def kept?
        can_hold? && item_ids.any? && participation.offer_held_until.present?
      end

      # 1 at least: the page asks again after so many.
      def seconds_until(time)
        [(time - Time.current).ceil, 1].max
      end

      # Every game has the same chance, whatever its number of keys; the ones the
      # member has already seen come only when the rest runs out.
      def draw(count)
        seen, unseen = others.shuffle(random: SecureRandom).partition do |id|
          participation.seen_item_ids.include?(id)
        end
        (unseen + seen).first(count)
      end

      # The games that were on the cards before are free for others at once.
      def show!(ids)
        now = Time.current
        participation.update!(offer_item_ids: ids, offer_drawn_at: now,
                              offer_held_until: (now + giveaway.offer_hold_minutes.minutes if ids.any? && can_hold?),
                              seen_item_ids: participation.seen_item_ids | ids)
        true
      end
    end
  end
end
