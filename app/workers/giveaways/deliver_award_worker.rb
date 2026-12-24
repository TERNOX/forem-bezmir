module Giveaways
  # Writes to the winner: here is your key, your gift will be sent, your gift was
  # sent. Once for every status, see EmailClaim. When sending fails Sidekiq tries
  # again; after the last try, or if the job got lost, TickWorker queues it anew.
  class DeliverAwardWorker
    include Sidekiq::Job
    include EmailClaim

    sidekiq_options queue: :mailers, retry: 3, dead: false

    # Call it after the transaction that saved the award. The member already has
    # the prize, so a queue that is down must not turn that into an error.
    def self.queue(award)
      perform_async(award.id) if (award.delivered? || award.pending?) && award.delivery_emailed_at.nil?
    rescue StandardError => e
      Honeybadger.notify(e)
    end

    # The same email once more, however often the button is pressed meanwhile.
    def self.queue_again(award)
      perform_async(award.id, award.delivery_emailed_at&.iso8601(6))
    end

    def perform(award_id, last_emailed_at = nil)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      award = GiveawayAward.emailable.find_by(id: award_id)
      return unless award

      sent = send_once(award, :delivery_emailed_at, previous: last_emailed_at) { GiveawayMailer.for_winner(award) }
      log_email("winner_email_sent", award) if sent
    end
  end
end
