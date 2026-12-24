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
  # with "#" are skipped. A header row may tell otherwise (ImportHeader).
  #
  # Cells that don't look like a key (KeyShape), such as a store or a price, are left
  # out and listed as doubtful, until somebody says that these are keys too. That
  # answer is the doubtful_token of the list they saw, so it counts for nothing else.
  #
  # #preview only reads, #import writes; both return the same Result. A Result
  # never holds a key: problems are reported by line number, duplicates by the
  # last characters, and in a doubtful cell whatever looks like a key is hidden.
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
      header: "this is the header of the table",
      several_keys_in_cell: "several keys in one cell: put “|” between them",
      bad_key: "a key must have #{CODE_LENGTH.min} to #{CODE_LENGTH.max} characters"
    }.freeze
    ERRORS = {
      empty: "Nothing to import: paste at least one line.",
      too_many_lines: "Too many lines: paste at most #{MAX_LINES} at a time.",
      too_long: "The text is too long: paste it in parts.",
      changed: "The list is not the one you checked. Look at it again."
    }.freeze

    # item_id is nil in a preview of a game that is not in the giveaway yet.
    # from_number: a new game that was written as a bare number ("2048"), which
    # may have been meant as a title.
    Game = Struct.new(:title, :steam_app_id, :item_id, :new_item, :keys_count, :from_number, keyword_init: true)
    Duplicate = Struct.new(:line, :hint, :stored, keyword_init: true) do
      def message
        stored ? "the key …#{hint} is already in a giveaway" : "the key …#{hint} is repeated in this paste"
      end
    end
    Unreadable = Struct.new(:line, :problem, keyword_init: true) do
      def message
        PROBLEMS.fetch(problem)
      end
    end
    # A cell that doesn't look like a key. possible: can it be stored as one at all?
    Doubtful = Struct.new(:line, :text, :possible, keyword_init: true)
    # doubtful_taken: were the possible ones of them taken as keys?
    Result = Struct.new(:games, :duplicates, :unreadable, :doubtful, :doubtful_token, :doubtful_taken, :error,
                        keyword_init: true) do
      def keys_count
        games.sum(&:keys_count)
      end

      # Doubtful cells that are not among the keys.
      def left_out
        doubtful_taken ? doubtful.reject(&:possible) : doubtful
      end

      # Skipped lines and keys in the order of the paste: "Line 3: no key: …".
      def problems
        (unreadable + duplicates).sort_by(&:line).map { |problem| "Line #{problem.line}: #{problem.message}" }
      end

      def error_message
        ERRORS[error]
      end
    end

    # A key while it is in memory. Not a Struct, so that no error report or
    # console output prints it.
    class Code
      attr_reader :line, :text, :digest

      # @param doubtful [Boolean] true when it doesn't look like a key
      def initialize(line, text, doubtful: false)
        @line = line
        @text = text
        @doubtful = doubtful
        @digest = Cipher.digest(text)
      end

      def doubtful?
        @doubtful
      end

      def possible?
        CODE_LENGTH.cover?(text.length) && !text.match?(/[[:cntrl:]]/)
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

    # What the first cell of a line means.
    #
    # @return [Symbol, nil] what is wrong with it
    def self.game_problem(cell)
      return :no_game if cell.empty?
      return if cell.match?(STEAM_URL)
      return :unknown_link if cell.match?(ANY_URL)
      # Titles are shown to everybody, so a key must not end up in one.
      return :key_first if cell.match?(KEY_SHAPE)

      :title_too_long if cell.length > TITLE_LENGTH
    end

    # @return [Hash] title and steam_app_id of a prize written as text, a link or an app id
    def self.game_attributes(cell)
      app_id = cell.match(STEAM_URL)&.[](:app_id) || cell[STEAM_APP_ID]
      return { title: cell.squish, steam_app_id: nil } unless app_id

      { title: GiveawayItem.placeholder_title(app_id.to_i), steam_app_id: app_id.to_i }
    end

    # @param platform [String] the platform of games that are not in the giveaway yet
    # @param doubtful [String, nil] doubtful_token of the list somebody said "these are keys too" about
    def initialize(giveaway:, text:, actor:, platform: "steam", doubtful: nil)
      @giveaway = giveaway
      @text = text.to_s
      @actor = actor
      @platform = platform
      @accepted_token = doubtful.presence
    end

    def preview
      error = read
      return failure(error) if error

      build_result
    end

    # All or nothing. The lock keeps two imports into the same giveaway from
    # creating the same game twice.
    def import
      error = read
      return failure(error) if error

      Giveaway.transaction do
        Giveaways.lock_users(actor)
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

    attr_reader :giveaway, :text, :actor, :platform, :accepted_token

    def failure(error)
      Result.new(games: [], duplicates: [], unreadable: [], doubtful: [], error: error)
    end

    # @return [Symbol, nil] what is wrong with the text as a whole
    def read
      error = text_error
      return error if error

      parse
      :changed if accepted_token && accepted_token != doubtful_token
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

    # Fills @lines ([first cell, [Code]] pairs) and @unreadable.
    def parse
      @lines = []
      @unreadable = []
      @doubtful_codes = nil
      header = nil
      started = false
      text.lines(chomp: true).each.with_index(1) do |line, number|
        cells = line.split(SEPARATOR, -1).map { |cell| clean(cell) }
        # "#" alone may be the name of the first column: "#, Game, Code".
        next if skipped?(line) && (started || cells.first != "#" || ImportHeader.of(cells).nil?)

        header = ImportHeader.of(cells) unless started
        problem = header && !started ? :header : read_line(number, cells, header)
        started = true
        @unreadable << Unreadable.new(line: number, problem: problem) if problem
      end
    end

    def clean(cell)
      cell.gsub(Cipher::INVISIBLE, "").gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
    end

    # @return [Symbol, nil] why nothing of the line can be read
    def read_line(number, cells, header)
      game_index = header&.game_index || 0
      game = cells[game_index].to_s
      codes = cells.each_with_index.filter_map do |cell, index|
        next if index == game_index || cell.empty?

        Code.new(number, cell, doubtful: header&.no_keys?(index) || !KeyShape.key?(cell))
      end
      problem = problem_in(game, codes)
      return problem if problem

      @lines << [game, codes]
      nil
    end

    def problem_in(game, codes)
      problem = self.class.game_problem(game)
      return problem if problem
      return :no_key if codes.empty?
      return :several_keys_in_cell if codes.any? { |code| code.text.upcase.scan(KEY_SHAPE).size > 1 }

      :bad_key if codes.none?(&:possible?)
    end

    def doubtful_codes
      @doubtful_codes ||= @lines.flat_map(&:last).select(&:doubtful?)
    end

    # Changes with every doubtful cell and its line.
    def doubtful_token
      return if doubtful_codes.empty?

      Digest::SHA256.hexdigest(doubtful_codes.map { |code| [code.line, code.text] }.to_json).first(32)
    end

    def wanted?(code)
      code.possible? && (!code.doubtful? || accepted_token.present?)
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
                 duplicates: duplicates, unreadable: @unreadable, doubtful_token: doubtful_token,
                 doubtful_taken: accepted_token.present?,
                 doubtful: doubtful_codes.map do |code|
                   Doubtful.new(line: code.line, text: KeyShape.mask(code.text).truncate(80), possible: code.possible?)
                 end)
    end

    # @return [Array] [[Game, [Code]], ...] without the duplicates, and [Duplicate]
    def split_duplicates
      lines = @lines.map { |cell, codes| [cell, codes.select { |code| wanted?(code) }] }
      digests = lines.flat_map { |_, codes| codes.map(&:digest) }
      stored = GiveawayUnit.where(code_digest: digests).pluck(:code_digest).to_set
      seen = Set.new
      games = {}
      duplicates = []

      lines.each do |cell, codes|
        codes.each do |code|
          if stored.include?(code.digest) || !seen.add?(code.digest)
            duplicates << Duplicate.new(line: code.line, hint: code.hint, stored: stored.include?(code.digest))
          else
            game = game_for(cell)
            # An app id and a title may both mean the same game of the giveaway.
            key = game.item_id || [game.steam_app_id, game.title.downcase]
            (games[key] ||= [game, []]).last << code
          end
        end
      end
      [games.values, duplicates]
    end

    def game_for(cell)
      title, app_id = self.class.game_attributes(cell).values_at(:title, :steam_app_id)
      item = items.detect { |candidate| app_id ? candidate.steam_app_id == app_id : same_title?(candidate, title) }
      if item
        Game.new(title: item.title, steam_app_id: item.steam_app_id, item_id: item.id, new_item: false)
      else
        Game.new(title: title, steam_app_id: app_id, new_item: true, from_number: cell.match?(STEAM_APP_ID))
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
                                duplicates: result.duplicates.size, unreadable: result.unreadable.size,
                                left_out: result.left_out.size)
    end
  end
end
