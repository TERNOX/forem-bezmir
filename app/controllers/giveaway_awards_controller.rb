# Fork-only: "My games", the prizes a member got in giveaways, and the only
# place on the site where a member sees a key or what came with a gift (#reveal).
class GiveawayAwardsController < ApplicationController
  include GiveawayRequests

  before_action -> { not_found unless Settings::Giveaways.enabled || Giveaways::Access.creator?(current_user) }
  limit_requests to: 20, only: %i[reveal update]
  before_action :set_award, only: %i[reveal update]

  # GET /giveaways/mine: the page is the same for everybody and loads its data as JSON.
  def index
    respond_to do |format|
      format.html
      format.json { render json: { signedIn: current_user.present?, awards: awards_json } }
    end
  end

  # POST /giveaways/awards/:id/reveal
  def reveal
    result = Giveaways::RevealAward.call(@award, current_user)
    return render json: { error: result.error }, status: :unprocessable_entity if result.error

    render json: { code: result.code, activateUrl: result.activation_url }
  end

  # PATCH /giveaways/awards/:id  { winner_note: }
  # What the member wants to tell about a prize that is not sent yet.
  def update
    note = params[:winner_note].to_s.strip.first(GiveawayAward::WINNER_NOTE_LENGTH)
    saved = @award.with_lock do
      @award.pending? && @award.user_id == current_user.id && save_note(note.presence)
    end
    return render json: { error: "not_ready" }, status: :unprocessable_entity unless saved

    render json: Giveaways::Cards.award(@award)
  end

  private

  def set_award
    return render json: { error: "sign_in" }, status: :unauthorized unless current_user

    @award = GiveawayAward.find_by!(id: params[:id], user_id: current_user.id)
  end

  def save_note(note)
    @award.winner_note = note
    # Somebody may be about to send the gift by the old note: tell them again
    # (Giveaways::TickWorker, a little later, so that corrections make one email).
    if @award.winner_note_changed? && @award.notices_count < GiveawayAward::MAX_NOTICES
      @award.fulfilment_notified_at = nil
    end
    @award.save!
  end

  def awards_json
    return [] unless current_user

    awards = GiveawayAward.where(user_id: current_user.id).includes(:giveaway, item: :game)
      .order(created_at: :desc, id: :desc).to_a
    returned = Giveaways::Credits.returned_ids(awards)
    awards.map do |award|
      card = Giveaways::Cards.award(award, credits_returned: returned.include?(award.id))
      card.merge(takenAt: award.created_at.iso8601, giveawayTitle: award.giveaway.title,
                 giveawayUrl: (giveaway_path(award.giveaway.slug) if award.giveaway.page?))
    end
  end
end
