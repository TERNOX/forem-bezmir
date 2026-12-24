# Fork-only feature: game key giveaways, protection against one person taking
# several prizes with several accounts.
# Indexes live in 20261224180100 (added concurrently).
class CreateGiveawaySightingsAndBans < ActiveRecord::Migration[8.0]
  def up
    # From which devices and addresses a member took part. Keyed hashes only, the
    # address itself is never stored (Giveaways::Fingerprint).
    create_table :giveaway_sightings do |t| # rubocop:disable Rails/CreateTableWithTimestamps
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :kind, null: false
      t.string :value_hash, null: false
      t.datetime :first_seen_at, null: false
      t.datetime :last_seen_at, null: false

      t.check_constraint "kind IN ('ip', 'device')", name: "giveaway_sightings_kind_check"
    end

    # Members who can't take part in any giveaway.
    create_table :giveaway_bans do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :reason
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.datetime :created_at, null: false
    end

    # Next to ip_hash and device_hash: tells who a prize went to after the account is deleted.
    add_column :giveaway_awards, :email_hash, :string
  end

  def down
    safety_assured { remove_column :giveaway_awards, :email_hash }
    drop_table :giveaway_bans
    drop_table :giveaway_sightings
  end
end
