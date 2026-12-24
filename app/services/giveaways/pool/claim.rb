module Giveaways
  module Pool
    # The member takes one of the offered games: a free one, or one for credits when
    # the free ones are used up.
    class Claim < MemberAction
      # @param fingerprint [Fingerprint, nil] where the request comes from
      # @param pay [Boolean] did the member agree to pay? Without it nothing is ever
      #   charged, also when the free games were used up in another tab. With it a game
      #   is still free as long as there is a free one left.
      # @param expected_cost [Integer, nil] the price the member saw
      def initialize(item_id:, fingerprint: nil, pay: false, expected_cost: nil, **options)
        super(**options)
        @item_id = item_id
        @fingerprint = fingerprint
        @pay = pay
        @expected_cost = expected_cost
      end

      # The email goes out once the award is saved for good. A repeated claim
      # brings the same award; the worker sends only one email.
      def call
        super.tap { |result| DeliverAwardWorker.queue(result.award) if result.award }
      rescue Credits::NotEnough
        refuse(:not_enough_credits)
      end

      private

      attr_reader :item_id, :fingerprint, :pay, :expected_cost

      def perform
        # A double click or a retry after a lost answer. Checked first: the
        # member's own pick may have been the last game of the giveaway.
        award = own_awards.find_by(giveaway_item_id: item_id)
        return Result.new(award: award) if award
        return sold_out if offered? && eligibility.reason == :exhausted
        return refuse_ineligible unless eligibility.eligible?

        current = allowance
        error = refusal(current)
        return refuse(error) if error

        signals = Signals.new(giveaway, user, fingerprint)
        signals.lock!
        return refuse_duplicate(signals) if signals.verdict == :refuse

        return on_hold if current_offer.held_by_others?(item_id)

        unit = take_unit
        return sold_out unless unit

        award = Awards::Give.call(unit: unit, user: user, source: "pick", signals: signals, actor: user)
        Credits.spend(award, giveaway.credit_award_cost) unless current.free_left?
        allowance.limit_reached? ? current_offer.clear! : refresh_offer
        Result.new(award: award)
      end

      # @return [Symbol, nil] why the member can't have this game, by the rules of the pool
      def refusal(current)
        paying = !current.free_left?
        return :limit_reached if paying && !(pay && current.purchases_left.positive?)
        return :not_offered unless offered?
        return :extra_not_open_yet if !current.first_game? && current.extra_opens_at

        :price_changed if paying && expected_cost != giveaway.credit_award_cost
      end

      def refuse_duplicate(signals)
        Awards::Give.refuse(giveaway: giveaway, user: user, signals: signals, actor: user,
                            item: giveaway.items.find_by(id: item_id))
        refuse(:duplicate_suspected)
      end

      def own_awards
        giveaway.awards.current.where(user_id: user.id)
      end

      def offered?
        participation.present? && participation.offer_item_ids.include?(item_id)
      end

      # Somebody was faster, or the prize was switched off: other cards instead.
      def sold_out
        refresh_offer
        refuse(:sold_out)
      end

      # The time to choose ran out, and now the game is on somebody else's cards.
      def on_hold
        refresh_offer
        refuse(:on_hold)
      end

      # A free unit nobody else is taking right now. If all of them are being
      # taken, waits: "sold out" is final only when those requests succeed.
      def take_unit
        # Locked, so that the prize is not switched off or renamed in between.
        item = giveaway.items.active.lock("FOR SHARE").find_by(id: item_id)
        return unless item

        free = item.units.available.order(:id)
        free.lock("FOR UPDATE SKIP LOCKED").first || free.lock.first
      end
    end
  end
end
