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

  describe "#plan_metadata_lookup" do
    let(:picture) { fixture_file_upload("800x600.png", "image/png") }

    def plan(prize, **changes)
      prize.assign_attributes(changes)
      prize.plan_metadata_lookup
      prize.save!
      prize.reload
    end

    it "keeps an uploaded picture, whatever else changes" do
      item.update!(metadata_status: "failed")
      expect(plan(item, image: picture).metadata_status).to eq("skipped")

      expect(plan(item, title: "Another title", steam_app_id: 70)).to have_attributes(metadata_status: "skipped",
                                                                                      image: be_present)
    end

    it "still looks for the title of a Steam link that got a picture by hand" do
      item.update!(steam_app_id: 70, title: "Steam app 70")
      expect(plan(item, image: picture)).to have_attributes(metadata_status: "pending", image: be_present)
      # The number was wrong: the picture is still the admin's.
      expect(plan(item, steam_app_id: 220)).to have_attributes(metadata_status: "pending", image: be_present,
                                                               title: "Steam app 220")
    end

    it "drops a found picture when the Steam number changes" do
      item.update!(steam_app_id: 70, title: "Half-Life", image: picture, metadata_status: "ok")
      expect(plan(item, steam_app_id: 220)).to have_attributes(metadata_status: "pending", image: be_blank,
                                                               title: "Half-Life")
    end

    it "keeps a found picture when only the title changes" do
      item.update!(game: create(:game, igdb_cover_image_id: "abc"), metadata_status: "ok")
      expect(plan(item, title: "Аїд")).to have_attributes(metadata_status: "ok", game: be_present)
    end

    it "tries again with a corrected title, but not on its own when nothing changed" do
      item.update!(metadata_status: "failed")
      expect(plan(item, note: "DLC").metadata_status).to eq("failed")
      expect(plan(item, title: "Corrected").metadata_status).to eq("pending")
    end

    it "doesn't bring back a picture that was removed" do
      item.update!(game: create(:game, igdb_cover_image_id: "abc"), image: picture, metadata_status: "ok")
      expect(plan(item, remove_image: "1")).to have_attributes(metadata_status: "skipped", image: be_blank, game: nil)
      expect(plan(item, title: "Another title").metadata_status).to eq("skipped")
    end
  end

  it "has one placeholder colour per title" do
    tones = Array.new(30) { |i| build(:giveaway_item, title: "Game #{i}").placeholder_tone }
    expect(tones.uniq).to match_array(0..5)
    expect(build(:giveaway_item, title: "Game 1").placeholder_tone).to eq(tones[1])
  end

  describe "hand-delivered prizes" do
    let(:creator) { create(:user) }
    let(:prize) { create(:giveaway_item, :manual, title: "Steam card 800 UAH") }

    it "makes one unit without a key per copy and logs the number" do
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
