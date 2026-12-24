module Giveaways
  # Looks for the title and the picture of one prize. Steam being unavailable is
  # retried for a few minutes; after that the prize is marked "failed" and only a
  # person starts the search again.
  class FetchItemMetadataWorker
    include Sidekiq::Job

    # until_executing: a change made while the job runs can queue the next one.
    sidekiq_options queue: :low_priority, retry: 5, lock: :until_executing

    # A prize changed after this job was queued has a newer job of its own.
    sidekiq_retries_exhausted do |job, _error|
      GiveawayItem.looking_for_metadata.where(id: job["args"].first, updated_at: ..Time.zone.at(job["created_at"]))
        .update_all(metadata_status: "failed", updated_at: Time.current)
    end

    # Steam allows about 200 requests in 5 minutes.
    INTERVAL = 2.seconds

    # Call it after the transaction that saved the prizes. Prizes that are
    # already waiting in the queue are not added twice.
    def self.queue_for(giveaway)
      giveaway.items.looking_for_metadata.order(:position, :id).ids.each_with_index do |id, index|
        perform_in(index * INTERVAL, id)
      end
    end

    def perform(item_id)
      item = GiveawayItem.find_by(id: item_id)
      FetchItemMetadata.call(item) if item
    rescue ActiveRecord::RecordNotFound
      nil # deleted during the search
    end
  end
end
