module Admin
  # Fork-only: members of one giveaway, and keeping somebody out of it.
  class GiveawayParticipationsController < Admin::GiveawaysBaseController
    PER_PAGE = 100

    before_action :set_giveaway
    before_action :set_member, only: %i[block unblock]

    def index
      participations = @giveaway.participations.joins(:user).includes(:user, :blocked_by)
      @blocked_count = participations.where.not(blocked_at: nil).count
      participations = participations.where.not(blocked_at: nil) if params[:blocked]
      participations = raffle_entries(participations) if @giveaway.raffle?
      if params[:q].present?
        name = "%#{User.sanitize_sql_like(params[:q].strip.delete_prefix('@'))}%"
        participations = participations.where("users.username ILIKE ?", name)
      end
      @participations = participations.order(created_at: :desc, id: :desc).page(params[:page]).per(PER_PAGE)
      load_accounts
      prizes = @giveaway.awards.current.where(user_id: @participations.map(&:user_id)).group(:user_id)
      @prizes = prizes.count
      @paid = prizes.sum(:paid_credits)
    end

    def block
      Giveaways::Block.add(giveaway: @giveaway, user: @member, actor: current_user, reason: params[:reason])
      respond_saved(back_path, "@#{@member.username} can't take part in this giveaway any more.")
    end

    def unblock
      Giveaways::Block.remove(giveaway: @giveaway, user: @member, actor: current_user)
      respond_saved(back_path, "@#{@member.username} can take part again.")
    end

    private

    # In a raffle: who takes part, and who looks like whose second account.
    def raffle_entries(participations)
      @pairs = Giveaways::Raffle::Marks.pairs(@giveaway)
      @entrants_count = @giveaway.participations.entrants.count
      return participations.where(user_id: @pairs.keys) if params[:marked]

      participations
    end

    # The names behind the marks of the members on this page.
    def load_accounts
      return unless @pairs

      shown = @pairs.values_at(*@participations.map(&:user_id)).compact
      @accounts = User.where(id: shown.flat_map(&:keys)).index_by(&:id)
    end

    def set_member
      username = params[:username].to_s.strip.delete_prefix("@").downcase
      @member = User.find_by(username: username)
      respond_invalid(["There is no member “#{username}”."], back_path) unless @member
    end

    # Back to the award the button was on, or to the list.
    def back_path
      award = @giveaway.awards.find_by(id: params[:award_id]) if params[:award_id].present?
      award ? admin_giveaway_award_path(award) : admin_giveaway_giveaway_participations_path(@giveaway)
    end
  end
end
