module Giveaways
  # The only writer of the giveaway log (GiveawayEvent).
  #
  #   Giveaways::Log.call("keys_imported", giveaway: giveaway, actor: current_user, keys: 10)
  #
  # `data` holds counts, titles, reasons and attribute names. Never a key or a
  # gift message: names that suggest one are refused.
  module Log
    SECRET_NAMES = /code|secret|message|digest/i

    module_function

    def call(action, **details)
      GiveawayEvent.create!(line(action, **details))
    end

    # The same event for many members, in one statement.
    #
    # @param rows [Array<Hash>] what is different in each line
    def many(action, rows:, **details)
      return if rows.empty?

      now = Time.current
      GiveawayEvent.insert_all!(rows.map { |row| { **line(action, **details, **row), created_at: now } })
    end

    def line(action, giveaway:, user: nil, actor: nil, award: nil, item: nil, **data)
      if (name = data.keys.detect { |key| key.match?(SECRET_NAMES) })
        raise ArgumentError, "Giveaway log data must not contain keys or messages (got #{name})"
      end

      {
        action: action,
        giveaway_id: giveaway&.id,
        giveaway_item_id: item&.id,
        giveaway_award_id: award&.id,
        user_id: user&.id, user_label: label(user),
        actor_id: actor&.id, actor_label: label(actor),
        data: { giveaway_title: giveaway&.title, item_title: item&.title }.compact.merge(data)
      }
    end

    def label(user)
      "@#{user.username}" if user
    end
  end
end
