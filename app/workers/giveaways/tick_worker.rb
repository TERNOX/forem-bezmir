module Giveaways
  # Runs every 5 minutes: asks people to send the gifts members have won, and
  # repairs what a lost job left behind.
  class TickWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: false, lock: :until_executed, on_conflict: :log

    # By then the first job has had its tries.
    EMAIL_OVERDUE = 2.minutes
    # Winners write their note right after the win, and correct it right after that:
    # the email waits for them to finish.
    NOTE_PAUSE = 2.minutes

    def perform
      return unless Settings::Giveaways.enabled

      UserRemoval.return_orphans
      GiveawayAward.awaiting_email
        .where("COALESCE(giveaway_awards.delivered_at, giveaway_awards.created_at) <= ?", EMAIL_OVERDUE.ago)
        .ids.each { |id| DeliverAwardWorker.perform_async(id) }
      GiveawayAward.awaiting_notice.where(updated_at: ..NOTE_PAUSE.ago)
        .ids.each { |id| FulfilmentNoticeWorker.perform_async(id) }
    end
  end
end
