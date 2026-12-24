module Giveaways
  # Tells whoever runs a raffle how it ended: one email for every closing time. The
  # line in the log is the claim: of two jobs only one writes it.
  class RaffleSummaryWorker
    include Sidekiq::Job
    include EmailGivesUp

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

    def give_up(giveaway_id)
      return unless (found = Giveaway.waiting_for_summary.find_by(id: giveaway_id))

      Giveaways.exclusively(found) do |giveaway|
        next unless Giveaway.waiting_for_summary.exists?(giveaway_id) && too_long?(giveaway.updated_at)
        next if EmailFailures.about_raffles([giveaway]).any?

        Log.call(EmailFailures::SUMMARY, giveaway: giveaway)
      end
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
