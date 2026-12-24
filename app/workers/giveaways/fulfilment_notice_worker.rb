module Giveaways
  # Asks whoever handles the giveaway to send a gift by hand, and again when the
  # winner has changed the note since. Queued by TickWorker only.
  class FulfilmentNoticeWorker
    include Sidekiq::Job
    include EmailClaim

    sidekiq_options queue: :mailers, retry: 3, dead: false

    def perform(award_id)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      award = GiveawayAward.awaiting_notice.find_by(id: award_id)
      return unless award&.giveaway&.notification_email

      sent = send_once(award, :fulfilment_notified_at) { GiveawayMailer.fulfilment_needed(award.id) }
      log_email("fulfilment_requested", award) if sent
    end
  end
end
