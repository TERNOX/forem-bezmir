# Fork-only feature: game key giveaways ("pool" and "raffle"). Members, awards
# and duplicate-account signals get their own tables in later migrations.
# Indexes live in 20261224120100_add_indexes_to_giveaways (added concurrently).
class CreateGiveaways < ActiveRecord::Migration[8.0]
  # rubocop:disable Metrics/BlockLength
  def change
    create_table :giveaways do |t|
      t.string :kind, null: false
      t.string :title, null: false
      t.string :slug, null: false
      t.text :description_markdown
      t.text :description_html
      t.string :banner_image
      t.string :status, null: false, default: "draft"
      t.datetime :published_at
      t.datetime :cancelled_at
      t.datetime :opens_at
      t.datetime :closes_at
      t.datetime :drawn_at
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false

      # Who may take part
      t.integer :min_reputation, null: false, default: 10
      t.boolean :require_account_before_start, null: false, default: true
      t.datetime :account_cutoff_at
      t.boolean :allow_staff, null: false, default: false
      t.boolean :show_winners, null: false, default: true
      t.string :duplicate_policy, null: false, default: "hold"
      t.boolean :hold_on_ip_match, null: false, default: false
      t.string :notify_email

      # Pool rules
      t.integer :base_rerolls, null: false, default: 0
      t.integer :base_awards, null: false, default: 1
      t.jsonb :tiers, null: false, default: []
      t.string :reroll_reset, null: false, default: "never"
      t.integer :reroll_daily_cap, default: 2
      t.integer :extra_awards_delay_hours, null: false, default: 24
      t.integer :credit_award_cost
      t.integer :credit_awards_max, null: false, default: 1
      t.string :pool_visibility, null: false, default: "counts"
      t.timestamps

      t.check_constraint "kind IN ('pool', 'raffle')", name: "giveaways_kind_check"
      t.check_constraint "status IN ('draft', 'published', 'cancelled')", name: "giveaways_status_check"
      t.check_constraint "duplicate_policy IN ('log', 'hold', 'block')", name: "giveaways_duplicate_policy_check"
      t.check_constraint "reroll_reset IN ('never', 'daily')", name: "giveaways_reroll_reset_check"
      t.check_constraint "pool_visibility IN ('counts', 'titles', 'hidden')", name: "giveaways_pool_visibility_check"
      t.check_constraint "min_reputation >= 0", name: "giveaways_min_reputation_check"
      t.check_constraint "base_rerolls BETWEEN 0 AND 20", name: "giveaways_base_rerolls_check"
      t.check_constraint "base_awards BETWEEN 1 AND 5", name: "giveaways_base_awards_check"
      t.check_constraint "reroll_daily_cap >= 0", name: "giveaways_reroll_daily_cap_check"
      t.check_constraint "extra_awards_delay_hours >= 0", name: "giveaways_extra_awards_delay_hours_check"
      t.check_constraint "credit_award_cost > 0", name: "giveaways_credit_award_cost_check"
      t.check_constraint "credit_awards_max BETWEEN 0 AND 5", name: "giveaways_credit_awards_max_check"
    end

    create_table :giveaway_items do |t|
      t.references :giveaway, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :title, null: false
      t.string :delivery, null: false, default: "key"
      t.string :platform, null: false, default: "steam"
      t.bigint :steam_app_id
      t.string :store_url
      t.references :game, foreign_key: { on_delete: :nullify }, index: false
      t.string :image
      t.string :note
      t.string :winner_prompt
      t.integer :position, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.string :metadata_status, null: false, default: "pending"
      t.timestamps

      t.check_constraint "delivery IN ('key', 'manual')", name: "giveaway_items_delivery_check"
      t.check_constraint "platform IN ('steam', 'gog', 'epic', 'xbox', 'playstation', 'switch', 'other')",
                         name: "giveaway_items_platform_check"
      t.check_constraint "metadata_status IN ('pending', 'ok', 'failed', 'skipped')",
                         name: "giveaway_items_metadata_status_check"
    end

    # One row per deliverable: a key, or one hand-delivered gift (no code).
    create_table :giveaway_units do |t|
      t.references :giveaway, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :giveaway_item, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :status, null: false, default: "available"
      t.text :encrypted_code
      t.string :code_digest
      t.string :code_hint
      t.datetime :assigned_at
      t.string :void_reason
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.timestamps

      t.check_constraint "status IN ('available', 'assigned', 'void')", name: "giveaway_units_status_check"
      # A stored key always has its digest, or the "same key twice" index would miss it.
      t.check_constraint "(encrypted_code IS NULL) = (code_digest IS NULL)", name: "giveaway_units_code_digest_check"
    end

    # Append-only log. Keeps names, so it stays readable after deletions.
    create_table :giveaway_events do |t|
      t.references :giveaway, foreign_key: { on_delete: :nullify }, index: false
      t.bigint :giveaway_item_id
      t.bigint :giveaway_award_id
      t.references :user, foreign_key: { on_delete: :nullify }, index: false
      t.references :actor, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.string :user_label
      t.string :actor_label
      t.string :action, null: false
      t.jsonb :data, null: false, default: {}
      t.datetime :created_at, null: false
    end

    create_table :settings_giveaways do |t|
      t.string :var, null: false
      t.text :value
      t.bigint :subforem_id
      t.timestamps
    end
  end
  # rubocop:enable Metrics/BlockLength
end
