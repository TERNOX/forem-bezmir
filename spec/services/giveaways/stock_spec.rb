require "rails_helper"

RSpec.describe Giveaways::Stock do
  it "counts prizes by state, and free ones of a switched-off prize apart" do
    giveaway = create(:giveaway)
    active = create(:giveaway_item, giveaway: giveaway)
    paused = create(:giveaway_item, giveaway: giveaway, active: false)
    create_list(:giveaway_unit, 2, item: active)
    create(:giveaway_unit, item: active, status: "assigned")
    create(:giveaway_unit, item: active, status: "void")
    create(:giveaway_unit, item: paused)

    by_item = described_class.by_item(giveaway)
    expect(by_item[active.id].to_h).to eq(available: 2, paused: 0, assigned: 1, void: 1)
    expect(by_item[paused.id].to_h).to eq(available: 0, paused: 1, assigned: 0, void: 0)

    empty = create(:giveaway)
    by_giveaway = described_class.by_giveaway([giveaway.id, empty.id])
    expect(by_giveaway[giveaway.id].total).to eq(5)
    expect(by_giveaway[empty.id].total).to eq(0)
  end
end
