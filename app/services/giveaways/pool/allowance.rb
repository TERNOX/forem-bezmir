module Giveaways
  module Pool
    # How many rerolls and games a member of a pool has, and has left. Depends on
    # the reputation at this moment, so earning some during the giveaway helps.
    #
    # awards and awards_used are about free games, the ones an admin gave included.
    # Games bought for credits come on top: they never use up a free one.
    class Allowance
      attr_reader :rerolls, :awards, :awards_used, :awards_bought

      def self.today
        Time.current.in_time_zone(TIME_ZONE).to_date
      end

      def initialize(giveaway, user, participation)
        @giveaway = giveaway
        @user = user
        @participation = participation
        @rerolls, @awards = giveaway.allowance_for(user.reputation_score).values_at(:rerolls, :awards)
        prices = giveaway.awards.current.where(user_id: user.id).pluck(:paid_credits)
        @awards_bought = prices.count(&:positive?)
        @awards_used = prices.size - awards_bought
      end

      # Within the whole budget, or today's one when it starts anew every day.
      def rerolls_left
        [rerolls - (daily? ? used_today : participation.rerolls_used), 0].max
      end

      # What can be spent right now.
      def rerolls_left_today
        cap = giveaway.reroll_daily_cap
        return rerolls_left if daily? || cap.nil?

        rerolls_left.clamp(0, [cap - used_today, 0].max)
      end

      def free_left?
        awards_used < awards
      end

      # How many more games the member may buy. Not about the balance: credits can be
      # earned while the giveaway is open, so the cards stay.
      def purchases_left
        return 0 unless giveaway.sells_games?

        free_slots = GiveawayAward::SLOTS.max - awards_used - awards_bought
        [giveaway.credit_awards_max - awards_bought, free_slots].min.clamp(0..)
      end

      # Nothing more to take, neither free nor for credits.
      def limit_reached?
        !free_left? && purchases_left.zero?
      end

      def first_game?
        (awards_used + awards_bought).zero?
      end

      # Second and later games wait, so that everybody gets a first pick.
      #
      # @return [Time, nil] nil when there is nothing to wait for
      def extra_opens_at
        return if awards < 2 && !giveaway.sells_games?

        opens_at = giveaway.started_at&.+(giveaway.extra_awards_delay_hours.hours)
        opens_at if opens_at&.future?
      end

      # Could the member take a game at this very moment? Not while they wait for the
      # next one or have too few credits for it.
      def can_take_now?
        return false if limit_reached? || (!first_game? && extra_opens_at)

        free_left? || Credits.balance(user) >= giveaway.credit_award_cost
      end

      private

      attr_reader :giveaway, :user, :participation

      def daily?
        giveaway.reroll_reset == "daily"
      end

      def used_today
        participation.rerolls_used_on_day(self.class.today)
      end
    end
  end
end
