module Giveaways
  # Remembers from which devices and addresses a member took part in giveaways.
  module Sightings
    # More devices than a person has; whoever collects more only loses the oldest.
    MAX_COMPARED = 20

    module_function

    # Before the member's action and outside its transaction. Must never be the
    # reason why somebody can't take part.
    def record(user, fingerprint)
      now = Time.current
      rows = hashes(fingerprint).map do |kind, value_hash|
        { user_id: user.id, kind: kind, value_hash: value_hash, first_seen_at: now, last_seen_at: now }
      end
      return if rows.empty?

      GiveawaySighting.transaction(requires_new: true) do
        GiveawaySighting.upsert_all(rows, unique_by: %i[user_id kind value_hash], update_only: :last_seen_at)
      end
    rescue ActiveRecord::ActiveRecordError => e
      # Only the class: the message holds the hashes.
      Honeybadger.notify("Giveaways::Sightings: #{e.class}")
    end

    # Hashes of one kind a member was seen with, the latest first.
    def of(user, kind, since: nil)
      GiveawaySighting.where(user_id: user.id, kind: kind).where(last_seen_at: since..)
        .order(last_seen_at: :desc, id: :desc).limit(MAX_COMPARED).pluck(:value_hash)
    end

    # When two accounts become one: the one that stays was seen wherever the other one was.
    def move(from:, to:)
      rows = GiveawaySighting.where(user_id: from.id).map do |sighting|
        sighting.attributes.symbolize_keys.except(:id).merge(user_id: to.id)
      end
      return if rows.empty?

      GiveawaySighting.upsert_all(rows, unique_by: %i[user_id kind value_hash], on_duplicate: Arel.sql(<<~SQL.squish))
        first_seen_at = LEAST(giveaway_sightings.first_seen_at, EXCLUDED.first_seen_at),
        last_seen_at = GREATEST(giveaway_sightings.last_seen_at, EXCLUDED.last_seen_at)
      SQL
    end

    # In a fixed order, so that two requests of one member don't lock each other.
    def hashes(fingerprint)
      { "device" => fingerprint.device_hash, "ip" => fingerprint.ip_hash }.compact
    end
  end
end
