module Giveaways
  # Keeps a member out of one giveaway. Prizes they already have stay theirs until
  # somebody takes them back.
  module Block
    module_function

    # Works also for a member who has not opened the giveaway yet.
    def add(giveaway:, user:, actor:, reason: nil)
      change(giveaway, user, actor) do |participation|
        next if participation.blocked?

        reason = reason.to_s.strip.first(200).presence
        participation.update!(blocked_at: Time.current, blocked_by: actor, blocked_reason: reason)
        ["member_blocked", { reason: reason }]
      end
    end

    def remove(giveaway:, user:, actor:)
      change(giveaway, user, actor) do |participation|
        next unless participation.blocked?

        participation.update!(blocked_at: nil, blocked_by: nil, blocked_reason: nil)
        ["member_unblocked", {}]
      end
    end

    def change(giveaway, user, actor)
      Giveaways.exclusively(giveaway, user, actor) do |current|
        participation = current.participations.find_or_create_by!(user_id: user.id)
        action, details = yield participation.lock!
        Log.call(action, giveaway: current, user: user, actor: actor, **details) if action
      end
    end
  end
end
