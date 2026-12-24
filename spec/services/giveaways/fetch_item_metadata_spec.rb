require "rails_helper"

RSpec.describe Giveaways::FetchItemMetadata do
  let(:item) { create(:giveaway_item, title: "Hades") }
  let(:linked) { create(:giveaway_item, title: "Steam app 504230", steam_app_id: 504_230) }
  let(:picture) { Rails.root.join("spec/fixtures/files/800x600.png").binread }

  before do
    stub_request(:get, %r{\Ahttps://store\.steampowered\.com/api/appdetails})
      .to_return { |request| { body: { request.uri.query_values["appids"] => { success: false } }.to_json } }
    stub_search([])
    stub_request(:get, %r{\Ahttps://shared\.akamai\.steamstatic\.com/}).to_return(body: picture)
  end

  def stub_app(id, title, header_image: "https://shared.akamai.steamstatic.com/#{id}/header.png?t=1")
    stub_request(:get, "https://store.steampowered.com/api/appdetails").with(query: hash_including("appids" => id.to_s))
      .to_return(body: { id => { success: true, data: { name: title, header_image: header_image } } }.to_json)
  end

  def stub_search(titles)
    items = titles.map { |id, title| { type: "app", id: id, name: title } }
    stub_request(:get, %r{\Ahttps://store\.steampowered\.com/api/storesearch/})
      .to_return(body: { items: items }.to_json)
  end

  def fetch(prize)
    described_class.call(prize)
    prize.reload
  end

  context "with a Steam link" do
    it "replaces the placeholder title and stores the picture here" do
      stub_app(504_230, "Celeste")
      expect(fetch(linked)).to have_attributes(title: "Celeste", metadata_status: "ok", steam_app_id: 504_230)
      expect(linked.image_url).to include("/uploads/giveaways/")
    end

    it "keeps the title typed by hand" do
      stub_app(504_230, "Celeste")
      linked.update!(title: "Селеста")
      expect(fetch(linked)).to have_attributes(title: "Селеста", metadata_status: "ok", image: be_present)
    end

    it "never replaces an uploaded picture, but still finds the title" do
      stub_app(504_230, "Celeste")
      linked.update!(image: fixture_file_upload("800x600.jpg", "image/jpeg"))
      before = linked.reload.image_url
      expect(fetch(linked)).to have_attributes(title: "Celeste", metadata_status: "skipped", image_url: before)
    end

    it "leaves the prize alone when a picture was uploaded or the number changed during the search" do
      stub_app(504_230, "Celeste")
      other = GiveawayItem.find(linked.id)
      allow(Tempfile).to receive(:new).and_wrap_original do |original, *args, **options|
        other.reload.update!(steam_app_id: 70) if args.first.is_a?(Array) && args.first.first == "steam"
        original.call(*args, **options)
      end
      expect(fetch(linked)).to have_attributes(steam_app_id: 70, metadata_status: "pending", image: be_blank)
    end

    it "drops Steam's answer when the number was corrected while Steam was asked" do
      stub_app(504_230, "Celeste")
      other = GiveawayItem.find(linked.id)
      steam = Steam::Store.new
      allow(steam).to receive(:app).and_wrap_original do |original, id|
        original.call(id).tap { other.reload.update!(steam_app_id: 70, title: "Steam app 70") }
      end
      described_class.call(linked, steam: steam)
      expect(linked.reload).to have_attributes(title: "Steam app 70", metadata_status: "pending", image: be_blank)
    end

    it "fails visibly when no store shows the game" do
      expect(fetch(linked)).to have_attributes(title: "Steam app 504230", metadata_status: "failed")
    end

    it "uses the title for a game that left the store, once somebody typed it" do
      linked.update!(title: "Hades")
      game = create(:game, title: "HADES", igdb_cover_image_id: "abc")
      expect(fetch(linked)).to have_attributes(game: game, metadata_status: "ok", steam_app_id: 504_230)
    end

    it "keeps the title when the picture can't be downloaded or is not a picture" do
      stub_app(504_230, "Celeste")
      stub_request(:get, /steamstatic/).to_return(status: 404)
      expect { described_class.call(linked) }.to raise_error(Steam::Store::Unavailable)
      expect(linked.reload).to have_attributes(title: "Celeste", metadata_status: "pending")

      stub_request(:get, /steamstatic/).to_return(body: "not a picture")
      expect(fetch(linked)).to have_attributes(title: "Celeste", metadata_status: "failed", image: be_blank)
    end
  end

  context "with a title only" do
    it "prefers our own catalog and asks nobody else" do
      create(:game, title: "Hades II", igdb_cover_image_id: "two")
      game = create(:game, title: "HADES", igdb_cover_image_id: "one")
      expect(fetch(item)).to have_attributes(title: "Hades", game: game, metadata_status: "ok",
                                             image_url: game.artwork_url)
      expect(a_request(:any, //)).not_to have_been_made
    end

    it "skips the catalog when two games share the title or there is no picture" do
      create_list(:game, 2, title: "Hades", igdb_cover_image_id: "one")
      expect(fetch(item)).to have_attributes(game: nil, metadata_status: "failed")

      Game.last.destroy!
      Game.last.update!(igdb_cover_image_id: nil)
      item.update!(metadata_status: "pending")
      expect(fetch(item)).to have_attributes(game: nil, metadata_status: "failed")
    end

    it "takes the one IGDB game with the same title" do
      results = [["Hades II", 2], ["Hades", 1]].map do |title, id|
        Igdb::Client::Result.new(igdb_id: id, title: title, platforms: ["PC"], cover_image_id: "co#{id}")
      end
      allow(Igdb::Client).to receive_messages(configured?: true, new: instance_double(Igdb::Client, search: results))

      expect(fetch(item)).to have_attributes(metadata_status: "ok", game: have_attributes(igdb_id: 1, title: "Hades"))
    end

    it "goes on to Steam's search when IGDB doesn't work" do
      client = instance_double(Igdb::Client)
      allow(client).to receive(:search).and_raise(Igdb::Client::Error, "HTTP 500")
      allow(Igdb::Client).to receive_messages(configured?: true, new: client)
      stub_search([[1_145_350, "Hades II"], [1_145_360, "Hades"]])
      stub_app(1_145_360, "Hades")

      expect(fetch(item)).to have_attributes(metadata_status: "ok", steam_app_id: 1_145_360, image: be_present)
    end

    it "finds a Ukrainian title and keeps it" do
      item.update!(title: "Відьмак 3: Дикий Гін")
      stub_search([[292_030, "Відьмак 3: Дикий гін"]])
      stub_app(292_030, "The Witcher 3: Wild Hunt")
      expect(fetch(item)).to have_attributes(title: "Відьмак 3: Дикий Гін", steam_app_id: 292_030, image: be_present)
    end

    it "doesn't give a Steam number to a key for another store" do
      item.update!(platform: "gog")
      stub_search([[1_145_360, "Hades"]])
      stub_app(1_145_360, "Hades")
      expect(fetch(item)).to have_attributes(metadata_status: "ok", steam_app_id: nil, image: be_present)
    end

    it "looks at the store chosen during the search, not before it" do
      stub_search([[1_145_360, "Hades"]])
      stub_app(1_145_360, "Hades")
      steam = Steam::Store.new
      allow(steam).to receive(:download_image).and_wrap_original do |original, url|
        GiveawayItem.find(item.id).update!(platform: "gog")
        original.call(url)
      end
      described_class.call(item, steam: steam)
      expect(item.reload).to have_attributes(metadata_status: "ok", platform: "gog", steam_app_id: nil)
    end

    it "would rather find nothing than something similar" do
      [[[1, "Hades II"], [2, "Hades' Star"]], [[1, "Hades"], [2, "HADES"]], []].each do |titles|
        stub_search(titles)
        item.update!(metadata_status: "pending")
        expect(fetch(item)).to have_attributes(metadata_status: "failed", image_url: nil, steam_app_id: nil)
      end
    end
  end

  it "does nothing for a prize that is not waiting" do
    item.update!(metadata_status: "skipped")
    expect(fetch(item).metadata_status).to eq("skipped")
    expect(a_request(:any, //)).not_to have_been_made
  end
end
