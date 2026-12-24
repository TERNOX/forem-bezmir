module Giveaways
  # Pairs of accounts a moderator has compared in this giveaway and found to be
  # different people: approving a held prize says so about every account it was held
  # for, and it is true in both directions.
  #
  # Read from the approved awards every time. When such a prize is taken back, so is
  # what the approval said.
  class ClearedPairs
    def initialize(giveaway)
      approved = giveaway.awards.current.where.not(reviewed_at: nil)
        .select(:id, :user_id, :recipient_label, :signals).to_a
      compared = approved.flat_map do |award|
        award.suspected_matches.map { |match| [award.user_id || award.recipient_label, match] }
      end
      # Whose prizes they are now: accounts can be joined.
      owners = giveaway.awards.where(id: compared.filter_map { |_, match| match["award_id"] })
        .pluck(:id, :user_id, :recipient_label).to_h { |id, user_id, label| [id, user_id || label] }

      @pairs = compared.flat_map do |one, match|
        [match["user_id"], owners[match["award_id"]]].compact.map { |other| Set[one, other] }
      end.to_set
    end

    # @param one [Integer, String] the id of an account, or the label on its prize when
    #   the account is deleted
    def cover?(one, other)
      @pairs.include?(Set[one, other])
    end

    # Accounts that are in some pair, to skip the comparison for all the others.
    #
    # @return [Set]
    def accounts
      @accounts ||= @pairs.reduce(Set.new, :merge)
    end
  end
end
