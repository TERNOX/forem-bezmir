module Giveaways
  # Runs every 5 minutes and repairs what a lost job left behind.
  class TickWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: false, lock: :until_executed, on_conflict: :log

    # By then the first job has had its tries.
    EMAIL_OVERDUE = 2.minutes

    def perform
      return unless Settings::Giveaways.enabled

      UserRemoval.return_orphans
      GiveawayAward.awaiting_key_email.where(delivered_at: ..EMAIL_OVERDUE.ago).ids.each do |id|
        DeliverAwardWorker.perform_async(id)
      end
    end
  end
end
