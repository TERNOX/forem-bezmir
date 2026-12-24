module Admin
  # Fork-only: members who can't take part in any giveaway. Only for people with full
  # access; one giveaway only: GiveawayParticipationsController#block.
  class GiveawayBansController < Admin::GiveawaysBaseController
    PER_PAGE = 100

    before_action { authorize(Giveaway, :administer?) }

    def index
      @bans = GiveawayBan.includes(:user, :created_by).order(created_at: :desc, id: :desc)
        .page(params[:page]).per(PER_PAGE)
      # Prizes a ban doesn't take away, see the text on the page.
      @waiting = GiveawayAward.undelivered.where(user_id: @bans.map(&:user_id)).group(:user_id).count
    end

    def create
      username = params[:username].to_s.strip.delete_prefix("@").downcase
      member = User.find_by(username: username)
      error = "There is no member “#{username}”." unless member
      error ||= Giveaways::Ban.add(user: member, actor: current_user, reason: params[:reason])
      respond_result(error, admin_giveaway_bans_path, "@#{username} can't take part in giveaways any more.")
    end

    def destroy
      # Somebody else may have lifted it a moment ago.
      ban = GiveawayBan.find_by(id: params[:id])
      return respond_saved(admin_giveaway_bans_path, "This ban is already lifted.") unless ban

      Giveaways::Ban.lift(ban: ban, actor: current_user)
      respond_saved(admin_giveaway_bans_path, "@#{ban.user.username} can take part in giveaways again.")
    end
  end
end
