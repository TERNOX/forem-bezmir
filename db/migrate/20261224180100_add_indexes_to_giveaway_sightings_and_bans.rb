class AddIndexesToGiveawaySightingsAndBans < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    add_index :giveaway_sightings, %i[user_id kind value_hash], unique: true,
                                                                algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_sightings, %i[kind value_hash], algorithm: :concurrently, if_not_exists: true
    # For the daily cleanup.
    add_index :giveaway_sightings, :last_seen_at, algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_bans, :user_id, unique: true, algorithm: :concurrently, if_not_exists: true
  end
end
