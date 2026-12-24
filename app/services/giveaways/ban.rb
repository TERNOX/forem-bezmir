module Giveaways
  # Keeps a member out of all giveaways, and lets them back in. Prizes they already
  # have stay theirs until somebody takes them back.
  module Ban
    module_function

    # @return [String, nil] why it was not done
    def add(user:, actor:, reason: nil)
      reason = reason.to_s.strip.first(GiveawayBan::REASON_LENGTH).presence
      GiveawayBan.transaction(requires_new: true) do
        Giveaways.lock_users(user, actor)
        GiveawayBan.create!(user: user, created_by: actor, reason: reason)
        Log.call("member_banned", giveaway: nil, user: user, actor: actor, reason: reason)
      end
      nil
    rescue ActiveRecord::RecordNotUnique
      "@#{user.username} is already banned."
    end

    # @param ban [GiveawayBan] somebody else may have lifted it already
    def lift(ban:, actor:)
      GiveawayBan.transaction do
        Giveaways.lock_users(ban.user, actor)
        next unless GiveawayBan.where(id: ban.id).delete_all == 1

        Log.call("member_unbanned", giveaway: nil, user: ban.user, actor: actor)
      end
    end
  end
end
