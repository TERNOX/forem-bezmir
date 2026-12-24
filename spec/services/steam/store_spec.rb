require "rails_helper"

RSpec.describe Steam::Store do
  subject(:store) { described_class.new }

  let(:details_url) { "https://store.steampowered.com/api/appdetails" }
  let(:search_url) { "https://store.steampowered.com/api/storesearch/" }
  let(:image_url) { "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/504230/header.jpg?t=1" }

  def stub_details(country, body, **response)
    stub_request(:get, details_url)
      .with(query: { appids: "504230", filters: "basic", l: "english", cc: country })
      .to_return(status: 200, body: body.is_a?(String) ? body : body.to_json, **response)
  end

  def success(**data)
    { "504230" => { success: true, data: { type: "game", name: " Celeste ", header_image: image_url, **data } } }
  end

  describe "#app" do
    it "reads the title and the picture" do
      stub_details("us", success)
      expect(store.app(504_230)).to have_attributes(id: 504_230, title: "Celeste", image_url: image_url)
    end

    it "asks the Ukrainian store about a game that is not sold in the US" do
      stub_details("us", { "504230" => { success: false } })
      stub_details("ua", success)
      expect(store.app(504_230).title).to eq("Celeste")
    end

    it "is nil for a game no store shows" do
      %w[us ua].each { |country| stub_details(country, { "504230" => { success: false } }) }
      expect(store.app(504_230)).to be_nil
    end

    it "takes nothing but a number" do
      expect { store.app("504230&cc=xx") }.to raise_error(ArgumentError)
    end

    it "reports every kind of outage as Unavailable" do
      ["null", "<html>", "[]"].each do |body|
        stub_details("us", body)
        expect { store.app(504_230) }.to raise_error(described_class::Unavailable), body
      end
      [429, 500, 302].each do |status|
        stub_details("us", success, status: status, headers: { "Location" => "https://example.com/" })
        expect { store.app(504_230) }.to raise_error(described_class::Unavailable, /#{status}/)
      end
      stub_request(:get, /appdetails/).to_timeout
      expect { store.app(504_230) }.to raise_error(described_class::Unavailable)
    end

    it "drops an answer that is too big" do
      stub_const("#{described_class}::MAX_JSON_SIZE", 100)
      stub_details("us", success(about: "a" * 200))
      expect { store.app(504_230) }.to raise_error(described_class::Unavailable, /too big/)
    end
  end

  describe "#search" do
    let(:items) do
      [{ type: "app", id: 1_145_360, name: "Hades" }, { type: "sub", id: 5, name: "Hades" },
       { type: "bundle", id: 6, name: "Hades + Hades II" }]
    end

    it "returns games only" do
      stub_request(:get, search_url).with(query: { term: "Hades", l: "english", cc: "us" })
        .to_return(body: { total: 3, items: items }.to_json)
      expect(store.search("Hades").map(&:to_h)).to eq([{ id: 1_145_360, title: "Hades", image_url: nil }])
    end

    it "asks the Ukrainian store about a Ukrainian title and escapes it" do
      stub = stub_request(:get, search_url).with(query: { term: "Відьмак 3 & l=x", l: "ukrainian", cc: "ua" })
        .to_return(body: { total: 0, items: [] }.to_json)
      expect(store.search("Відьмак 3 & l=x")).to eq([])
      expect(stub).to have_been_requested
    end
  end

  describe "#download_image" do
    it "returns the picture as a file" do
      stub_request(:get, image_url).to_return(body: "\xFF\xD8picture".b)
      file = store.download_image(image_url)
      expect(file.read).to eq("\xFF\xD8picture".b)
      expect(File.extname(file.path)).to eq(".jpg")
    end

    it "never asks another host" do
      ["http://shared.akamai.steamstatic.com/a.jpg", "https://example.com/a.jpg", "https://127.0.0.1/a.jpg",
       "https://steamstatic.com.example.com/a.jpg", "https://evilsteamstatic.com/a.jpg", "not an address", nil]
        .each { |url| expect(store.download_image(url)).to be_nil }
      expect(a_request(:any, //)).not_to have_been_made
    end

    it "drops a picture that is too big and doesn't follow redirects" do
      stub_const("#{described_class}::MAX_IMAGE_SIZE", 10)
      stub_request(:get, image_url).to_return(body: "a" * 11)
      expect { store.download_image(image_url) }.to raise_error(described_class::Unavailable)

      stub_request(:get, image_url).to_return(status: 301, headers: { "Location" => "https://example.com/" })
      expect { store.download_image(image_url) }.to raise_error(described_class::Unavailable)
      expect(a_request(:get, "https://example.com/")).not_to have_been_made
    end
  end
end
