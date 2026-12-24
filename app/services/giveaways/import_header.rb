module Giveaways
  # The first row of a table copied from a spreadsheet: "Game, Store, Code, Region".
  # Tells which column holds the games and which ones can't hold keys.
  class ImportHeader
    WORDS = {
      # Checked in this order: "Key status" is not a key, "Game key" is not a game.
      other: %w[
        store shop platform region country price cost value currency date added expires note notes comment comments
        status used type edition language quantity qty amount count number id appid link url source bundle owner
        магазин платформа регіон країна ціна вартість валюта дата термін примітка примітки коментар коментарі статус
        тип видання мова кількість номер посилання джерело бандл власник
      ],
      key: %w[key keys code codes cdkey ключ ключі код коди],
      game: %w[game games title name product гра ігри назва товар]
    }.freeze
    MAX_LENGTH = 30

    # @param cells [Array<String>] of the first line
    # @return [ImportHeader, nil] nil when the line is not a header
    def self.of(cells)
      columns = cells.map { |cell| kind_of(cell) }
      known = columns.compact
      return if known.size < 2 || !known.intersect?(%i[key game]) || cells.any? { |cell| KeyShape.key?(cell) }

      new(columns)
    end

    def self.kind_of(cell)
      return if cell.length > MAX_LENGTH

      words = cell.downcase.scan(/\p{L}+/)
      # "№" and "#" number the rows.
      return :other if words.empty? && cell.match?(/\A[№#]\.?\z/)

      WORDS.keys.detect { |kind| words.intersect?(WORDS[kind]) }
    end

    def initialize(columns)
      @columns = columns
    end

    def game_index
      @columns.index(:game) || 0
    end

    # Whatever is in this column is no key, even if it looks like one.
    def no_keys?(index)
      @columns[index] == :other
    end
  end
end
