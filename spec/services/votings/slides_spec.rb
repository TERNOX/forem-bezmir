require "rails_helper"

RSpec.describe Votings::Slides do
  let(:voting) { create(:voting, title: "Гра року 2026") }
  let(:ranked) { create(:voting_category, voting: voting, title: "Гра року", max_choices: 3, ranked: true) }
  let(:plain) { create(:voting_category, voting: voting, title: "Найкращий інді", description: "Малі студії") }
  let!(:hades) { create(:voting_nominee, category: ranked) }
  let!(:silksong) { create(:voting_nominee, category: ranked) }
  let!(:clair) { create(:voting_nominee, category: ranked) }
  let!(:doom) { create(:voting_nominee, category: plain) }
  let!(:balatro) { create(:voting_nominee, category: plain) }
  let!(:unvoted) { create(:voting_nominee, category: plain) }

  def vote(ranked_ids, plain_ids = [])
    selections = { ranked.id.to_s => { "nominee_ids" => ranked_ids } }
    selections[plain.id.to_s] = { "nominee_ids" => plain_ids } if plain_ids.any?
    Votings::BallotSubmitter.call(voting: voting, user: create(:user), selections: selections).tap do |result|
      raise result.errors.inspect unless result.success?
    end
  end

  # Ranked (5-3-1): hades 5 + 5, silksong 3 + 5, clair 3 + 5 (a tie for second,
  # in nomination order). Plain: doom 2, balatro 1, among 3 voters.
  def cast_sample_ballots
    vote([hades.id, silksong.id], [doom.id])
    vote([silksong.id, clair.id], [doom.id])
    vote([clair.id], [balatro.id])
    vote([hades.id])
  end

  def category(slides, record)
    slides[:categories].detect { |data| data[:id] == record.id }
  end

  it "describes every nomination in voting order" do
    cast_sample_ballots

    slides = described_class.call(voting)

    expect(slides).to include(title: "Гра року 2026", ballots_count: 4)
    expect(slides[:categories].pluck(:title)).to eq(["Гра року", "Найкращий інді"])
    expect(category(slides, plain)).to include(number: 2, description: "Малі студії", voters: 3, ranked: false)
  end

  it "lists each nomination's rows in result order with their figures" do
    cast_sample_ballots

    slides = described_class.call(voting)

    ranked_data = category(slides, ranked)
    expect(ranked_data).to include(number: 1, total: 2, ranked: true, card_style: "cover", voters: 4, empty: false,
                                   hidden_count: 0)
    expect(ranked_data[:nominees].pluck(:title)).to eq([hades, silksong, clair].map(&:display_title))
    expect(ranked_data[:rows].map { |row| row.slice(:title, :place, :points, :votes, :firsts, :winner) }).to eq(
      [
        { title: hades.display_title, place: 1, points: 10, votes: 2, firsts: 2, winner: true },
        { title: silksong.display_title, place: 2, points: 8, votes: 2, firsts: 1, winner: false },
        { title: clair.display_title, place: 2, points: 8, votes: 2, firsts: 1, winner: false },
      ],
    )
    expect(ranked_data[:rows].pluck(:bar)).to eq([100.0, 80.0, 80.0])
    # The last row is revealed first, the winner last.
    expect(ranked_data[:rows].pluck(:order)).to eq([2, 1, 0])

    plain_rows = category(slides, plain)[:rows].map { |row| row.slice(:title, :place, :votes, :percent, :bar, :winner) }
    expect(plain_rows).to eq(
      [
        { title: doom.display_title, place: 1, votes: 2, percent: 67, bar: 100.0, winner: true },
        { title: balatro.display_title, place: 2, votes: 1, percent: 33, bar: 50.0, winner: false },
        { title: unvoted.display_title, place: nil, votes: 0, percent: 0, bar: 0.0, winner: false },
      ],
    )
  end

  it "marks every row tied for first place as a winner" do
    vote([hades.id])
    vote([silksong.id])

    rows = category(described_class.call(voting), ranked)[:rows]
    expect(rows.map { |row| [row[:place], row[:winner]] }).to eq([[1, true], [1, true], [nil, false]])
  end

  it "keeps a nomination nobody voted in, without rows" do
    vote([hades.id])

    plain_data = category(described_class.call(voting), plain)
    expect(plain_data).to include(empty: true, rows: [], hidden_count: 0, voters: 0)
    expect(plain_data[:nominees].size).to eq(3)
  end

  it "uses the nomination's picture style" do
    plain.update!(card_style: :artwork)
    doom.game.update!(igdb_cover_image_id: "co1", igdb_artwork_image_id: "ar1")
    artwork = Game.igdb_image_url("ar1", "t_screenshot_huge")
    vote([hades.id], [doom.id])

    plain_data = category(described_class.call(voting), plain)
    expect(plain_data[:card_style]).to eq("artwork")
    expect(plain_data[:nominees].first[:image_url]).to eq(artwork)
    expect(plain_data[:rows].first[:image_url]).to eq(artwork)
  end

  it "shows the share of a nomination's voters to one decimal below 10 %" do
    rows = [Votings::Results::Row.new(nominee: doom, points: 1, votes: 1, firsts: 0, place: 1)]
    result = Votings::Results::CategoryResult.new(category: plain, rows: rows, other_answers: [], voters: 15)
    slides = described_class.call(voting, results: { ballots_count: 15, submitted_count: 15, categories: [result] })

    expect(slides[:categories].first[:rows].first[:percent]).to eq(6.7)
  end

  it "falls back to the default brand colour and the community name without a logo" do
    allow(Settings::UserExperience).to receive(:primary_brand_color_hex).and_return("not a colour")
    allow(Settings::General).to receive_messages(resized_logo: "", original_logo: nil)

    slides = described_class.call(voting)
    expect(slides).to include(brand_color: Votings::ShareCard::FALLBACK_BRAND, logo_url: nil,
                              community_name: Settings::Community.community_name)
  end

  describe ".visible_rows" do
    def rows_with_places(*places)
      places.map { |place| Votings::Results::Row.new(place: place) }
    end

    it "keeps up to ten rows" do
      rows = rows_with_places(*1..10)
      expect(described_class.visible_rows(rows)).to eq(rows)
    end

    it "cuts after the tenth row" do
      rows = rows_with_places(*1..15)
      expect(described_class.visible_rows(rows).map(&:place)).to eq((1..10).to_a)
    end

    it "keeps a tie at the tenth place whole up to twelve rows" do
      rows = rows_with_places(*1..9, 10, 10, 10, 13)
      expect(described_class.visible_rows(rows).map(&:place)).to eq([*1..9, 10, 10, 10])
    end

    it "cuts a tie at the tenth place that would make more than twelve rows" do
      rows = rows_with_places(*1..9, 10, 10, 10, 10, 14)
      expect(described_class.visible_rows(rows).map(&:place)).to eq([*1..9, 10])
    end

    it "treats unvoted rows (no place) as tied with each other" do
      rows = rows_with_places(*1..8, nil, nil, nil, nil)
      expect(described_class.visible_rows(rows).map(&:place)).to eq([*1..8, nil, nil, nil, nil])

      rows = rows_with_places(*1..8, nil, nil, nil, nil, nil)
      expect(described_class.visible_rows(rows).size).to eq(10)
    end
  end

  describe "the step 1 cover grid" do
    def grid_for(count, style: :cover)
      plain.update!(card_style: style)
      (count - 3).times { create(:voting_nominee, category: plain) } if count > 3
      category(described_class.call(voting), plain)[:grid]
    end

    it "puts a few covers in one row at the widest card size" do
      expect(grid_for(3)).to eq(columns: 3, card_width: 26.0, width: 83.0)
    end

    it "spreads many covers over rows that fit the slide" do
      grid = grid_for(20)
      rows = (20 / grid[:columns].to_f).ceil
      expect(rows).to be > 1
      expect(grid[:width]).to be <= described_class::GRID_WIDTH
      card_height = (grid[:card_width] / described_class::PICTURE_RATIOS["cover"]) + described_class::GRID_CAPTION
      expect((rows * card_height) + ((rows - 1) * described_class::GRID_GAP)).to be <= described_class::GRID_HEIGHT
    end
  end
end
