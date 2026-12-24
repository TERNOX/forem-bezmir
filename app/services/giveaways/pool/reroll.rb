module Giveaways
  module Pool
    # Three other games instead of the ones on the screen.
    class Reroll < MemberAction
      # @param rerolls_used [Integer] the number the member's page shows. When it
      #   is out of date (double click, retry, another tab) nothing is spent, and
      #   the answer brings the current cards.
      def initialize(rerolls_used:, **options)
        super(**options)
        @seen_rerolls_used = rerolls_used
      end

      private

      def perform
        return refuse_ineligible unless eligibility.eligible?
        return refuse(:limit_reached) if participation && allowance.limit_reached?
        return refuse(:no_offer) if participation.nil? || participation.offer_item_ids.empty?
        return Result.new if @seen_rerolls_used != participation.rerolls_used
        return refuse(:no_rerolls) unless allowance.rerolls_left_today.positive?

        offer = current_offer
        return refuse(offer.busy_seconds ? :others_busy : :no_other_games) if offer.others.empty?

        offer.reroll!
        spend
        log("rerolled", cards: titles(offer.item_ids), number: participation.rerolls_used)
        Result.new
      end

      def spend
        today = Allowance.today
        participation.update!(rerolls_used: participation.rerolls_used + 1, rerolls_used_on: today,
                              rerolls_used_that_day: participation.rerolls_used_on_day(today) + 1)
      end
    end
  end
end
