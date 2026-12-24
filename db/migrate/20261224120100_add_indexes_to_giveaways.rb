class AddIndexesToGiveaways < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    add_index :giveaways, :slug, unique: true, algorithm: :concurrently, if_not_exists: true
    add_index :giveaways, %i[status closes_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaways, :created_by_id, algorithm: :concurrently, if_not_exists: true

    add_index :giveaway_items, %i[giveaway_id position], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_items, %i[giveaway_id steam_app_id], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_items, :game_id, algorithm: :concurrently, if_not_exists: true

    add_index :giveaway_units, %i[giveaway_item_id status id], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_units, %i[giveaway_id status], algorithm: :concurrently, if_not_exists: true
    # The same key can't be loaded twice, in any giveaway.
    add_index :giveaway_units, :code_digest, unique: true, where: "code_digest IS NOT NULL",
                                             algorithm: :concurrently, if_not_exists: true

    add_index :giveaway_events, %i[giveaway_id created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_events, %i[user_id created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_events, %i[action created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_events, :actor_id, algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_events, :created_at, algorithm: :concurrently, if_not_exists: true

    add_index :settings_giveaways, %i[var subforem_id], unique: true, algorithm: :concurrently, if_not_exists: true
    add_index :settings_giveaways, :subforem_id, algorithm: :concurrently, if_not_exists: true
  end
end
