module Giveaways
  module Raffle
    # The member takes part in the draw. Repeating it changes nothing.
    class Enter < MemberAction
      # @param fingerprint [Fingerprint, nil] where the request comes from
      def initialize(fingerprint: nil, **options)
        super(**options)
        @fingerprint = fingerprint
      end

      private

      attr_reader :fingerprint

      def perform
        return refuse_ineligible unless eligibility.eligible?
        # Also a prize that was taken back: the draw would skip them (Giveaway#entrants_without_prize).
        return refuse(:already_won) if giveaway.awards.counted.exists?(user_id: user.id)

        start unless participation
        return Result.new if participation.entered_at

        # What a second account looks like is only noted here, for whoever runs the
        # raffle. What counts is decided in the draw.
        participation.update!(entered_at: Time.current, flags: Signals.new(giveaway, user, fingerprint).to_h)
        log("raffle_entered")
        Result.new
      end
    end
  end
end
