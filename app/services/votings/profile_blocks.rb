# Fork-only: the blocks with a member's picks on their profile page, one per
# voting that has the block on (Voting#profile_block_active?) and in which
# the member sent a ballot and chose to show it (VotingBallot#show_on_profile).
#
# A profile costs one query on the small votings table while no voting has the
# block on, and one indexed ballot lookup on top while one does.
module Votings
  class ProfileBlocks
    # featured: the Votings::BallotPicks::Pick the block shows (the ranked
    # nomination the voting is named after, else the ballot's first answer).
    Block = Struct.new(:voting, :ballot, :featured, keyword_init: true) do
      def share_path
        Rails.application.routes.url_helpers.voting_share_path(voting.slug, ballot.user.username, ballot.share_token)
      end
    end

    # @return [Array<Block>] newest voting first; empty for nobody to show
    def self.for(user, now: Time.current)
      return [] unless user&.persisted?

      voting_ids = Voting.with_active_profile_block(now).order(id: :desc).ids
      return [] if voting_ids.empty?

      ballots = VotingBallot.where(user_id: user.id, voting_id: voting_ids, show_on_profile: true)
        .where.not(submitted_at: nil)
        .includes(:choices, voting: { categories: { nominees: :game } })
        .to_a
      # The share page 404s for them, and the block would link to it.
      return [] if ballots.empty? || Votings::Eligibility.restricted_user?(user)

      ballots.sort_by { |ballot| voting_ids.index(ballot.voting_id) }.filter_map do |ballot|
        ballot.user = user
        picks = Votings::BallotPicks.call(ballot, ballot.voting.categories.to_a)
        featured = Votings::BallotPicks.featured(picks, ballot.voting.title) || picks.first
        Block.new(voting: ballot.voting, ballot: ballot, featured: featured) if featured
      end
    end
  end
end
