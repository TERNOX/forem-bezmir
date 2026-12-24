module Giveaways
  # Bulk paste of keys, one line per game (or per key):
  #
  #   Hades | AAAAA-BBBBB-CCCCC
  #   https://store.steampowered.com/app/1145360/Hades/ | DDDDD-EEEEE-FFFFF
  #   1145360 | GGGGG-HHHHH-IIIII
  #   Celeste | KEY1 | KEY2 | KEY3
  #
  # Cells are separated by "|" or a tab (a paste from a spreadsheet). The first
  # one is the game, every other one is a key. Empty lines and lines starting
  # with "#" are skipped.
  #
  # #preview only reads, #import writes; both return the same Result. A Result
  # never holds a key: problems are reported by line number, duplicates by the
  # last characters.
  class KeyImporter
    MAX_LINES = 2000
    MAX_LENGTH = 1_000_000
    CODE_LENGTH = (4..500)
    TITLE_LENGTH = 255

    SEPARATOR = /[|\t]/
    STEAM_URL = %r{\A(?:https?://)?store\.steampowered\.com/app/(?<app_id>\d{1,10})(?:[/?#]\S*)?\z}i
    STEAM_APP_ID = /\A\d{1,10}\z/
    ANY_URL = %r{\Ahttps?://}i
    # Upper case only: "Hack-Slash-Loot" is a game.
    KEY_SHAPE = /[A-Z0-9]{4,6}(?:-[A-Z0-9]{4,6}){2,}/

    PROBLEMS = {
      no_game: "no game before the key",
      no_key: "no key: put “|” or a tab between the game and the key",
      key_first: "the first cell looks like it has a key in it: put only the game there",
      unknown_link: "the link is not a Steam game page: write the title instead",
      title_too_long: "the title is too long",
      several_keys_in_cell: "several keys in one cell: put “|” between them",
      bad_key: "a key must have #{CODE_LENGTH.min} to #{CODE_LENGTH.max} characters"
    }.freeze
    ERRORS = {
      empty: "Nothing to import: paste at least one line.",
      too_many_lines: "Too many lines: paste at most #{MAX_LINES} at a time.",
      too_long: "The text is too long: paste it in parts."
    }.freeze

    # item_id is nil in a preview of a game that is not in the giveaway yet.
    Game = Struct.new(:title, :steam_app_id, :item_id, :new_item, :keys_count, keyword_init: true)
    Duplicate = Struct.new(:line, :hint, :stored, keyword_init: true)
    Unreadable = Struct.new(:line, :problem, keyword_init: true) do
      def message
        PROBLEMS.fetch(problem)
      end
    end
    Result = Struct.new(:games, :duplicates, :unreadable, :error, keyword_init: true) do
      def keys_count
        games.sum(&:keys_count)
      end

      def error_message
        ERRORS[error]
      end
    end

    # A key while it is in memory. Not a Struct, so that no error report or
    # console output prints it.
    class Code
      attr_reader :line, :text, :digest

      def initialize(line, text)
        @line = line
        @text = text
        @digest = Cipher.digest(text)
      end

      def hint
        GiveawayUnit.hint_for(text)
      end

      def inspect
        "#<#{self.class.name} line=#{line}>"
      end
    end

    # Text for one known game: every line of `keys` belongs to it. Line numbers
    # in the result match the pasted lines.
    def self.text_for_single_game(game, keys)
      game = game.to_s.gsub(SEPARATOR, " ").squish
      keys.to_s.lines(chomp: true).map { |line| line.strip.empty? ? "" : "#{game} | #{line.strip}" }.join("\n")
    end

    # @param platform [String] the platform of games that are not in the giveaway yet
    def initialize(giveaway:, text:, actor:, platform: "steam")
      @giveaway = giveaway
      @text = text.to_s
      @actor = actor
      @platform = platform
    end

    def preview
      error = text_error
      return failure(error) if error

      parse
      build_result
    end

    # All or nothing. The lock keeps two imports into the same giveaway from
    # creating the same game twice.
    def import
      error = text_error
      return failure(error) if error

      parse
      Giveaway.transaction do
        Giveaway.lock.find(giveaway.id)
        @items = nil
        result = build_result { |game, codes| write(game, codes) }
        log(result) if result.keys_count.positive?
        result
      end
    end

    def inspect
      "#<#{self.class.name} giveaway_id=#{giveaway.id}>"
    end

    private

    attr_reader :giveaway, :text, :actor, :platform

    def failure(error)
      Result.new(games: [], duplicates: [], unreadable: [], error: error)
    end

    def text_error
      return :too_long if text.length > MAX_LENGTH

      count = text.each_line.count { |line| !skipped?(line) }
      return :empty if count.zero?

      :too_many_lines if count > MAX_LINES
    end

    def skipped?(line)
      stripped = clean(line)
      stripped.empty? || stripped.start_with?("#")
    end

    # Fills @lines ([game reference, [Code]] pairs) and @unreadable.
    def parse
      @lines = []
      @unreadable = []
      text.lines(chomp: true).each.with_index(1) do |line, number|
        next if skipped?(line)

        first, *cells = line.split(SEPARATOR, -1).map { |cell| clean(cell) }
        cells.reject!(&:empty?)
        problem = problem_in(first, cells)
        if problem
          @unreadable << Unreadable.new(line: number, problem: problem)
        else
          @lines << [game_reference(first), cells.map { |cell| Code.new(number, cell) }]
        end
      end
    end

    def clean(cell)
      cell.gsub(Cipher::INVISIBLE, "").gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
    end

    def problem_in(first, cells)
      return :no_game if first.empty?
      return :unknown_link if first.match?(ANY_URL) && !first.match?(STEAM_URL)
      # Titles are shown to everybody, so a key must not end up in one.
      return :key_first if first.match?(KEY_SHAPE) && !first.match?(STEAM_URL)
      return :title_too_long if first.length > TITLE_LENGTH
      return :no_key if cells.empty?
      return :several_keys_in_cell if cells.any? { |cell| cell.upcase.scan(KEY_SHAPE).size > 1 }

      :bad_key unless cells.all? { |cell| CODE_LENGTH.cover?(cell.length) && !cell.match?(/[[:cntrl:]]/) }
    end

    # [:app, id] or [:title, title]
    def game_reference(cell)
      app_id = cell.match(STEAM_URL)&.[](:app_id) || cell[STEAM_APP_ID]
      app_id ? [:app, app_id.to_i] : [:title, cell.squish]
    end

    # Yields every game with its new keys when given a block (the import); the
    # block returns the keys it could not store.
    def build_result
      codes_by_game, duplicates = split_duplicates
      codes_by_game.each do |game, codes|
        refused = block_given? ? yield(game, codes) : []
        game.keys_count = codes.size - refused.size
        refused.each { |code| duplicates << Duplicate.new(line: code.line, hint: code.hint, stored: true) }
      end
      Result.new(games: codes_by_game.map(&:first).select { |game| game.keys_count.positive? },
                 duplicates: duplicates, unreadable: @unreadable)
    end

    # @return [Array] [[Game, [Code]], ...] without the duplicates, and [Duplicate]
    def split_duplicates
      digests = @lines.flat_map { |_, codes| codes.map(&:digest) }
      stored = GiveawayUnit.where(code_digest: digests).pluck(:code_digest).to_set
      seen = Set.new
      games = {}
      duplicates = []

      @lines.each do |reference, codes|
        codes.each do |code|
          if stored.include?(code.digest) || !seen.add?(code.digest)
            duplicates << Duplicate.new(line: code.line, hint: code.hint, stored: stored.include?(code.digest))
          else
            game = game_for(reference)
            # An app id and a title may both mean the same game of the giveaway.
            key = game.item_id || [reference.first, reference.last.to_s.downcase]
            (games[key] ||= [game, []]).last << code
          end
        end
      end
      [games.values, duplicates]
    end

    def game_for(reference)
      type, value = reference
      item = items.detect { |candidate| type == :app ? candidate.steam_app_id == value : same_title?(candidate, value) }
      if item
        Game.new(title: item.title, steam_app_id: item.steam_app_id, item_id: item.id, new_item: false)
      elsif type == :app
        Game.new(title: GiveawayItem.placeholder_title(value), steam_app_id: value, new_item: true)
      else
        Game.new(title: value, new_item: true)
      end
    end

    # Keys never go to a hand-delivered prize that happens to have the same title.
    def items
      @items ||= giveaway.items.where(delivery: "key").order(:position, :id).to_a
    end

    def same_title?(item, title)
      item.title.downcase == title.downcase
    end

    def write(game, codes)
      created = create_item(game) if game.new_item
      game.item_id ||= created.id
      now = Time.current
      rows = codes.map do |code|
        GiveawayUnit.code_attributes(code.text).merge(
          giveaway_id: giveaway.id, giveaway_item_id: game.item_id, created_by_id: actor&.id,
          created_at: now, updated_at: now
        )
      end
      # The unique index has the last word: a key loaded a moment ago elsewhere is left out.
      stored = GiveawayUnit.insert_all(rows, returning: :code_digest).pluck("code_digest")
      created&.destroy! if stored.empty?
      codes.reject { |code| stored.include?(code.digest) }
    end

    def create_item(game)
      giveaway.items.create!(title: game.title, steam_app_id: game.steam_app_id, delivery: "key", platform: platform,
                             position: giveaway.items.maximum(:position).to_i + 1)
    end

    def log(result)
      Log.call("keys_imported", giveaway: giveaway, actor: actor, keys: result.keys_count,
                                games: result.games.size, new_games: result.games.count(&:new_item),
                                duplicates: result.duplicates.size, unreadable: result.unreadable.size)
    end
  end
end
