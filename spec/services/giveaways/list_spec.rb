require "rails_helper"

RSpec.describe Giveaways::List do
  subject(:list) { described_class.new }

  def titles(cards)
    cards.map { |card| card.giveaway.title }
  end

  def published(title, **attributes)
    giveaway = create(:giveaway, :published, title: title)
    giveaway.update_columns(attributes) if attributes.any?
    giveaway
  end

  it "sorts giveaways into open, upcoming and finished ones" do
    published("No end", published_at: 2.days.ago)
    published("Ends tomorrow", closes_at: 1.day.from_now)
    published("In a week", opens_at: 1.week.from_now)
    published("Tomorrow", opens_at: 1.day.from_now)
    published("Ended long ago", closes_at: 5.days.ago)
    published("Ended today", closes_at: 1.hour.ago)
    published("Cancelled").tap(&:cancel).update_columns(cancelled_at: 2.days.ago)
    sold_out = published("Sold out", published_at: 9.days.ago)
    create(:giveaway_award, unit: sold_out.units.sole, created_at: 3.days.ago)
    create(:giveaway, :with_key, title: "Draft")
    create(:giveaway, :with_key, title: "Cancelled draft").cancel
    create(:giveaway, :raffle, :published, title: "Raffle")

    expect(titles(list.open)).to eq(["Ends tomorrow", "No end"])
    expect(titles(list.upcoming)).to eq(["Tomorrow", "In a week"])
    expect(titles(list.finished)).to eq(["Ended today", "Cancelled", "Sold out", "Ended long ago"])
    expect(list).not_to be_empty
  end

  it "keeps only the latest finished ones" do
    stub_const("#{described_class}::FINISHED_LIMIT", 2)
    3.times { |number| published("Ended #{number}", closes_at: (number + 1).hours.ago) }
    expect(titles(list.finished)).to eq(["Ended 0", "Ended 1"])
  end

  it "shows pictures of prizes only where the games are listed and there is no banner" do
    listed = published("Listed", pool_visibility: "titles")
    counted = published("Counted")
    [listed, counted].each do |giveaway|
      5.times do |number|
        game = create(:game, igdb_artwork_image_id: "picture#{number}")
        item = create(:giveaway_item, giveaway: giveaway, game: game)
        create(:giveaway_unit, item: item) unless number.zero?
      end
    end
    pictures = list.open.to_h { |card| [card.giveaway.title, card.pictures.map { |url| url[/picture\d/] }] }
    # Number 0 never had a key, so nobody can get it.
    expect(pictures).to eq("Listed" => %w[picture1 picture2 picture3 picture4], "Counted" => [])
  end

  it "loads any number of giveaways with the same queries" do
    count = lambda do
      queries = 0
      counter = ->(*, payload) { queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
        fresh = described_class.new
        [fresh.open, fresh.upcoming, fresh.finished]
      end
      queries
    end
    add = lambda do
      published("Open", pool_visibility: "titles")
      published("Soon", opens_at: 1.day.from_now)
      published("Ended", closes_at: 1.day.ago)
      create(:giveaway_award, unit: published("Sold out").units.sole)
    end
    add.call
    before = count.call
    3.times { add.call }
    expect(count.call).to eq(before)
  end
end
