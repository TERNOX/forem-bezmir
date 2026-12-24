# Fork-only feature: game key giveaways, the member side: what a member sees and
# has spent in a giveaway, and which prize was given to whom.
# Indexes live in 20261224150100 (added concurrently).
class CreateGiveawayParticipationsAndAwards < ActiveRecord::Migration[8.0]
  # rubocop:disable Metrics/BlockLength
  def change
    create_table :giveaway_participations do |t|
      t.references :giveaway, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      # Raffle
      t.datetime :entered_at
      # Pool: the cards on the screen, in order, and everything shown before
      t.bigint :offer_item_ids, array: true, null: false, default: []
      t.datetime :offer_drawn_at
      t.bigint :seen_item_ids, array: true, null: false, default: []
      t.integer :rerolls_used, null: false, default: 0
      t.date :rerolls_used_on
      t.integer :rerolls_used_that_day, null: false, default: 0
      # Duplicate-account signals
      t.jsonb :flags, null: false, default: {}
      t.datetime :blocked_at
      t.string :blocked_reason
      t.references :blocked_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.timestamps
    end

    # Restrict: a prize somebody got can't disappear together with its giveaway.
    create_table :giveaway_awards do |t|
      t.references :giveaway, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :giveaway_item, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :giveaway_unit, null: false, foreign_key: { on_delete: :restrict }, index: false
      # Null after the account is deleted; the label stays.
      t.references :user, foreign_key: { on_delete: :nullify }, index: false
      t.string :recipient_label
      t.integer :slot, null: false, default: 1
      t.string :source, null: false
      t.string :status, null: false
      t.integer :paid_credits, null: false, default: 0
      t.text :winner_note
      t.text :encrypted_admin_message
      t.jsonb :signals, null: false, default: {}
      t.string :ip_hash
      t.string :device_hash
      t.string :hold_reason
      t.references :reviewed_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.datetime :reviewed_at
      t.datetime :delivered_at
      t.datetime :delivery_emailed_at
      t.datetime :fulfilment_notified_at
      t.references :fulfilled_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.datetime :revealed_at
      t.datetime :revoked_at
      t.references :revoked_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: false
      t.string :revoke_reason
      t.timestamps

      t.check_constraint "status IN ('held', 'pending', 'delivered', 'revoked')", name: "giveaway_awards_status_check"
      t.check_constraint "source IN ('pick', 'draw', 'grant')", name: "giveaway_awards_source_check"
      t.check_constraint "slot BETWEEN 1 AND 10", name: "giveaway_awards_slot_check"
      t.check_constraint "paid_credits >= 0", name: "giveaway_awards_paid_credits_check"
    end
  end
  # rubocop:enable Metrics/BlockLength
end
