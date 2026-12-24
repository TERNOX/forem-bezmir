module Giveaways
  # Saves a new raffle together with its prize from one short form, all or
  # nothing. The prize is one game with pasted keys, or copies sent by hand; it
  # may be left out and added later.
  class RaffleCreator
    DOUBTFUL_SHOWN = 20

    # @return [Array<String>] what to fix; empty when everything was saved
    def self.call(...)
      new(...).call
    end

    # The question that goes with the errors when some keys don't look like keys, see
    # KeyImporter. nil when there is nothing to ask.
    attr_reader :doubtful_token

    # @param doubtful [String, nil] the token, when the answer was "these are keys too"
    def initialize(giveaway:, prize:, keys:, copies:, actor:, doubtful: nil)
      @giveaway = giveaway
      @prize = prize.to_s.strip
      @keys = keys.to_s
      @copies = copies.to_s.strip
      @actor = actor
      @doubtful = doubtful
    end

    def call
      errors = input_errors
      return errors if errors.any?

      giveaway.title = title_from_prize if giveaway.title.blank?
      Giveaway.transaction do
        errors = giveaway.save ? add_prize : giveaway.errors.full_messages
        raise ActiveRecord::Rollback if errors.any?
      end
      errors
    end

    private

    attr_reader :giveaway, :prize, :keys, :copies, :actor, :doubtful

    def input_errors
      return [] if [prize, keys, copies].all?(&:blank?)
      return ["Say what the prize is: a Steam link or a title."] if prize.blank?

      problem = KeyImporter.game_problem(prize)
      return ["Prize: #{KeyImporter::PROBLEMS.fetch(problem)}."] if problem

      amount_errors
    end

    def amount_errors
      if keys.blank? && copies.blank?
        ["Paste at least one key, or say how many copies you will send by hand."]
      elsif keys.present? && copies.present?
        ["Paste keys or give a number of copies, not both. You can add the other kind later."]
      elsif copies.present? && !copies_count
        ["Copies to send by hand: a number from 1 to #{GiveawayItem::MAX_MANUAL_UNITS}."]
      else
        []
      end
    end

    def copies_count
      count = Integer(copies, 10, exception: false)
      count if count&.between?(1, GiveawayItem::MAX_MANUAL_UNITS)
    end

    def add_prize
      return [] if prize.blank?

      keys.present? ? import_keys : add_copies
    end

    # Unlike the big paste there is no preview here, so nothing is skipped silently.
    def import_keys
      text = KeyImporter.text_for_single_game(prize, keys)
      result = KeyImporter.new(giveaway: giveaway, text: text, actor: actor, doubtful: doubtful).import
      result.error ? [result.error_message] : result.problems + questions(result)
    end

    # As errors: the form stays open, and nothing is saved before the answer.
    def questions(result)
      cells = result.left_out
      @doubtful_token = result.doubtful_token if cells.any?(&:possible)
      lines = cells.first(DOUBTFUL_SHOWN).map do |cell|
        "Line #{cell.line}: “#{cell.text}” #{cell.possible ? "doesn't look like a key" : "can't be a key"}."
      end
      lines << "And #{cells.size - DOUBTFUL_SHOWN} more." if cells.size > DOUBTFUL_SHOWN
      lines
    end

    def add_copies
      game = KeyImporter.game_attributes(prize)
      item = giveaway.items.create!(**game, delivery: "manual", position: 1,
                                            platform: game[:steam_app_id] ? "steam" : "other")
      item.add_manual_units!(copies_count, created_by: actor)
      []
    end

    # A title stays as it is, a Steam link gives the name inside it (…/app/1145360/Hades_II/).
    # Nil for a bare app id.
    def title_from_prize
      return if prize.match?(KeyImporter::STEAM_APP_ID)
      return prize.squish unless prize.match?(KeyImporter::STEAM_URL)

      CGI.unescape(prize[%r{/app/\d+/([^/?#]+)}, 1].to_s).scrub("").tr("_", " ").squish.presence
    end
  end
end
