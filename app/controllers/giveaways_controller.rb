# Fork-only: the list of giveaways and the page of one. Like voting pages they are
# never edge-cached: the numbers on them change, and managers preview drafts here.
# Their HTML holds nothing about the visitor; the app on the giveaway's page asks
# GiveawayParticipationsController.
class GiveawaysController < ApplicationController
  before_action :set_no_cache_header

  # /giveaways/some-game.json
  rescue_from(ActionController::UnknownFormat) { not_found }

  # GET /giveaways
  def index
    @preview = !Settings::Giveaways.enabled
    not_found if @preview && !Giveaways::Access.creator?(current_user)

    # While the feature is off, creators see what they manage, like on the pages.
    @list = Giveaways::List.new(@preview ? Giveaways::Access.scope(current_user) : Giveaway.all)
  end

  # GET /giveaways/:slug
  def show
    @giveaway = Giveaway.find_by(slug: params[:slug].to_s.downcase)
    not_found unless @giveaway&.page? && Giveaways::Access.visible?(current_user, @giveaway)

    @payload = Giveaways::PagePayload.call(@giveaway, locale: params[:locale])
    @stock = Giveaways::Stock.by_item(@giveaway)
    # Winners of a raffle come with the member's state: they appear while the page is open.
    @winners = @giveaway.pool? ? Giveaways::Winners.call(@giveaway) : []
  end
end
