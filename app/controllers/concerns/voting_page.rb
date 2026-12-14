# Fork-only: renders a voting page; shared by VotingsController (/vote/:slug)
# and StoriesController (top-level /:slug votings).
module VotingPage
  extend ActiveSupport::Concern

  private

  def render_voting_page(voting)
    @voting = voting
    @voting_payload = Votings::PagePayload.call(voting)
    render template: "votings/show"
  end

  def viewable_voting?(voting)
    voting.present? && (voting.published? || current_user&.any_admin?)
  end

  # The voting served at /<slug>, if the visitor may see it: a draft is there for
  # admins only, the same as at /vote/<slug>.
  def top_level_voting(slug)
    voting = Voting.find_by(slug: slug.to_s.downcase, top_level_path: true)
    voting if viewable_voting?(voting)
  end
end
