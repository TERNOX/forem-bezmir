module Giveaways
  # Asks whoever handles the giveaway to send a gift by hand, and again when the
  # winner has changed the note since. Queued by TickWorker only.
  class FulfilmentNoticeWorker
    include Sidekiq::Job
    include EmailClaim
    include EmailGivesUp

    sidekiq_options queue: :mailers, retry: 3, dead: false

    def perform(award_id)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      award = GiveawayAward.awaiting_notice.find_by(id: award_id)
      return unless award&.giveaway&.notification_email

      sent = send_once(award, :fulfilment_notified_at) { GiveawayMailer.fulfilment_needed(award.id) }
      log_email("fulfilment_requested", award) if sent
    end

    def give_up(award_id)
      award = GiveawayAward.awaiting_notice.find_by(id: award_id)
      return unless award

      Giveaways.exclusively(award.giveaway, award.user) do |giveaway|
        current = giveaway.awards.awaiting_notice.lock.find_by(id: award_id)
        next unless current && too_long?(EmailFailures.gift_since(current))
        next if EmailFailures.about_gifts([current]).any?

        Log.call(EmailFailures::GIFT, giveaway: giveaway, user: award.user, award: current, item: current.item)
      end
    end
  end
end
