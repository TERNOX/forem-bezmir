# Fork-only: a voting can show each voter's picks on their profile until
# profile_block_until (nil = off), for voters who chose to (show_on_profile).
class AddProfileBlockToVotings < ActiveRecord::Migration[8.0]
  def up
    add_column :votings, :profile_block_until, :datetime
    add_column :voting_ballots, :show_on_profile, :boolean, default: false, null: false
  end

  def down
    # Dropping the columns this migration added is the whole rollback.
    safety_assured do
      remove_column :voting_ballots, :show_on_profile
      remove_column :votings, :profile_block_until
    end
  end
end
