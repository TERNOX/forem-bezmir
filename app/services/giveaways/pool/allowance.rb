module Giveaways
  module Pool
    # How many rerolls and games a member of a pool has, and has left. Depends on
    # the reputation at this moment, so earning some during the giveaway helps.
    class Allowance
      attr_reader :rerolls, :awards, :awards_used

      def self.today
        Time.current.in_time_zone(TIME_ZONE).to_date
      end

      def initialize(giveaway, user, participation)
        @giveaway = giveaway
        @participation = participation
        @rerolls, @awards = giveaway.allowance_for(user.reputation_score).values_at(:rerolls, :awards)
        @awards_used = giveaway.awards.current.where(user_id: user.id).count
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

      def limit_reached?
        awards_used >= awards
      end

      # Second and later games wait, so that everybody gets a first pick.
      #
      # @return [Time, nil] nil when there is nothing to wait for
      def extra_opens_at
        return if awards < 2

        opens_at = giveaway.started_at&.+(giveaway.extra_awards_delay_hours.hours)
        opens_at if opens_at&.future?
      end

      private

      attr_reader :giveaway, :participation

      def daily?
        giveaway.reroll_reset == "daily"
      end

      def used_today
        participation.rerolls_used_on_day(self.class.today)
      end
    end
  end
end
