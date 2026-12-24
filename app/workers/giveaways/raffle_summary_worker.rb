module Giveaways
  # Tells whoever runs a raffle how it ended: one email for every closing time. The
  # line in the log is the claim: of two jobs only one writes it.
  class RaffleSummaryWorker
    include Sidekiq::Job

    sidekiq_options queue: :mailers, retry: 3, dead: false

    # Call it after the transaction of the draw. TickWorker queues it again when it
    # got lost.
    def self.queue(giveaway)
      perform_async(giveaway.id)
    rescue StandardError => e
      Honeybadger.notify(e)
    end

    def perform(giveaway_id)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      claim = claim_for(giveaway_id)
      sent = GiveawayMailer.raffle_summary(giveaway_id).deliver_now if claim
    ensure
      # Also when Sidekiq stops the job in the middle, which no rescue would see.
      GiveawayEvent.where(id: claim.id).delete_all if claim && !sent
    end

    private

    # @return [GiveawayEvent, nil] nil when there is nothing to send
    def claim_for(giveaway_id)
      Giveaway.transaction do
        # Look only after the lock: the other job may have written its line meanwhile.
        Giveaway.lock.find_by(id: giveaway_id)
        giveaway = Giveaway.waiting_for_summary.find_by(id: giveaway_id)
        Log.call("raffle_summary_sent", giveaway: giveaway) if giveaway&.notification_email
      end
    end
  end
end
