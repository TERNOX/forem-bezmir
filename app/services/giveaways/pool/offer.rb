module Giveaways
  module Pool
    # The cards a member chooses from. They are kept on the participation, so a
    # reload or another device shows the same ones. An offer reserves nothing:
    # a card may be gone by the time the member decides.
    class Offer
      SIZE = 3

      def initialize(giveaway, participation)
        @giveaway = giveaway
        @participation = participation
      end

      def item_ids
        participation.offer_item_ids
      end

      # Games the member could take now.
      def candidates
        @candidates ||= giveaway.items.active
          .where(id: giveaway.units.available.select(:giveaway_item_id))
          .where.not(id: giveaway.awards.current.where(user_id: participation.user_id).select(:giveaway_item_id))
          .ids
      end

      # Games a reroll could bring.
      def others
        candidates - item_ids
      end

      # Would #refresh! change anything?
      def stale?
        alive = item_ids & candidates
        alive.size < item_ids.size || (alive.size < SIZE && others.any?)
      end

      # Keeps every card that can still be taken in its place, replaces the others
      # and fills up to SIZE.
      #
      # @return [Boolean] whether the cards changed
      def refresh!
        return false if participation.offer_started? && !stale?

        alive = item_ids & candidates
        fresh = draw(SIZE - alive.size)
        show!(item_ids.filter_map { |id| alive.include?(id) ? id : fresh.shift } + fresh)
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

      private

      attr_reader :giveaway, :participation

      # Every game has the same chance, whatever its number of keys; the ones the
      # member has already seen come only when the rest runs out.
      def draw(count)
        seen, unseen = others.shuffle(random: SecureRandom).partition do |id|
          participation.seen_item_ids.include?(id)
        end
        (unseen + seen).first(count)
      end

      def show!(ids)
        participation.update!(offer_item_ids: ids, offer_drawn_at: Time.current,
                              seen_item_ids: participation.seen_item_ids | ids)
        true
      end
    end
  end
end
