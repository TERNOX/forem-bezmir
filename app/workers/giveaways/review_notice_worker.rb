module Giveaways
  # Tells whoever handles a giveaway that prizes are held and wait for a decision:
  # one email about all of them. Queued by TickWorker only.
  class ReviewNoticeWorker
    include Sidekiq::Job
    include EmailClaim

    sidekiq_options queue: :mailers, retry: 3, dead: false

    def perform(giveaway_id)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      giveaway = Giveaway.find_by(id: giveaway_id)
      awards = GiveawayAward.awaiting_review_notice.where(giveaway_id: giveaway_id).to_a
      return unless giveaway&.notification_email && awards.any?

      sent = send_once(awards, :fulfilment_notified_at) { GiveawayMailer.review_needed(giveaway.id) }
      Log.call("review_requested", giveaway: giveaway, prizes: awards.size) if sent
    end
  end
end
