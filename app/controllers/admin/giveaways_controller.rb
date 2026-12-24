module Admin
  # Fork-only: game key giveaways, both kinds. See Admin::GiveawaysBaseController
  # for the rules shared with prizes, keys, the log and the settings.
  class GiveawaysController < Admin::GiveawaysBaseController
    PER_PAGE = 30
    COMMON_ATTRIBUTES = %i[
      title slug description_markdown banner_image remove_banner_image opens_at closes_at
      min_reputation require_account_before_start account_cutoff_at allow_staff show_winners
      duplicate_policy hold_on_ip_match notify_email
    ].freeze
    POOL_ATTRIBUTES = %i[
      base_rerolls base_awards reroll_reset reroll_daily_cap extra_awards_delay_hours
      credit_award_cost credit_awards_max pool_visibility
    ].freeze

    before_action :set_giveaway, only: %i[show edit update destroy publish cancel]

    def index
      @giveaways = policy_scope(Giveaway).includes(:created_by).order(created_at: :desc)
        .page(params[:page]).per(PER_PAGE)
      @stock = Giveaways::Stock.by_giveaway(@giveaways.map(&:id))
      waiting = GiveawayAward.undelivered.where(giveaway_id: policy_scope(Giveaway).select(:id))
      @to_send = waiting.pending.group(:giveaway_id).count
      @to_check = waiting.held.group(:giveaway_id).count
    end

    def show
      @items = @giveaway.items.includes(:game).to_a
      @stock = Giveaways::Stock.by_item(@giveaway)
      # In a raffle nobody wins twice, so there two prizes of one game do no harm.
      @same_games = @giveaway.pool? ? Giveaways::SameGames.pairs(@items) : []
      @events = @giveaway.events.order(created_at: :desc, id: :desc).limit(5)
      @awards_count = @giveaway.awards.group(:status).count
    end

    # First the kind, then its short form.
    def new
      return unless params[:kind].in?(Giveaway::KINDS)

      @giveaway = Giveaway.with_defaults(kind: params[:kind], created_by: current_user)
      @giveaway.closes_at = 7.days.from_now.change(hour: 20) if @giveaway.raffle?
    end

    def edit; end

    def create
      kind = params.require(:giveaway)[:kind]
      return respond_invalid(["Choose a pool or a raffle."], new_admin_giveaway_path) unless kind.in?(Giveaway::KINDS)

      @giveaway = Giveaway.with_defaults(kind: kind, created_by: current_user)
      @giveaway.assign_attributes(giveaway_params(kind))
      errors = kind == "raffle" ? create_raffle : save_errors
      return respond_invalid(errors, new_admin_giveaway_path(kind: kind)) if errors.any?

      Giveaways::FetchItemMetadataWorker.queue_for(@giveaway)
      next_step = @giveaway.items.exists? ? "Check it and publish." : "Now add the prizes, then publish."
      respond_saved(admin_giveaway_path(@giveaway), "Draft saved. #{next_step}")
    end

    def update
      @giveaway.assign_attributes(giveaway_params(@giveaway.kind))
      errors = save_errors
      return respond_invalid(errors, edit_admin_giveaway_path(@giveaway)) if errors.any?

      changed = changed_names(@giveaway)
      log("giveaway_settings_changed", changed: changed) if changed.any?
      respond_saved(admin_giveaway_path(@giveaway), "Saved.")
    end

    def destroy
      Giveaway.transaction do
        Giveaways.lock_users(current_user)
        @giveaway.lock!
        log("giveaway_deleted")
        @giveaway.destroy!
      end
      redirect_to admin_giveaways_path, flash: { success: "“#{@giveaway.title}” is deleted." }
    end

    def publish
      if @giveaway.publish
        log("giveaway_published")
        redirect_to admin_giveaway_path(@giveaway), flash: { success: "Published." }
      else
        redirect_to admin_giveaway_path(@giveaway),
                    flash: { danger: "Not published yet: #{@giveaway.errors.full_messages.to_sentence}." }
      end
    end

    def cancel
      error = Giveaways::Cancel.call(giveaway: @giveaway, actor: current_user)
      respond_result(error, admin_giveaway_path(@giveaway), "Cancelled. Members can no longer take part.")
    end

    private

    def set_giveaway
      @giveaway = policy_scope(Giveaway).find(params[:id])
    end

    def giveaway_params(kind)
      allowed = COMMON_ATTRIBUTES
      allowed += POOL_ATTRIBUTES + [{ tiers: Giveaways::Tiers::FIELDS }] if kind == "pool"
      params.require(:giveaway).permit(*allowed)
    end

    def save_errors
      @giveaway.save ? [] : @giveaway.errors.full_messages
    end

    # The parameter with the keys is named secret_* so that logs filter it.
    def create_raffle
      prize = params.fetch(:raffle, {}).permit(:prize, :secret_lines, :copies)
      Giveaways::RaffleCreator.call(giveaway: @giveaway, prize: prize[:prize], keys: prize[:secret_lines],
                                    copies: prize[:copies], actor: current_user)
    end
  end
end
