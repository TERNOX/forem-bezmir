require "rails_helper"

RSpec.describe GiveawayItem do
  let(:item) { create(:giveaway_item) }

  it "accepts only web links to a store" do
    expect(build(:giveaway_item, store_url: "javascript:alert(1)")).not_to be_valid
    expect(build(:giveaway_item, store_url: "https://www.gog.com/game/hades")).to be_valid
    expect(build(:giveaway_item, store_url: "")).to be_valid
  end

  it "links to Steam when there is only an app id" do
    expect(build(:giveaway_item, steam_app_id: 1_145_360).store_link)
      .to eq("https://store.steampowered.com/app/1145360/")
    expect(build(:giveaway_item).store_link).to be_nil
  end

  it "falls back to the catalog picture" do
    game = create(:game, igdb_artwork_image_id: "abc")
    expect(build(:giveaway_item, game: game).image_url).to eq(game.artwork_url)
    expect(item.image_url).to be_nil
  end

  it "recognises a title that is still a placeholder" do
    item.assign_attributes(steam_app_id: 70, title: "Steam app 70")
    expect(item).to be_placeholder_title
    item.title = "Half-Life"
    expect(item).not_to be_placeholder_title
  end

  it "keeps its delivery once it has units" do
    create(:giveaway_unit, item: item)
    expect(item.update(delivery: "manual")).to be(false)
  end

  describe "hand-delivered prizes" do
    let(:creator) { create(:user) }
    let(:prize) { create(:giveaway_item, :manual, title: "Steam card 800 UAH") }

    it "makes one unit without a key per copy and logs the number" do
      expect(prize.metadata_status).to eq("skipped")
      prize.add_manual_units!(3, created_by: creator)

      expect(prize.units.available.pluck(:encrypted_code, :giveaway_id)).to eq([[nil, prize.giveaway_id]] * 3)
      expect(GiveawayEvent.last).to have_attributes(action: "prizes_added", actor_id: creator.id,
                                                    data: include("count" => 3, "item_title" => prize.title))
    end

    it "refuses silly quantities and key prizes" do
      expect { prize.add_manual_units!(0, created_by: creator) }.to raise_error(ArgumentError)
      expect { prize.add_manual_units!(101, created_by: creator) }.to raise_error(ArgumentError)
      expect { item.add_manual_units!(1, created_by: creator) }.to raise_error(ArgumentError)
    end

    it "can't join a published giveaway that has nobody to notify" do
      giveaway = create(:giveaway, :published)
      giveaway.created_by.update_columns(email: nil)
      expect(build(:giveaway_item, :manual, giveaway: giveaway.reload)).not_to be_valid
      expect(build(:giveaway_item, giveaway: giveaway)).to be_valid
    end
  end
end
