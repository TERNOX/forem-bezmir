module Giveaways
  module Raffle
    # Draws the winners of a raffle and gives them the prizes: all of it or nothing.
    #
    # The site does it once for every closing time (DrawRaffleWorker); whether that
    # is done is read under the lock (Giveaway#winners_drawn?). Afterwards whoever
    # runs the raffle can draw again for prizes that are left, came later or were
    # taken back.
    #
    # Every entrant who may take part has the same chance. When the giveaway refuses
    # second accounts, that is one chance for a person (People); when it holds them, a
    # win waits for a check as soon as another entrant looks like the winner (Signals).
    class Draw
      # error: why nothing was drawn, for the admin page. left: prizes nobody got.
      # final: it was the draw for the closing time, not one for prizes left after it.
      Result = Struct.new(:error, :awards, :left, :final, keyword_init: true)

      # Another change of the giveaway or of a winner's account was in the way.
      BUSY = [ActiveRecord::LockWaitTimeout, ActiveRecord::Deadlocked, ActiveRecord::RecordNotUnique].freeze
      ATTEMPTS = 3
      PAUSE = 0.3

      def self.call(...)
        new(...).call
      end

      # @param actor [User, nil] who draws by hand; nil: the site itself
      # @param expected_prizes [Integer, nil] how many the person saw on the page
      # @param random [#rand] for specs
      def initialize(giveaway:, actor: nil, expected_prizes: nil, random: SecureRandom)
        @giveaway = giveaway
        @actor = actor
        @expected_prizes = expected_prizes
        @random = random
      end

      def call
        attempts ||= 0
        result = Giveaways.exclusively(giveaway, actor) do |current|
          @giveaway = current
          perform
        end
        tell(result)
        result
      rescue *BUSY
        raise if (attempts += 1) >= ATTEMPTS

        sleep(PAUSE)
        retry
      end

      private

      attr_reader :giveaway, :actor, :expected_prizes, :random

      def perform
        prizes = giveaway.available_units.count
        problem = problem_with(prizes)
        return Result.new(error: problem, awards: [], left: prizes) if problem

        now = Time.current
        candidates = giveaway.entrants_without_prize
        # Before the prizes are given: then the winners are not among them any more.
        entrants = candidates.count
        eligible = Eligibility.select_members(giveaway, candidates)
        eligible, second_accounts = People.new(giveaway).split(eligible) if giveaway.duplicate_policy == "block"
        awards = give_away(eligible.shuffle(random: random))
        # A later draw for the rest changes nothing about when the raffle ended. Without
        # validations, so that no other field can keep the winners waiting.
        final = !giveaway.winners_drawn?
        giveaway.update_columns(drawn_at: now, updated_at: now) if final
        left = prizes - awards.size
        log_second_accounts(second_accounts) if second_accounts.present?
        Log.call("raffle_drawn", giveaway: giveaway, actor: actor, entrants: entrants,
                                 eligible: eligible.size, second_accounts: second_accounts.to_a.size,
                                 winners: awards.size, held: awards.count(&:held?), left: left)
        Result.new(awards: awards, left: left, final: final)
      end

      def problem_with(prizes)
        if !::Settings::Giveaways.enabled
          "Giveaways are switched off on the site, so nobody can win now."
        elsif !giveaway.raffle? || !giveaway.published?
          "Only a published raffle has a draw."
        elsif giveaway.closes_at.nil? || giveaway.closes_at.future?
          "Members can still enter this raffle. The site draws the winners when it closes."
        elsif actor.nil?
          "The winners are drawn already." if giveaway.winners_drawn?
        elsif giveaway.winners_drawn? && prizes.zero?
          "There are no prizes left to draw."
        elsif expected_prizes && expected_prizes != prizes
          "Nothing was drawn: the number of prizes has changed since you opened this page. Reload it and look again."
        end
      end

      # The prizes in their order on the page, the winners in the order they were drawn.
      def give_away(members)
        units = giveaway.available_units.preload(:item)
          .order("giveaway_items.position, giveaway_items.id, giveaway_units.id")
          .limit(members.size).lock("FOR UPDATE OF giveaway_units").to_a
        awards = []
        members.each do |member|
          break if units.empty?

          # Anew for everybody, so that a second account sees the prize of the first one.
          signals = signals_of(member) if still_there?(member)
          if signals.nil?
            next
          elsif signals.verdict == :refuse
            Awards::Give.refuse(giveaway: giveaway, user: member, signals: signals, actor: actor)
          else
            awards << Awards::Give.call(unit: units.shift, user: member, source: "draw", signals: signals,
                                        actor: actor)
          end
        end
        awards
      end

      # With "block" only one account of a person is left here, so just prizes count.
      def signals_of(member)
        Signals.new(giveaway, member, entrants: giveaway.duplicate_policy == "hold")
      end

      # Once for everybody, however often the raffle is drawn. There can be thousands.
      def log_second_accounts(passed)
        known = giveaway.events.where(action: "claim_blocked").pluck(:user_id).to_set
        fresh = passed.reject { |one| known.include?(one.user.id) }
        existing = lock_accounts(fresh.map { |one| one.user.id }).to_set
        fresh.select! { |one| existing.include?(one.user.id) }
        Log.many("claim_blocked", giveaway: giveaway, actor: actor, rows: fresh.map do |one|
          { user: one.user, same: one.same.join(", "), as: one.as }
        end)
      end

      # Accounts come first in the lock order, but who wins is known only now, and
      # locking all entrants would hold up too many. NOWAIT never waits, so nobody can
      # wait for each other: when a winner's account is being deleted or changed, the
      # whole draw starts anew.
      def still_there?(member)
        lock_accounts(member.id).any?
      end

      def lock_accounts(ids)
        User.lock("FOR KEY SHARE NOWAIT").where(id: ids).order(:id).ids
      end

      # The winners, and whoever runs the raffle. What gets lost here is repaired by
      # TickWorker.
      def tell(result)
        result.awards.each do |award|
          DeliverAwardWorker.queue(award)
          Notifications::GiveawayAwardWorker.queue(award, "won")
        end
        RaffleSummaryWorker.queue(giveaway) if result.final
      end
    end
  end
end
