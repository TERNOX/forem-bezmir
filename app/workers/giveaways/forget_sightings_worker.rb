module Giveaways
  # Once a day (config/schedule.yml): forgets devices and addresses nobody has used
  # in giveaways for longer than the settings allow. Also while giveaways are
  # switched off: the promise to delete them holds anyway.
  class ForgetSightingsWorker
    include Sidekiq::Job

    sidekiq_options queue: :low_priority, retry: false, lock: :until_executed, on_conflict: :log

    BATCH = 1000
    HASHES = %i[ip_hash device_hash email_hash].freeze

    def perform
      old = ..Settings::Giveaways.fingerprint_retention_days.days.ago
      GiveawaySighting.where(last_seen_at: old).in_batches(of: BATCH).delete_all
      awards = GiveawayAward.where(created_at: old)
      HASHES.map { |hash| awards.where.not(hash => nil) }.reduce(:or)
        .in_batches(of: BATCH).update_all(HASHES.index_with(nil))
    end
  end
end
