module Admin
  # Fork-only: shared rules of every giveaway admin page.
  #
  # - Who gets in is decided by GiveawayPolicy, not by InternalPolicy: moderators
  #   and other creators have no other admin section, so they get these pages
  #   without the admin menu. Everybody else sees the usual 404.
  # - Giveaways are loaded through the policy scope only, so another creator's
  #   giveaway, with everything inside it, is "not found".
  # - Nothing here is kept by the browser (no-store): some answers carry keys.
  # - Forms are sent by giveaway_form_controller.js, which keeps what was typed
  #   when there are errors. The server never puts pasted keys into a page.
  class GiveawaysBaseController < Admin::ApplicationController
    CSV_LIMIT = 10_000
    # Otherwise Excel shows Cyrillic as gibberish.
    BYTE_ORDER_MARK = "\uFEFF".freeze

    layout "admin"

    # These pages are English-only; without this, validation errors and dates
    # would come in the site's language.
    around_action :use_english
    before_action :set_no_cache_header
    before_action :hide_admin_navigation

    # A page asked for as .json or .xml.
    rescue_from(ActionController::UnknownFormat) { not_found }

    # What was given to somebody once stays, even if it was taken back since.
    rescue_from ActiveRecord::RecordNotDestroyed do |error|
      given = error.record.errors.of_kind?(:base, :"restrict_dependent_destroy.has_many")
      message = "A member got it, so it stays in the log. Switch the prize off or put the key aside instead." if given
      redirect_back_or_to admin_giveaways_path,
                          flash: { danger: message || error.record.errors.full_messages.to_sentence }
    end

    # A lock was not released in time, for example while many members take games.
    rescue_from ActiveRecord::QueryCanceled, ActiveRecord::LockWaitTimeout, ActiveRecord::Deadlocked do |error|
      raise error if request.get?

      respond_invalid(["The site was busy, so nothing was changed. Try again in a moment."],
                      url_from(request.referer) || admin_giveaways_path)
    end

    protected

    def authorize_admin
      authorize(Giveaway, :index?)
    end

    private

    def use_english(&block)
      I18n.with_locale(:en, &block)
    end

    def hide_admin_navigation
      @hide_admin_navigation = !policy(Giveaway).administer?
      @admin_layout_class = "giveaway-layout"
    end

    def set_giveaway
      @giveaway = policy_scope(Giveaway).find(params[:giveaway_id])
    end

    def respond_saved(path, notice)
      flash[:success] = notice
      respond_to do |format|
        format.json { render json: { location: path } }
        format.html { redirect_to path }
      end
    end

    # @param extra [Hash] more for giveaway_form_controller.js
    def respond_invalid(errors, path, **extra)
      respond_to do |format|
        format.json { render json: { errors: errors, **extra.compact }, status: :unprocessable_entity }
        format.html { redirect_to path, flash: { danger: errors.join(" ") } }
      end
    end

    # @param error [String, nil] what a service in Giveaways:: says; nil when it is done
    def respond_result(error, path, notice)
      error ? respond_invalid([error], path) : respond_saved(path, notice)
    end

    # Why the member doesn't get emails about prizes now, nil when they do.
    def email_problem(user)
      if !::Settings::Giveaways.enabled
        "Giveaways are switched off on the site, so emails about them wait."
      elsif !ForemInstance.smtp_enabled?
        "The site can't send emails now."
      elsif user&.email.blank?
        "The member has no email address."
      end
    end
    helper_method :email_problem

    # Days from the filters, by Kyiv time: from the start of one to the end of another.
    def between_dates(records)
      from, to = %i[from to].map { |name| Date.iso8601(params[name]).in_time_zone if params[name].present? }
      records.where(created_at: from..to&.end_of_day)
    rescue Date::Error
      records
    end

    def send_csv(name, header, rows)
      require "csv"
      csv = CSV.generate(BYTE_ORDER_MARK.dup) do |file|
        file << header
        rows.each { |row| file << row.map { |cell| cell.is_a?(String) ? spreadsheet_text(cell) : cell } }
      end
      send_data csv, filename: "#{name}-#{Date.current}.csv", type: "text/csv; charset=utf-8"
      set_no_cache_header
    end

    # A cell starting with one of these would run as a formula in a spreadsheet.
    # Keys normally start with a letter or a digit and stay as they are.
    def spreadsheet_text(text)
      text.start_with?("=", "+", "-", "@", "\t", "\r") ? "'#{text}" : text
    end

    def csv_time(time)
      time&.strftime("%Y-%m-%d %H:%M")
    end

    def log(action, **details)
      Giveaways::Log.call(action, giveaway: @giveaway, actor: current_user, **details)
    end

    # Names of the attributes a save changed, without the ones that follow from others.
    def changed_names(record)
      record.saved_changes.keys - %w[updated_at description_html metadata_status game_id]
    end
  end
end
