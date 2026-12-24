module Giveaways
  # Sends one email about an award, or about several at once, however often its job
  # is queued or runs at the same time. The award's column with the time of the
  # email is the claim: of two jobs only one changes it.
  module EmailClaim
    private

    # @param awards [GiveawayAward, Array<GiveawayAward>] several have the same status
    # @param previous [String, nil] what the column holds now: nil for the first
    #   email, the time of the last one to send it again. A second click on "send
    #   again" brings the same time and finds it changed.
    # @yieldreturn [ActionMailer::MessageDelivery]
    # @return [Mail::Message, nil] nil when there was nothing to send
    def send_once(awards, column, previous: nil)
      awards = Array(awards)
      # In one statement without joins, and only while the email still fits the award.
      now = Time.current.floor(6)
      claimed = GiveawayAward.where(id: awards.map(&:id), status: awards.first.status).where(column => previous)
        .update_all(column => now).positive?
      return unless claimed

      sent = yield.deliver_now
    ensure
      # Also when Sidekiq stops the job in the middle, which no rescue would see.
      # The time tells our claim from one made for a newer email.
      if claimed && !sent
        GiveawayAward.where(id: awards.map(&:id)).where(column => now).update_all(column => previous)
      end
    end

    def log_email(action, award)
      Giveaway.transaction do
        Giveaways.lock_users(award.user)
        Log.call(action, giveaway: award.giveaway, user: award.user, award: award, item: award.item)
      end
    end
  end
end
