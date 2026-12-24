# Fork-only feature: game key giveaways. The cards a member of a pool is choosing
# from are kept for them for a few minutes.
class AddOfferHoldsToGiveaways < ActiveRecord::Migration[8.0]
  def up
    # 0: cards are not kept.
    add_column :giveaways, :offer_hold_minutes, :integer, null: false, default: 3
    # There are only a handful of giveaways, so checking them takes no time.
    safety_assured do
      add_check_constraint :giveaways, "offer_hold_minutes BETWEEN 0 AND 60", name: "giveaways_offer_hold_minutes_check"
    end

    add_column :giveaway_participations, :offer_held_until, :datetime
  end

  def down
    safety_assured do
      remove_column :giveaway_participations, :offer_held_until
      remove_column :giveaways, :offer_hold_minutes
    end
  end
end
