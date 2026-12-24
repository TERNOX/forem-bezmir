class AddIndexesToGiveawayParticipationsAndAwards < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  CURRENT = "status <> 'revoked'".freeze
  CURRENT_WITH_USER = "status <> 'revoked' AND user_id IS NOT NULL".freeze

  def change
    add_index :giveaway_participations, %i[giveaway_id user_id], unique: true,
                                                                 algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_participations, :user_id, algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_participations, %i[giveaway_id entered_at], where: "entered_at IS NOT NULL",
                                                                    algorithm: :concurrently, if_not_exists: true

    # The database itself refuses to give one unit twice, one slot of a member
    # twice, and one game to the same member twice.
    add_index :giveaway_awards, :giveaway_unit_id, unique: true, where: CURRENT,
                                                   name: "index_giveaway_awards_one_per_unit",
                                                   algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, %i[giveaway_id user_id slot], unique: true, where: CURRENT_WITH_USER,
                                                              name: "index_giveaway_awards_one_per_slot",
                                                              algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, %i[giveaway_id user_id giveaway_item_id], unique: true, where: CURRENT_WITH_USER,
                                                                          name: "index_giveaway_awards_one_per_game",
                                                                          algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, %i[user_id created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, %i[status created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, %i[giveaway_id created_at], algorithm: :concurrently, if_not_exists: true
    add_index :giveaway_awards, :giveaway_item_id, algorithm: :concurrently, if_not_exists: true
  end
end
