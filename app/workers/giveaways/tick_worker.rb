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
      # Emails that can't go out now wait, without a job every 5 minutes for each of
      # them. The ones that failed for a whole day wait for a person (EmailFailures).
      return unless ForemInstance.smtp_enabled?

      awards_to_email.each { |id| DeliverAwardWorker.perform_async(id) }
      gifts_to_ask_about.each { |id| FulfilmentNoticeWorker.perform_async(id) }
      giveaways_to_review.each { |id| ReviewNoticeWorker.perform_async(id) }
      raffles_to_sum_up.each { |id| RaffleSummaryWorker.perform_async(id) }
    end

    def awards_to_email
      awards = GiveawayAward.awaiting_email
        .where("COALESCE(giveaway_awards.delivered_at, giveaway_awards.created_at) <= ?", EMAIL_OVERDUE.ago).to_a
      awards.map(&:id) - EmailFailures.to_winners(awards).to_a
    end

    def gifts_to_ask_about
      gifts = GiveawayAward.awaiting_notice.where(updated_at: ..NOTE_PAUSE.ago).includes(giveaway: :created_by).to_a
      reachable = with_address(gifts.map(&:giveaway))
      gifts.select! { |award| reachable.include?(award.giveaway) }
      gifts.map(&:id) - EmailFailures.about_gifts(gifts).to_a
    end

    # By the log: the prizes of the last email may be decided by now.
    def giveaways_to_review
      told = GiveawayEvent.where(action: "review_requested", created_at: REVIEW_PAUSE.ago..).where.not(giveaway_id: nil)
      held = GiveawayAward.awaiting_review_notice.where.not(giveaway_id: told.select(:giveaway_id))
      giveaways = with_address(Giveaway.where(id: held.select(:giveaway_id)).includes(:created_by))
      giveaways.map(&:id) - EmailFailures.about_reviews(giveaways).to_a
    end

    def raffles_to_sum_up
      drawn = Giveaway.waiting_for_summary.where(drawn_at: SUMMARY_TOO_LATE.ago..EMAIL_OVERDUE.ago)
      giveaways = with_address(drawn.includes(:created_by))
      giveaways.map(&:id) - EmailFailures.about_raffles(giveaways).to_a
    end

    # Without an address there is nobody to write to; the admin pages say so.
    def with_address(giveaways)
      giveaways.uniq.select(&:notification_email)
    end
  end
end
