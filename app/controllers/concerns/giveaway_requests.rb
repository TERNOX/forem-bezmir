# Fork-only: shared by the controllers of the member's side of giveaways. Their
# answers belong to one member, so nothing may keep them.
module GiveawayRequests
  extend ActiveSupport::Concern

  included do
    before_action :set_no_cache_header

    # /giveaways/mine.xml
    rescue_from(ActionController::UnknownFormat) { not_found }

    # A lock was not released in time, for example during a large key import.
    # Everything was undone, so the same request can simply be sent again.
    rescue_from ActiveRecord::QueryAborted, ActiveRecord::Deadlocked do
      response.headers["Retry-After"] = "2"
      render json: { error: "try_again" }, status: :service_unavailable
    end
  end

  class_methods do
    def limit_requests(to:, only:)
      rate_limit to: to, within: 1.minute, only: only,
                 by: -> { current_user&.id || ClientIp.bucket(ClientIp.call(request)) },
                 with: -> { render json: { error: "rate_limited" }, status: :too_many_requests }
    end
  end
end
