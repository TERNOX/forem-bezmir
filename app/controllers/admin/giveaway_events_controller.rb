module Admin
  # Fork-only: the giveaway log. One giveaway's log is open to whoever manages
  # that giveaway, the log of the whole site only to people with full access.
  class GiveawayEventsController < Admin::GiveawaysBaseController
    PER_PAGE = 100

    def index
      if params[:giveaway_id]
        set_giveaway
      else
        authorize(Giveaway, :administer?)
      end
      events = @giveaway ? @giveaway.events : GiveawayEvent.includes(:giveaway)
      @events = events.order(created_at: :desc, id: :desc).page(params[:page]).per(PER_PAGE)
    end
  end
end
