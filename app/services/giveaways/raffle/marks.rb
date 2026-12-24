module Giveaways
  module Raffle
    # Entrants of a raffle that look like one person, for whoever runs it. An entry
    # remembers only the accounts that were there before it (Enter), so here every
    # pair counts for both, whoever came first. Accounts deleted since are left out.
    class Marks
      # @return [Hash{Integer => Hash{Integer => Array<String>}}] user id => the other
      #   accounts => what they have in common (Signals::KINDS)
      def self.pairs(giveaway)
        flagged = giveaway.participations.where("flags ? 'matches'").pluck(:user_id, :flags)
        found = flagged.flat_map do |user_id, flags|
          flags["matches"].map { |match| [user_id, match["user_id"], match["by"]] }
        end
        existing = User.where(id: found.map(&:second).uniq).ids.to_set

        found.each_with_object({}) do |(user_id, other_id, by), pairs|
          # Two accounts of a pair may have been joined since.
          next if other_id == user_id || existing.exclude?(other_id)

          [[user_id, other_id], [other_id, user_id]].each do |one, other|
            others = (pairs[one] ||= {})
            others[other] = others.fetch(other, []) | by
          end
        end
      end
    end
  end
end
