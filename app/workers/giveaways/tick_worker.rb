module Giveaways
  # Runs every 5 minutes: has raffles drawn, asks people to send the gifts members
  # have won and to check held prizes, and repairs what a lost job left behind.
  class TickWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: false, lock: :until_executed, on_conflict: :log

    # By then the first job has had its tries.
    EMAIL_OVERDUE = 2.minutes
    # Winners write their note right after the win, and correct it right after that:
    # the email waits for them to finish.
    NOTE_PAUSE = 2.minutes
    # Held prizes come in groups, mostly right after a giveaway opens: one email tells
    # about all of them, and the next one about the giveaway comes an hour later.
    REVIEW_PAUSE = 1.hour
    # An email about a raffle that ended long ago would only be confusing.
    SUMMARY_TOO_LATE = 1.week

    def perform
      return unless Settings::Giveaways.enabled

      # First: nothing below may keep the winners waiting. Also raffles that closed
      # while giveaways were switched off.
      Giveaway.awaiting_draw.order(:closes_at).ids.each { |id| DrawRaffleWorker.perform_async(id) }
      repair
    end

    private

    def repair
      UserRemoval.return_orphans
      GiveawayAward.awaiting_email
        .where("COALESCE(giveaway_awards.delivered_at, giveaway_awards.created_at) <= ?", EMAIL_OVERDUE.ago)
        .ids.each { |id| DeliverAwardWorker.perform_async(id) }
      GiveawayAward.awaiting_notice.where(updated_at: ..NOTE_PAUSE.ago)
        .ids.each { |id| FulfilmentNoticeWorker.perform_async(id) }
      giveaways_to_review.each { |id| ReviewNoticeWorker.perform_async(id) }
      Giveaway.waiting_for_summary.where(drawn_at: SUMMARY_TOO_LATE.ago..EMAIL_OVERDUE.ago)
        .ids.each { |id| RaffleSummaryWorker.perform_async(id) }
    end

    # By the log: the prizes of the last email may be decided by now.
    def giveaways_to_review
      told = GiveawayEvent.where(action: "review_requested", created_at: REVIEW_PAUSE.ago..).where.not(giveaway_id: nil)
      GiveawayAward.awaiting_review_notice.where.not(giveaway_id: told.select(:giveaway_id))
        .distinct.pluck(:giveaway_id)
    end
  end
end
