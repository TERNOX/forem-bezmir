require "rails_helper"

RSpec.describe Giveaways::JoinItems do
  let(:giveaway) { create(:giveaway) }
  let(:keep) { create(:giveaway_item, giveaway: giveaway, title: "Celeste", note: "EU") }
  let(:extra) { create(:giveaway_item, giveaway: giveaway, title: "CELESTE", steam_app_id: 504_230, note: "US") }

  def join(keep, extra)
    described_class.call(giveaway: giveaway, keep_id: keep.id, extra_id: extra.id, actor: giveaway.created_by)
  end

  it "moves every key, given and put aside ones too, and logs it" do
    create(:giveaway_unit, item: keep)
    statuses = %w[available assigned void]
    moved = statuses.map { |status| create(:giveaway_unit, item: extra, status: status) }
    codes = giveaway.units.map(&:code)

    expect(join(keep, extra)).to eq(keep)
    expect(GiveawayItem.exists?(extra.id)).to be(false)
    expect(keep.reload).to have_attributes(title: "Celeste", steam_app_id: 504_230, note: "EU · US")
    expect(giveaway.units.reload.map(&:code)).to match_array(codes)
    expect(moved.map { |unit| [unit.reload.status, unit.giveaway_item_id] }).to eq(statuses.map { |s| [s, keep.id] })
    expect(GiveawayEvent.last).to have_attributes(action: "items_joined", giveaway_item_id: keep.id,
                                                  data: include("joined" => "CELESTE", "moved" => 3))
  end

  it "changes nothing when the two are not the same game, or not joinable" do
    other = create(:giveaway_item, giveaway: giveaway, title: "Tunic")
    foreign = create(:giveaway_item, title: "Celeste")
    gog = create(:giveaway_item, giveaway: giveaway, title: "Celeste", platform: "gog")
    [other, foreign, gog].each do |item|
      create(:giveaway_unit, item: item)
      expect(join(keep, item)).to be_nil
      expect(item.reload.units.count).to eq(1)
    end
    expect(GiveawayEvent.count).to eq(0)
  end

  it "moves the awards with the keys" do
    awards = [create(:giveaway_award, unit: create(:giveaway_unit, item: keep)),
              create(:giveaway_award, unit: create(:giveaway_unit, item: extra)),
              create(:giveaway_award, unit: create(:giveaway_unit, item: extra), status: "revoked"),
              create(:giveaway_award, unit: create(:giveaway_unit, item: extra), user: nil)]
    expect(join(keep, extra)).to eq(keep)
    expect(awards.map { |award| award.reload.giveaway_item_id }.uniq).to eq([keep.id])
  end

  it "changes nothing when a member already has both" do
    member = create(:user)
    awards = [keep, extra].map.with_index(1) do |item, slot|
      create(:giveaway_award, unit: create(:giveaway_unit, item: item), user: member, slot: slot)
    end
    expect(join(keep, extra)).to be_nil
    expect(awards.map { |award| award.reload.giveaway_item_id }).to eq([keep.id, extra.id])

    awards.last.return_to_stock!(reason: "test")
    expect(join(keep, extra)).to eq(keep)
  end

  it "undoes everything when a step fails" do
    keep
    unit = create(:giveaway_unit, item: extra)
    allow(Giveaways::Log).to receive(:call).and_raise("no log")
    expect { join(keep, extra) }.to raise_error("no log")
    expect(unit.reload.giveaway_item_id).to eq(extra.id)
  end
end
