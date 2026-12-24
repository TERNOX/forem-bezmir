module Notifications
  # Fork-only: see Notifications::GiveawayAwards.
  class GiveawayAwardWorker
    include Sidekiq::Job

    sidekiq_options queue: :medium_priority, retry: 10

    # Call it after the transaction that changed the award. The change is done, so a
    # queue that is down must not turn it into an error.
    def self.queue(award, action)
      perform_async(award.id, action)
    rescue StandardError => e
      Honeybadger.notify(e)
    end

    def perform(award_id, action)
      award = GiveawayAward.find_by(id: award_id)
      Notifications::GiveawayAwards::Send.call(award, action) if award
    end
  end
end
