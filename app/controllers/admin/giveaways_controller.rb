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
      offer_hold_minutes credit_award_cost credit_awards_max pool_visibility
    ].freeze

    before_action :set_giveaway, only: %i[show edit update destroy publish cancel draw]

    def index
      @giveaways = policy_scope(Giveaway).includes(:created_by).order(created_at: :desc)
        .page(params[:page]).per(PER_PAGE)
      @stock = Giveaways::Stock.by_giveaway(@giveaways.map(&:id))
      waiting = GiveawayAward.undelivered.where(giveaway_id: policy_scope(Giveaway).select(:id))
      @to_send = waiting.pending.group(:giveaway_id).count
      @to_check = waiting.held.group(:giveaway_id).count
      raffle_ids = @giveaways.filter_map { |giveaway| giveaway.id if giveaway.raffle? }
      @entrants = GiveawayParticipation.entrants.where(giveaway_id: raffle_ids).group(:giveaway_id).count
    end

    def show
      @items = @giveaway.items.includes(:game).to_a
      @stock = Giveaways::Stock.by_item(@giveaway)
      # In a raffle nobody wins twice, so there two prizes of one game do no harm.
      @same_games = @giveaway.pool? ? Giveaways::SameGames.pairs(@items) : []
      @events = @giveaway.events.order(created_at: :desc, id: :desc).limit(5)
      @awards_count = @giveaway.awards.group(:status).count
      @organizer_not_emailed = Giveaways::EmailFailures.to_organizer?(@giveaway)
      return unless @giveaway.raffle?

      @entrants_count = @giveaway.participations.entrants.count
      @can_win_count = @giveaway.entrants_without_prize.count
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
      return respond_invalid(errors, new_admin_giveaway_path(kind: kind), doubtful: @doubtful) if errors.any?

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
      error = Giveaways::Publish.call(giveaway: @giveaway, actor: current_user)
      flash = error ? { danger: "Not published yet: #{error}." } : { success: "Published." }
      redirect_to admin_giveaway_path(@giveaway), flash: flash
    end

    def cancel
      error = Giveaways::Cancel.call(giveaway: @giveaway, actor: current_user)
      respond_result(error, admin_giveaway_path(@giveaway), "Cancelled. Members can no longer take part.")
    end

    # Prizes that are left after the draw, or the draw itself when the site is late.
    def draw
      result = Giveaways::Raffle::Draw.call(giveaway: @giveaway, actor: current_user,
                                            expected_prizes: Integer(params[:prizes], exception: false))
      respond_result(result.error, admin_giveaway_path(@giveaway), draw_notice(result))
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

    def draw_notice(result)
      winners = result.awards
      if winners.empty?
        return "Nobody won: there was no prize to give." if result.left.zero?

        return "Nobody won: there is no entrant left who may take part."
      end

      held = winners.count(&:held?)
      left = result.left
      notice = "#{helpers.pluralize(winners.size, 'winner')}: #{winners.map(&:recipient_label).first(10).join(', ')}"
      notice += " and #{winners.size - 10} more" if winners.size > 10
      notice += ". #{helpers.pluralize(held, 'prize')} to check first" if held.positive?
      notice += ". #{helpers.pluralize(left, 'prize')} left, because nobody else can win" if left.positive?
      "#{notice}."
    end

    def save_errors
      @giveaway.save ? [] : @giveaway.errors.full_messages
    end

    # The parameter with the keys is named secret_* so that logs filter it.
    def create_raffle
      prize = params.fetch(:raffle, {}).permit(:prize, :secret_lines, :copies, :doubtful)
      creator = Giveaways::RaffleCreator.new(giveaway: @giveaway, prize: prize[:prize], keys: prize[:secret_lines],
                                             copies: prize[:copies], doubtful: prize[:doubtful].presence,
                                             actor: current_user)
      creator.call.tap { @doubtful = creator.doubtful_token }
    end
  end
end
