module Giveaways
  # Accounts a moderator has compared with this member in this giveaway and found to
  # be other people: approving a held prize says so about every account it was held
  # for, and it is true in both directions.
  #
  # Read from the approved awards every time. When such a prize is taken back, so is
  # what the approval said.
  class ClearedPairs
    def initialize(giveaway, user)
      approved = giveaway.awards.current.where.not(reviewed_at: nil).select(:id, :user_id, :signals).to_a
      own, others = approved.partition { |award| award.user_id == user.id }
      own_award_ids = giveaway.awards.where(user_id: user.id).ids

      compared = own.flat_map(&:suspected_matches)
      about_member = others.select do |award|
        award.suspected_matches.any? do |match|
          match["user_id"] == user.id || own_award_ids.include?(match["award_id"])
        end
      end
      # Whose prizes they are now: accounts can be joined.
      owners = giveaway.awards.where(id: compared.pluck("award_id")).pluck(:user_id, :recipient_label)
      @user_ids = compared.pluck("user_id") + owners.map(&:first) + about_member.map(&:user_id)
      @deleted = owners.filter_map { |user_id, label| label if user_id.nil? }
    end

    # @param match [Signals::Match]
    def cover?(match)
      return @user_ids.include?(match.user_id) if match.user_id

      @deleted.any? && @deleted.include?(GiveawayAward.where(id: match.award_id).pick(:recipient_label))
    end
  end
end
