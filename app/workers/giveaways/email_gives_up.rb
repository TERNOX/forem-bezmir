module Giveaways
  # For workers that TickWorker queues again when their email could not be sent: after a
  # day of that the last failed job says so in the log, once, and the tick stops
  # (EmailFailures). Until then the end of the tries of one job means nothing.
  module EmailGivesUp
    extend ActiveSupport::Concern

    included do
      sidekiq_retries_exhausted { |job, _error| new.give_up(*job["args"]) }
    end

    private

    # @param since [Time] when the tries began
    def too_long?(since)
      since <= EmailFailures::GIVE_UP_AFTER.ago
    end
  end
end
