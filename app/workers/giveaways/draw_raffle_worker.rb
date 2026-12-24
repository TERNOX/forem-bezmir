module Giveaways
  # Draws one raffle that is closed. Queued by TickWorker again and again until it is
  # done, so it neither retries nor holds a lock in Redis that could get stuck. Every
  # raffle has a job of its own: one that keeps failing doesn't stop the others.
  class DrawRaffleWorker
    include Sidekiq::Job

    sidekiq_options queue: :medium_priority, retry: false

    def perform(giveaway_id)
      giveaway = Giveaway.awaiting_draw.find_by(id: giveaway_id)
      Raffle::Draw.call(giveaway: giveaway) if giveaway && Settings::Giveaways.enabled
    end
  end
end
