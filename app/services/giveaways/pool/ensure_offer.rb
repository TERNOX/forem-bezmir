module Giveaways
  module Pool
    # Gives the member three games to choose from. Repeating it changes nothing,
    # except that cards which can't be taken any more are replaced for free. There may
    # be fewer than three, or none, while other members are choosing from the rest.
    class EnsureOffer < MemberAction
      private

      def perform
        return refuse_ineligible unless eligibility.eligible?

        start unless participation
        return refuse(:limit_reached) if allowance.limit_reached?

        refresh_offer
        Result.new
      end
    end
  end
end
