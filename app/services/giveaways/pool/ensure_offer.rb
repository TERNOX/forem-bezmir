module Giveaways
  module Pool
    # Gives the member three games to choose from. Repeating it changes nothing,
    # except that cards which can't be taken any more are replaced for free.
    class EnsureOffer < MemberAction
      private

      def perform
        return refuse_ineligible unless eligibility.eligible?

        start unless participation
        return refuse(:limit_reached) if allowance.limit_reached?

        refresh_offer
        Result.new
      end

      # Two first requests at once: the second one waits here and finds the row.
      def start
        GiveawayParticipation.insert({ giveaway_id: giveaway.id, user_id: user.id },
                                     unique_by: %i[giveaway_id user_id])
        lock_participation
      end
    end
  end
end
