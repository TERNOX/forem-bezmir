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
                                   hidden_count: 0, columns: 1, per_column: 3, spin_max: 10)
    expect(ranked_data[:nominees].pluck(:title)).to eq([hades, silksong, clair].map(&:display_title))
    expect(ranked_data[:rows].map { |row| row.slice(:title, :place, :points, :votes, :firsts, :winner) }).to eq(
      [
        { title: hades.display_title, place: 1, points: 10, votes: 2, firsts: 2, winner: true },
        { title: silksong.display_title, place: 2, points: 8, votes: 2, firsts: 1, winner: false },
        { title: clair.display_title, place: 2, points: 8, votes: 2, firsts: 1, winner: false },
      ],
    )
    expect(ranked_data[:rows].pluck(:bar)).to eq([100.0, 80.0, 80.0])
    expect(ranked_data[:rows].map { |row| row.slice(:column, :line) }).to eq(
      [{ column: 0, line: 0 }, { column: 0, line: 1 }, { column: 0, line: 2 }],
    )

    plain_rows = category(slides, plain)[:rows].map { |row| row.slice(:title, :place, :votes, :percent, :bar, :winner) }
    expect(plain_rows).to eq(
      [
        { title: doom.display_title, place: 1, votes: 2, percent: 67, bar: 100.0, winner: true },
        { title: balatro.display_title, place: 2, votes: 1, percent: 33, bar: 50.0, winner: false },
        { title: unvoted.display_title, place: nil, votes: 0, percent: 0, bar: 0.0, winner: false },
      ],
    )
    # Spinning numbers of a single-choice nomination go up to its top number of votes.
    expect(category(slides, plain)[:spin_max]).to eq(2)
  end

  it "gives each row its place in nomination order, where the reveal starts" do
    vote([clair.id])
    vote([clair.id])
    vote([hades.id])

    rows = category(described_class.call(voting), ranked)[:rows]
    expect(rows.map { |row| [row[:title], row[:neutral]] }).to eq(
      [[clair.display_title, 2], [hades.display_title, 0], [silksong.display_title, 1]],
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

    it "keeps every row up to 24, unvoted ones included" do
      rows = rows_with_places(*1..20, nil, nil, nil, nil)
      expect(described_class.visible_rows(rows)).to eq(rows)
    end

    it "cuts after the 24th row" do
      rows = rows_with_places(*1..23, 24, 24, nil)
      expect(described_class.visible_rows(rows).map(&:place)).to eq([*1..23, 24])
    end
  end

  describe "the chart layout" do
    # A single-choice nomination with +count+ nominees, the last in nomination
    # order on top.
    def chart_for(count)
      (count - 3).times { create(:voting_nominee, category: plain) } if count > 3
      nominees = plain.nominees.reload.to_a
      rows = nominees.reverse.each_with_index.map do |nominee, index|
        Votings::Results::Row.new(nominee: nominee, points: count - index, votes: count - index, firsts: 0,
                                  place: index + 1)
      end
      result = Votings::Results::CategoryResult.new(category: plain, rows: rows, other_answers: [], voters: count)
      [described_class.call(voting, results: { ballots_count: count, submitted_count: count, categories: [result] })
        .dig(:categories, 0), nominees]
    end

    it "keeps up to twelve rows in one column" do
      data, = chart_for(12)
      expect(data).to include(columns: 1, per_column: 12, hidden_count: 0, spin_max: 12)
      expect(data[:rows].last.slice(:column, :line)).to eq(column: 0, line: 11)
    end

    it "splits more rows over two columns, down the first one, then the second" do
      data, = chart_for(13)
      expect(data).to include(columns: 2, per_column: 7, hidden_count: 0)
      expect(data[:rows].map { |row| [row[:place], row[:column], row[:line]] }.values_at(0, 6, 7, 12)).to eq(
        [[1, 0, 0], [7, 0, 6], [8, 1, 0], [13, 1, 5]],
      )
    end

    it "charts the first 24 rows and counts the rest" do
      data, nominees = chart_for(26)
      expect(data).to include(columns: 2, per_column: 12, hidden_count: 2, empty: false)
      expect(data[:rows].size).to eq(24)
      expect(data[:nominees].size).to eq(26)
      # The charted rows numbered in nomination order: the last nominee (on
      # top) is the 24th of them, the first two nominees are not charted.
      expect(data[:rows].first).to include(title: nominees.last.display_title, neutral: 23)
      expect(data[:rows].last).to include(title: nominees[2].display_title, neutral: 0, column: 1, line: 11)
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
