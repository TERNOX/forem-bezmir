module Giveaways
  module Awards
    # A moderator found that a held prize was taken with a second account: the prize
    # goes back to the unused ones, the credits it cost to the member, and the account
    # can't take part in this giveaway any more.
    class Reject
      BLOCK_REASON = "Second account of another participant".freeze

      # @param reason [String, nil] shown to the member instead of the usual words
      # @param ban [Boolean] also keep the account out of all other giveaways; the
      #   caller makes sure that the actor may do that
      # @return [String, nil] why it was not done
      def self.call(award:, actor:, reason: nil, ban: false)
        rejected = nil
        error = Giveaways.exclusively(award.giveaway, award.user, actor) do |giveaway|
          current = giveaway.awards.lock.find(award.id)
          problem = HeldPrize.problem_with(current)
          next problem if problem

          reason = reason.to_s.strip.first(GiveawayAward::REVOKE_REASON_LENGTH).presence || "not_approved"
          current.assign_attributes(reviewed_by: actor, reviewed_at: Time.current)
          current.take_back!(reason: reason, actor: actor)
          Log.call("award_rejected", giveaway: giveaway, user: current.user, actor: actor, award: current,
                                     item: current.item, reason: reason)
          Block.add(giveaway: giveaway, user: current.user, actor: actor, reason: BLOCK_REASON)
          Ban.add(user: current.user, actor: actor, reason: BLOCK_REASON) if ban
          Credits.refund([current], actor: actor)
          rejected = current
          nil
        end
        Notifications::GiveawayAwardWorker.queue(rejected, "rejected") if rejected
        error
      end
    end
  end
end
