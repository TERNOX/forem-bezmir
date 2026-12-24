module Giveaways
  # An account is being deleted, or was banished: prizes it was promised but has
  # not received go back to stock. Received ones stay given; when the account row
  # goes, the database clears their user and recipient_label tells who it was. The
  # hashes on the award tell the same person when they come back (Signals).
  #
  # A failure in one giveaway is reported and stops neither the others nor the
  # deletion of the account.
  module UserRemoval
    module_function

    # Before the account row is deleted.
    def call(user)
      each_giveaway(GiveawayAward.current.where(user_id: user.id), user) do |giveaway|
        awards = giveaway.awards.where(user_id: user.id)
        returned = return_undelivered(giveaway, awards, user)
        Log.call("user_removed", giveaway: giveaway, user: user, returned: returned, kept: awards.delivered.count)
      end
    end

    # After it is deleted: a game taken between the two steps, or one that .call
    # failed to return. Nobody will ever receive them. Safe to run at any time.
    def return_orphans
      each_giveaway(GiveawayAward.undelivered.where(user_id: nil)) do |giveaway|
        return_undelivered(giveaway, giveaway.awards.where(user_id: nil))
      end
    end

    # One transaction per giveaway, locked as described in Giveaways.
    def each_giveaway(awards, user = nil)
      awards.distinct.pluck(:giveaway_id).each do |giveaway_id|
        Giveaway.transaction(requires_new: true) do
          Giveaways.lock_users(user)
          yield Giveaway.lock.find(giveaway_id)
        end
      rescue StandardError => e
        Rails.logger.error("Giveaways::UserRemoval: giveaway #{giveaway_id}: #{e.class}")
        Honeybadger.notify(e)
      end
    end

    def return_undelivered(giveaway, awards, user = nil)
      awards.undelivered.order(:id).lock.each do |award|
        award.take_back!(reason: "account_removed")
        Log.call("award_revoked", giveaway: giveaway, user: user, award: award, item: award.item,
                                  recipient: award.recipient_label, reason: award.revoke_reason)
      end.size
    end
  end
end
