module Giveaways
  # Bonus tiers of a pool: "from this reputation, that many rerolls and games".
  # Stored as plain JSON rows on the giveaway and in the global defaults.
  module Tiers
    FIELDS = %w[min_reputation rerolls awards].freeze
    LIMITS = { "min_reputation" => 0..1_000_000, "rerolls" => 0..20, "awards" => 1..5 }.freeze
    MAX_ROWS = 8

    STANDARD = [[50, 1, 1], [100, 2, 1], [250, 3, 1], [500, 5, 1]].freeze
    BIG = [[50, 1, 1], [100, 2, 1], [250, 3, 2], [500, 5, 2]].freeze
    PRESETS = { "standard" => STANDARD, "big" => BIG, "none" => [] }.transform_values do |rows|
      rows.map { |row| FIELDS.zip(row).to_h.freeze }.freeze
    end.freeze

    module_function

    # Rows from a form, params or the console => plain hashes with integers,
    # sorted by reputation. Empty rows are dropped; anything that is not a whole
    # number is kept as it is, for valid? to refuse.
    def normalize(rows)
      rows = rows.values if rows.respond_to?(:values) # {"0" => {...}, "1" => {...}}
      rows = Array(rows).map { |row| normalize_row(row) }
      rows = rows.reject { |row| row.values.all?(&:blank?) }
      rows.sort_by { |row| row["min_reputation"].is_a?(Integer) ? row["min_reputation"] : 0 }
    end

    def valid?(rows)
      rows.is_a?(Array) && rows.size <= MAX_ROWS &&
        rows.all? { |row| valid_row?(row) } &&
        rows.pluck("min_reputation").uniq.size == rows.size
    end

    # The highest tier the member has reached, nil below the first one.
    def reached(rows, reputation)
      rows.select { |row| row["min_reputation"] <= reputation }.max_by { |row| row["min_reputation"] }
    end

    # What a pool gives from its minimum reputation up, one row per change. Tiers
    # below the minimum are out of reach, and equal ones say nothing new.
    def steps(giveaway)
      reputations = giveaway.tiers.pluck("min_reputation").select { |value| value > giveaway.min_reputation }
      rows = [giveaway.min_reputation, *reputations].map do |reputation|
        { reputation: reputation, **giveaway.allowance_for(reputation) }
      end
      rows.slice_when { |a, b| a.except(:reputation) != b.except(:reputation) }.map(&:first)
    end

    def normalize_row(row)
      row = row.to_unsafe_h if row.respond_to?(:to_unsafe_h)
      row = row.is_a?(Hash) ? row.stringify_keys : { "min_reputation" => row }
      FIELDS.index_with { |field| integer(row[field]) }
    end

    def valid_row?(row)
      row.is_a?(Hash) && LIMITS.all? { |field, range| row[field].is_a?(Integer) && range.cover?(row[field]) }
    end

    def integer(value)
      Integer(value.to_s.strip, 10, exception: false) || value
    end
  end
end
