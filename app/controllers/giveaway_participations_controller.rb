# Fork-only: what the signed-in member can do in a giveaway, as JSON. Every answer
# is the member's current state (Giveaways::MemberState); a refusal adds "error".
class GiveawayParticipationsController < ApplicationController
  include GiveawayRequests

  POOL_ACTIONS = %i[offer reroll claim].freeze
  RAFFLE_ACTIONS = %i[enter leave].freeze
  MEMBER_ACTIONS = (POOL_ACTIONS + RAFFLE_ACTIONS).freeze
  STATUSES = { sign_in: :unauthorized, not_eligible: :forbidden, sold_out: :conflict,
               on_hold: :conflict, price_changed: :conflict }.freeze

  before_action :set_giveaway
  limit_requests to: 30, only: MEMBER_ACTIONS
  before_action :require_member, only: MEMBER_ACTIONS
  before_action -> { not_found unless @giveaway.pool? }, only: POOL_ACTIONS
  before_action -> { not_found unless @giveaway.raffle? }, only: RAFFLE_ACTIONS
  # For Giveaways::Signals. The page asks for the state first, so the browser has its
  # number before the member does anything.
  before_action -> { Giveaways::Fingerprint.mark_device(request) if current_user }, only: :show
  before_action :record_sighting, only: MEMBER_ACTIONS

  # GET /giveaways/:slug/state
  def show
    render json: Giveaways::MemberState.call(@giveaway, current_user)
  end

  # POST /giveaways/:slug/offer
  def offer
    respond_with_result Giveaways::Pool::EnsureOffer.call(giveaway: @giveaway, user: current_user)
  end

  # POST /giveaways/:slug/reroll  { rerolls_used: <pool.rerollsUsed of the state on the screen> }
  def reroll
    respond_with_result Giveaways::Pool::Reroll.call(giveaway: @giveaway, user: current_user,
                                                     rerolls_used: integer_param(:rerolls_used))
  end

  # POST /giveaways/:slug/claim  { item_id: }
  # For credits: { item_id:, pay_with_credits: true, expected_cost: <pool.credit.cost of the state on the screen> }
  def claim
    respond_with_result Giveaways::Pool::Claim.call(
      giveaway: @giveaway, user: current_user, item_id: integer_param(:item_id), fingerprint: @fingerprint,
      pay: ActiveModel::Type::Boolean.new.cast(params[:pay_with_credits]) == true,
      expected_cost: integer_param(:expected_cost)
    )
  end

  # POST /giveaways/:slug/entry
  def enter
    respond_with_result Giveaways::Raffle::Enter.call(giveaway: @giveaway, user: current_user,
                                                      fingerprint: @fingerprint)
  end

  # DELETE /giveaways/:slug/entry
  def leave
    respond_with_result Giveaways::Raffle::Leave.call(giveaway: @giveaway, user: current_user)
  end

  private

  def set_giveaway
    @giveaway = Giveaway.find_by(slug: params[:slug].to_s.downcase)
    not_found unless @giveaway && Giveaways::Access.visible?(current_user, @giveaway)
  end

  def require_member
    respond_with_error(:sign_in) unless current_user
  end

  def record_sighting
    @fingerprint = Giveaways::Fingerprint.of(request)
    Giveaways::Sightings.record(current_user, @fingerprint)
  end

  def respond_with_result(result)
    # Another request or an admin may have changed them since this one started.
    @giveaway.reload
    current_user.reload
    return show unless result.error

    respond_with_error(result.error, reason: result.reason)
  end

  def respond_with_error(error, reason: nil)
    state = Giveaways::MemberState.call(@giveaway, current_user)
    render json: state.merge({ error: error, reason: reason }.compact),
           status: STATUSES.fetch(error, :unprocessable_entity)
  end

  def integer_param(name)
    Integer(params[name], exception: false)
  end
end
