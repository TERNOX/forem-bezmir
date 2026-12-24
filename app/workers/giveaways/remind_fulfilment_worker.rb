module Giveaways
  # Once a day (config/schedule.yml): one email to every address where gifts have
  # been waiting to be sent, or held prizes to be checked, for too long.
  class RemindFulfilmentWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: false, lock: :until_executed, on_conflict: :log

    WAITING_TOO_LONG = 3.days
    # The member can't do anything about it and sees only "being checked".
    HELD_TOO_LONG = 1.day

    def perform
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?

      awards = GiveawayAward.pending.where(created_at: ..WAITING_TOO_LONG.ago)
        .or(GiveawayAward.held.where(created_at: ..HELD_TOO_LONG.ago))
        .where.not(user_id: nil).includes(giveaway: :created_by)
      awards.group_by { |award| award.giveaway.notification_email&.downcase }.each do |address, waiting|
        GiveawayMailer.fulfilment_reminder(address, waiting.map(&:id)).deliver_now if address
      rescue StandardError => e
        # The others still get theirs, and this one is tried again tomorrow.
        Honeybadger.notify(e)
      end
    end
  end
end
