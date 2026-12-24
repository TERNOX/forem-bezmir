module Giveaways
  module Pool
    # Something a member does in a pool, in one transaction and under the locks
    # described in Giveaways. Subclasses implement #perform.
    #
    # Nothing the browser says is trusted, and nothing loaded before the locks is
    # used: the member, the giveaway and the participation are read again.
    class MemberAction
      # error: nil when done, otherwise the code for the answer; reason goes with
      # :not_eligible (Eligibility::REASONS).
      Result = Struct.new(:error, :reason, :award, keyword_init: true)

      def self.call(...)
        new(...).call
      end

      def initialize(giveaway:, user:)
        @giveaway = giveaway
        @user = user
      end

      # The unique indexes have the last word, and PostgreSQL may cancel one of
      # two transactions that wait for each other. Either way everything is
      # undone, and the second try sees what the other request did.
      def call
        attempts ||= 0
        # A query remembered from before the locks would give an old answer.
        Giveaway.uncached do
          Giveaway.transaction(requires_new: true) do
            lock_rows
            perform
          end
        end
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked
        raise if (attempts += 1) > 1

        retry
      end

      private

      attr_reader :giveaway, :user, :participation, :eligibility

      def lock_rows
        @user = User.lock("FOR KEY SHARE").find(@user.id)
        @giveaway = Giveaway.lock("FOR SHARE").find(@giveaway.id)
        lock_participation
        @eligibility = Eligibility.call(giveaway, user, participation)
      end

      def lock_participation
        @participation = giveaway.participations.lock.find_by(user_id: user.id)
      end

      # Counted anew on every call.
      def allowance
        Allowance.new(giveaway, user, participation)
      end

      # Replaces the cards that are gone, free of charge.
      def refresh_offer
        offer = Offer.new(giveaway, participation)
        log("offer_drawn", cards: titles(offer.item_ids)) if offer.refresh!
      end

      def refuse(error)
        Result.new(error: error)
      end

      def refuse_ineligible
        Result.new(error: :not_eligible, reason: eligibility.reason)
      end

      def titles(item_ids)
        giveaway.items.where(id: item_ids).pluck(:title)
      end

      def log(action, **details)
        Log.call(action, giveaway: giveaway, user: user, actor: user, **details)
      end
    end
  end
end
