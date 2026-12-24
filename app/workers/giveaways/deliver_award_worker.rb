module Giveaways
  # Sends the winner the email about their key, once, however often it is queued
  # or runs at the same time: #claim lets only one run through. When sending
  # fails the claim is given back and Sidekiq tries again; after the last try,
  # or if the job got lost, TickWorker queues it anew.
  class DeliverAwardWorker
    include Sidekiq::Job

    sidekiq_options queue: :mailers, retry: 3, dead: false

    # Call it after the transaction that saved the award. The member already has
    # the prize, so a queue that is down must not turn that into an error.
    def self.queue(award)
      perform_async(award.id) if award.delivered? && award.delivery_emailed_at.nil?
    rescue StandardError => e
      Honeybadger.notify(e)
    end

    def perform(award_id)
      return unless Settings::Giveaways.enabled && ForemInstance.smtp_enabled?
      return unless GiveawayAward.awaiting_key_email.exists?(award_id) && claim(award_id)

      log(GiveawayAward.find(award_id)) if deliver(award_id)
    end

    private

    # In one statement without joins: of two at the same time one updates no row.
    def claim(award_id)
      GiveawayAward.delivered.where(id: award_id, delivery_emailed_at: nil)
        .update_all(delivery_emailed_at: Time.current) == 1
    end

    # The claim is given back also when Sidekiq stops the job in the middle, which
    # no rescue would see.
    #
    # @return [Mail::Message, nil] nil when the prize was taken back in the meantime
    def deliver(award_id)
      message = GiveawayMailer.award_delivered(award_id).deliver_now
      finished = true
      message
    ensure
      GiveawayAward.where(id: award_id).update_all(delivery_emailed_at: nil) unless finished
    end

    def log(award)
      Giveaway.transaction do
        Giveaways.lock_users(award.user)
        Log.call("winner_email_sent", giveaway: award.giveaway, user: award.user, award: award, item: award.item)
      end
    end
  end
end
