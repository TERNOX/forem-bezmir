module Giveaways
  module Raffle
    # The member doesn't want to take part any more. The participation stays, or a
    # blocked member could leave and enter again.
    class Leave < MemberAction
      private

      # Also for a member who couldn't enter now, say after losing reputation.
      def perform
        reason = Eligibility.giveaway_reason(giveaway)
        return refuse_ineligible(reason) if reason
        return Result.new unless participation&.entered_at

        participation.update!(entered_at: nil)
        log("raffle_left")
        Result.new
      end
    end
  end
end
