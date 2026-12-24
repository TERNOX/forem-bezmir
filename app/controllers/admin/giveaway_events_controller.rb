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
      @events = filtered.order(created_at: :desc, id: :desc)
      respond_to do |format|
        format.html { @events = @events.page(params[:page]).per(PER_PAGE) }
        format.csv { send_log }
      end
    end

    private

    def filtered
      events = @giveaway ? @giveaway.events : GiveawayEvent.includes(:giveaway)
      events = events.where(action: params[:what]) if params[:what].in?(GiveawayEvent::ACTIONS)
      if params[:who].present?
        name = "%#{GiveawayEvent.sanitize_sql_like(params[:who].strip.delete_prefix('@'))}%"
        events = events.where("user_label ILIKE :name OR actor_label ILIKE :name", name: name)
      end
      between_dates(events)
    end

    def send_log
      rows = @events.limit(CSV_LIMIT).map do |event|
        [csv_time(event.created_at), helpers.giveaway_event_label(event),
         event.giveaway&.title || event.data["giveaway_title"], event.data["item_title"],
         event.user_label&.delete_prefix("@"), event.actor_label&.delete_prefix("@"),
         helpers.giveaway_event_details(event)]
      end
      send_csv("#{@giveaway&.slug || 'giveaways'}-log",
               ["When", "What", "Giveaway", "Prize", "Member", "Done by", "Details"], rows)
    end
  end
end
