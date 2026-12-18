# Fork-only: the data behind the admin results slideshow
# (Admin::VotingsController#slides), built from the live tally so the admin can
# show the results on a stream before they are published.
#
# Plain hashes only, so the view just prints them:
#
#   { title:, ballots_count:, community_name:, logo_url:, brand_color:, categories: [
#       { id:, number:, total:, title:, description:, ranked:, card_style:, voters:, empty:,
#         nominees: [{ title:, image_url: }],          # nomination order (step 1)
#         grid: { columns:, card_width:, width: },     # step 1 cover layout, in slide units
#         rows: [{ place:, title:, image_url:, points:, votes:, firsts:, percent:, bar:,
#                  winner:, order: }],                 # result order (step 2)
#         hidden_count: } ] }
#
# A slide unit is 1/100 of the slide's height (see voting_slides.scss).
module Votings
  class Slides
    ROW_LIMIT = 10
    # A tie at the 10th place is shown whole when that keeps the chart at this
    # many rows or fewer; a wider tie is cut at ROW_LIMIT.
    TIE_ROW_LIMIT = 12

    # The space the step 1 covers may take on a 16:9 slide, in slide units.
    GRID_WIDTH = 162.0
    GRID_HEIGHT = 52.0
    GRID_GAP = 2.5
    GRID_CAPTION = 7.0 # two lines of the title under a cover
    GRID_MAX_ROWS = 5
    # Width / height of a picture, and the widest a card may get.
    PICTURE_RATIOS = { "cover" => 3 / 4.0, "artwork" => 16 / 9.0 }.freeze
    MAX_CARD_WIDTHS = { "cover" => 26.0, "artwork" => 50.0 }.freeze

    def self.call(...)
      new(...).call
    end

    # The rows a chart shows: all of them up to ROW_LIMIT; past that the first
    # ROW_LIMIT plus the rest of a tie at the boundary, unless that tie would
    # take the chart past TIE_ROW_LIMIT. Unvoted rows (no place) count as tied
    # with each other.
    def self.visible_rows(rows)
      return rows if rows.size <= ROW_LIMIT

      boundary = rows[ROW_LIMIT - 1].place
      size = ROW_LIMIT
      size += 1 while size < rows.size && rows[size].place == boundary
      rows.first(size <= TIE_ROW_LIMIT ? size : ROW_LIMIT)
    end

    # @param results [Hash, nil] a Votings::Results.call result to reuse
    def initialize(voting, results: nil)
      @voting = voting
      @results = results
    end

    def call
      results = @results || Votings::Results.call(@voting)
      total = results[:categories].size
      categories = results[:categories].each_with_index.map do |category_result, index|
        category(category_result, index + 1, total)
      end
      { title: @voting.title, ballots_count: results[:ballots_count], categories: categories,
        community_name: Settings::Community.community_name, logo_url: logo_url, brand_color: brand_color }
    end

    private

    def category(category_result, number, total)
      category = category_result.category
      style = PICTURE_RATIOS.key?(category.card_style.to_s) ? category.card_style.to_s : "cover"
      top = category_result.max_points
      shown = top.positive? ? self.class.visible_rows(category_result.rows) : []

      {
        id: category.id,
        number: number,
        total: total,
        title: category.title,
        description: category.description.presence,
        ranked: category.ranked?,
        card_style: style,
        voters: category_result.voters,
        empty: shown.empty?,
        nominees: category.nominees.map { |nominee| nominee_data(nominee, style) },
        grid: grid(category.nominees.size, style),
        rows: shown.each_with_index.map do |row, index|
          row_data(row, style, top, category_result.voters, shown.size - 1 - index)
        end,
        hidden_count: top.positive? ? category_result.rows.size - shown.size : 0
      }
    end

    # The same logo the site header shows (layouts/_logo); nil without one.
    def logo_url
      Settings::General.resized_logo.presence || Settings::General.original_logo.presence
    end

    def brand_color
      color = Settings::UserExperience.primary_brand_color_hex.to_s
      color.match?(/\A#\h{6}\z/) ? color : Votings::ShareCard::FALLBACK_BRAND
    end

    def nominee_data(nominee, style)
      { title: nominee.display_title.to_s, image_url: nominee.image_url_for(style).presence }
    end

    # order: when the row is revealed, 0 first; the last row goes first, the
    # top row last.
    def row_data(row, style, top, voters, order)
      nominee_data(row.nominee, style).merge(
        place: row.place,
        points: row.points,
        votes: row.votes,
        firsts: row.firsts,
        percent: percent(row.votes, voters),
        bar: (row.points * 100.0 / top).round(2),
        winner: row.place == 1,
        order: order,
      )
    end

    # Share of the nomination's voters, whole above 10 % and to one decimal
    # below it, so a single vote among many voters doesn't read as 0.
    def percent(votes, voters)
      return 0 if voters.zero?

      value = votes * 100.0 / voters
      value >= 10 ? value.round : value.round(1)
    end

    # The number of rows that gives the widest cards for +count+ nominees.
    def grid(count, style)
      return { columns: 1, card_width: 0, width: 0 } if count.zero?

      ratio = PICTURE_RATIOS.fetch(style)
      best = (1..[count, GRID_MAX_ROWS].min).map do |rows|
        columns = (count / rows.to_f).ceil
        by_width = (GRID_WIDTH - ((columns - 1) * GRID_GAP)) / columns
        by_height = (((GRID_HEIGHT - ((rows - 1) * GRID_GAP)) / rows) - GRID_CAPTION) * ratio
        [[by_width, by_height, MAX_CARD_WIDTHS.fetch(style)].min, columns]
      end.max_by(&:first)
      card_width, columns = best
      { columns: columns, card_width: card_width.floor(2),
        width: ((columns * card_width.floor(2)) + ((columns - 1) * GRID_GAP)).ceil(2) }
    end
  end
end
