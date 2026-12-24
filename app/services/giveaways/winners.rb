module Giveaways
  # Who got what, for the public list on the page: the latest awards, without
  # deleted and restricted accounts and prizes a moderator is still checking.
  # Raffle::State has another limit and order.
  module Winners
    LIMIT = 30

    module_function

    # @param limit [Integer, nil] nil: all of them
    def call(giveaway, limit: LIMIT)
      return GiveawayAward.none unless giveaway.show_winners?

      restricted = User.joins(:roles).where(roles: { name: Access::BLOCKED_ROLES })
      giveaway.awards.where(status: %w[pending delivered]).where.not(user_id: nil)
        .where.not(user_id: restricted.select(:id))
        .includes(:user, :item).order(created_at: :desc, id: :desc).limit(limit)
    end
  end
end
