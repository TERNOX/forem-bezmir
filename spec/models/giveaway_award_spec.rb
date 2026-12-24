require "rails_helper"

RSpec.describe GiveawayAward do
  let(:award) { create(:giveaway_award) }
  let(:giveaway) { award.giveaway }

  # Past the model, straight to the database.
  def insert(**attributes)
    unit = attributes.delete(:unit) || create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
    row = { giveaway_id: giveaway.id, giveaway_item_id: unit.giveaway_item_id, giveaway_unit_id: unit.id,
            user_id: award.user_id, slot: 2, source: "pick", status: "delivered" }.merge(attributes)
    described_class.transaction(requires_new: true) { described_class.insert!(row) }
  end

  it "lets the database refuse one unit, one slot or one game twice" do
    same_game = create(:giveaway_unit, item: award.item)
    stranger = create(:user)
    expect { insert(unit: award.unit, user_id: stranger.id) }.to raise_error(ActiveRecord::RecordNotUnique, /per_unit/)
    expect { insert(slot: 1) }.to raise_error(ActiveRecord::RecordNotUnique, /per_slot/)
    expect { insert(unit: same_game) }.to raise_error(ActiveRecord::RecordNotUnique, /per_game/)
    expect { insert }.to change(described_class, :count).by(1)
  end

  it "does not count an award that was taken back" do
    award.return_to_stock!(reason: "test")
    expect(award.unit.reload).to be_available
    expect { insert(unit: award.unit, slot: 1) }.to change(described_class, :count).by(1)
  end

  it "keeps the giveaway, the prize and the key, also after it was taken back" do
    award.return_to_stock!(reason: "test")
    [award.unit, award.item, giveaway].each do |record|
      expect(record.class.find(record.id).destroy).to be(false)
    end
    expect(giveaway.reload.units.count).to eq(1)
  end
end
