# Fork-only: what the signed-in member can do in a giveaway, as JSON. Every answer
# is the member's current state (Giveaways::MemberState); a refusal adds "error".
class GiveawayParticipationsController < ApplicationController
  POOL_ACTIONS = %i[offer reroll claim].freeze
  STATUSES = { sign_in: :unauthorized, not_eligible: :forbidden, sold_out: :conflict }.freeze

  before_action :set_no_cache_header
  before_action :set_giveaway
  rate_limit to: 30, within: 1.minute, only: POOL_ACTIONS,
             by: -> { current_user&.id || ClientIp.bucket(ClientIp.call(request)) },
             with: -> { render json: { error: "rate_limited" }, status: :too_many_requests }
  before_action :require_member, only: POOL_ACTIONS
  before_action -> { not_found unless @giveaway.pool? }, only: POOL_ACTIONS

  # A lock was not released in time, for example during a large key import.
  # Everything was undone, so the same request can simply be sent again.
  rescue_from ActiveRecord::QueryAborted, ActiveRecord::Deadlocked do
    response.headers["Retry-After"] = "2"
    render json: { error: "try_again" }, status: :service_unavailable
  end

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
  def claim
    respond_with_result Giveaways::Pool::Claim.call(giveaway: @giveaway, user: current_user,
                                                    item_id: integer_param(:item_id))
  end

  private

  def set_giveaway
    @giveaway = Giveaway.find_by(slug: params[:slug].to_s.downcase)
    not_found unless @giveaway && Giveaways::Access.visible?(current_user, @giveaway)
  end

  def require_member
    respond_with_error(:sign_in) unless current_user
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
