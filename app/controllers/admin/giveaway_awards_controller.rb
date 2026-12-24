module Admin
  # Fork-only: who got what, and gifts that somebody has to send by hand. Admins see
  # every giveaway, other creators their own ones. The email address and the note of
  # a member are only on the page of a gift sent by hand (#show).
  class GiveawayAwardsController < Admin::GiveawaysBaseController
    PER_PAGE = 50

    before_action :set_award, only: %i[show mark_sent revoke resend reveal approve reject]

    def index
      @giveaways = policy_scope(Giveaway).order(created_at: :desc)
      @giveaway = @giveaways.find(params[:giveaway_id]) if params[:giveaway_id].present?
      awards = filtered
      @counts = awards.group(:status).count
      @state = params[:state].presence_in(GiveawayAward::STATUSES)
      awards = awards.where(status: @state) if @state
      # Gifts to send and prizes to check: who has been waiting longest comes first.
      direction = @state.in?(%w[pending held]) ? :asc : :desc
      @awards = awards.includes(:giveaway, :user, :fulfilled_by, :revoked_by, item: :game)
        .order(created_at: direction, id: direction)
      respond_to do |format|
        format.html do
          @awards = @awards.page(params[:page]).per(PER_PAGE)
          @credits_returned = Giveaways::Credits.returned_ids(@awards)
          @not_emailed = Giveaways::EmailFailures.to_winners(@awards)
        end
        format.csv { send_awards }
      end
    end

    def show
      @events = @giveaway.events.where(giveaway_award_id: @award.id).order(created_at: :desc, id: :desc).limit(50)
      @blocked = @giveaway.participations.where.not(blocked_at: nil).exists?(user_id: @award.user_id) if @award.user_id
      @review = Giveaways::DuplicateReview.new(@award)
      @credits_returned = Giveaways::Credits.returned_ids([@award])
      @not_emailed = !@award.revoked? && Giveaways::EmailFailures.to_winners([@award]).any?
    end

    # Gives an unused prize to a member by hand.
    def create
      set_giveaway
      award, error = Giveaways::Awards::Grant.call(giveaway: @giveaway, actor: current_user,
                                                   username: params[:username], item_id: params[:item_id])
      return respond_invalid([error], admin_giveaway_path(@giveaway)) if error

      respond_saved(admin_giveaway_award_path(award), "Given to #{award.recipient_label}. #{email_notice(award)}")
    end

    # The text may be a code, so its parameter is named secret_* and logs filter it.
    def mark_sent
      error = Giveaways::Awards::MarkSent.call(award: @award, actor: current_user, text: params[:secret_message],
                                               note_version: params[:note_version])
      respond_result(error, admin_giveaway_award_path(@award), "Marked as sent. #{email_notice(@award)}")
    end

    def revoke
      unless params[:prize].in?(%w[return void])
        return respond_invalid(["Choose what happens to the prize."], admin_giveaway_award_path(@award))
      end

      error = Giveaways::Awards::Revoke.call(
        award: @award, actor: current_user, reason: params[:reason], to_stock: params[:prize] == "return",
        known_handed_over: params[:handed_over] == "1", refund: params[:refund] != "0"
      )
      respond_result(error, admin_giveaway_award_path(@award),
                     "Taken back from #{@award.recipient_label}.#{refund_notice}")
    end

    # A held prize: the member is not somebody's second account.
    def approve
      error = Giveaways::Awards::Approve.call(award: @award, actor: current_user)
      respond_result(error, admin_giveaway_award_path(@award),
                     "Approved. #{@award.recipient_label} gets the prize. #{email_notice(@award)}")
    end

    # It is: the prize goes back and the member is out of this giveaway, or of all of them.
    def reject
      ban = params[:ban] == "1"
      authorize(Giveaway, :administer?) if ban
      error = Giveaways::Awards::Reject.call(award: @award, actor: current_user, reason: params[:reason], ban: ban)
      respond_result(error, admin_giveaway_award_path(@award),
                     "Rejected. The prize is unused again, and #{@award.recipient_label} can't take part " \
                     "in #{ban ? 'any giveaway' : 'this giveaway'} any more.#{refund_notice}")
    end

    def resend
      problem = email_problem(@award.user)
      problem ||= "There is no email about this prize now." unless @award.pending? || @award.delivered?
      if problem.nil?
        Giveaways::DeliverAwardWorker.queue_again(@award)
        log("winner_email_requested", user: @award.user, award: @award, item: @award.item)
      end
      respond_result(problem, admin_giveaway_award_path(@award), "The email is on its way to the winner.")
    end

    # What was written to the winner about a gift. Keys: GiveawayUnitsController#reveal.
    def reveal
      text = @award.admin_message
      return render json: { errors: ["Nothing was written."] }, status: :unprocessable_entity unless text

      log("gift_text_seen_by_admin", user: @award.user, award: @award, item: @award.item)
      render json: { code: text }
    rescue Giveaways::Cipher::UnreadableError
      render json: { errors: [Admin::GiveawayUnitsController::UNREADABLE] }, status: :unprocessable_entity
    end

    private

    def set_award
      @award = visible_awards.find(params[:id])
      @giveaway = @award.giveaway
    end

    def visible_awards
      GiveawayAward.where(giveaway_id: policy_scope(Giveaway).select(:id))
    end

    def filtered
      awards = between_dates(visible_awards)
      awards = awards.where(giveaway_id: @giveaway.id) if @giveaway
      awards = awards.marked if params[:marked]
      return awards if params[:q].blank?

      # The label is the name at the time of the win.
      words = "%#{GiveawayAward.sanitize_sql_like(params[:q].strip.delete_prefix('@'))}%"
      columns = %w[giveaway_awards.recipient_label users.username giveaway_items.title]
      awards.left_joins(:user).joins(:item)
        .where(columns.map { |column| "#{column} ILIKE :words" }.join(" OR "), words: words)
    end

    # What has really happened: the account may have lost its credits since.
    def refund_notice
      return if Giveaways::Credits.returned_ids([@award.reload]).empty?

      " They got #{helpers.pluralize(@award.paid_credits, 'credit')} back."
    end

    def email_notice(award)
      "They get a notification on the site. #{email_problem(award.user) || 'An email is on its way too.'}"
    end

    def send_awards
      header = ["Member", "Prize", "Giveaway", "When", "How", "State", "Emailed", "Seen by the member", "Sent by",
                "Taken back because", "Marks", "Checked by", "Paid, credits", "Credits given back"]
      awards = @awards.includes(:reviewed_by).limit(CSV_LIMIT).to_a
      returned = Giveaways::Credits.returned_ids(awards)
      not_emailed = Giveaways::EmailFailures.to_winners(awards)
      rows = awards.map do |award|
        [award.recipient_label.to_s.delete_prefix("@"), award.item.title, award.giveaway.title,
         csv_time(award.created_at), Admin::GiveawaysHelper::AWARD_SOURCES[award.source],
         helpers.giveaway_award_state(award),
         csv_time(award.delivery_emailed_at) || ("could not be sent" if not_emailed.include?(award.id)),
         csv_time(award.revealed_at),
         award.fulfilled_by&.username, helpers.giveaway_revoke_reason(award),
         helpers.giveaway_marks(award).join(", "), award.reviewed_by&.username,
         (award.paid_credits if award.paid_credits.positive?), ("yes" if returned.include?(award.id))]
      end
      send_csv("#{@giveaway&.slug || 'giveaways'}-who-got-what", header, rows)
    end
  end
end
