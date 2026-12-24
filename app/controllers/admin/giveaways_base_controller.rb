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
    layout "admin"

    # These pages are English-only; without this, validation errors and dates
    # would come in the site's language.
    around_action :use_english
    before_action :set_no_cache_header
    before_action :hide_admin_navigation

    rescue_from ActiveRecord::RecordNotDestroyed do |error|
      redirect_back_or_to admin_giveaways_path, flash: { danger: error.record.errors.full_messages.to_sentence }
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

    def respond_invalid(errors, path)
      respond_to do |format|
        format.json { render json: { errors: errors }, status: :unprocessable_entity }
        format.html { redirect_to path, flash: { danger: errors.join(" ") } }
      end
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
