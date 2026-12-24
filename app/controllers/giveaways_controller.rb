# Fork-only: the page of a giveaway. Like voting pages it is never edge-cached:
# the numbers on it change, and managers preview drafts here. Its HTML holds
# nothing about the visitor; the app on it asks GiveawayParticipationsController.
class GiveawaysController < ApplicationController
  before_action :set_no_cache_header

  # GET /giveaways/:slug
  def show
    @giveaway = Giveaway.find_by(slug: params[:slug].to_s.downcase)
    # Raffles have no page yet.
    not_found unless @giveaway&.pool? && Giveaways::Access.visible?(current_user, @giveaway)

    @payload = Giveaways::PagePayload.call(@giveaway)
    @stock = Giveaways::Stock.by_item(@giveaway)
    @winners = Giveaways::Winners.call(@giveaway)
  end
end
