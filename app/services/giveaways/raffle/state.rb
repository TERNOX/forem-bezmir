module Giveaways
  module Raffle
    # What the page of a raffle shows, as JSON: for everybody how many take part and,
    # after the draw, who won; for the member whether they take part and how it ended.
    class State
      include Rails.application.routes.url_helpers

      WINNERS = 100

      def self.call(...)
        new(...).call
      end

      # @param user [User, nil]
      def initialize(giveaway, user, participation)
        @giveaway = giveaway
        @user = user
        @participation = participation
      end

      def call
        {
          entered: entered?,
          entrantsCount: giveaway.participations.entrants.count,
          # Here as well as in the page: they can be moved while it is open.
          opensAt: giveaway.opens_at&.iso8601,
          closesAt: giveaway.closes_at&.iso8601,
          result: result,
          winners: winners.map { |award| winner(award) },
          winnersMore: winners.size < WINNERS ? 0 : Winners.call(giveaway, limit: nil).count - WINNERS
        }
      end

      private

      attr_reader :giveaway, :user, :participation

      def entered?
        participation&.entered_at.present? && !participation.blocked?
      end

      # won: the draw chose the member; given: a prize without the draw; taken_back:
      # nothing is left of what they got. All three keep them out of another draw here.
      # lost: they took part, and somebody else won. A prize taken back with the whole
      # raffle is only mentioned while the raffle is cancelled.
      def result
        if own_awards.any?
          current = own_awards.reject(&:revoked?)
          return :taken_back if current.empty?

          current.any? { |award| award.source == "draw" } ? :won : :given
        elsif entered? && giveaway.phase == :drawn
          :lost
        end
      end

      def own_awards
        @own_awards ||= if user
                          awards = giveaway.cancelled? ? giveaway.awards : giveaway.awards.counted
                          awards.where(user_id: user.id).to_a
                        else
                          []
                        end
      end

      def winners
        @winners ||= Winners.call(giveaway, limit: WINNERS).reorder(:id).to_a
      end

      def winner(award)
        { username: award.user.username, path: award.user.path, title: award.item.title }
      end
    end
  end
end
