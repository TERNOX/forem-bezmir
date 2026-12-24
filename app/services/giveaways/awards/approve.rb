module Giveaways
  module Awards
    # A moderator has checked a held prize: the member gets it. The accounts it was
    # held for don't stop them again in this giveaway (ClearedPairs).
    class Approve
      # @return [String, nil] why it was not done
      def self.call(award:, actor:)
        approved = nil
        error = Giveaways.exclusively(award.giveaway, award.user, actor) do |giveaway|
          current = giveaway.awards.lock.find(award.id)
          problem = HeldPrize.problem_with(current) || HeldPrize.member_problem(current.user)
          next problem if problem

          now = Time.current
          manual = current.item.manual?
          # Whoever was told about the check is told anew when it is a gift to send.
          current.update!(status: manual ? "pending" : "delivered", delivered_at: (now unless manual),
                          reviewed_by: actor, reviewed_at: now, fulfilment_notified_at: nil)
          Log.call("award_approved", giveaway: giveaway, user: current.user, actor: actor, award: current,
                                     item: current.item)
          approved = current
          nil
        end
        if approved
          DeliverAwardWorker.queue(approved)
          Notifications::GiveawayAwardWorker.queue(approved, "approved")
        end
        error
      end
    end
  end
end
