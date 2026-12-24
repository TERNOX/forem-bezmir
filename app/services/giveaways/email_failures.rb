module Giveaways
  # Emails that can't be sent: the address doesn't exist, or the mail server is down.
  # TickWorker queues them again and again, but only for a day. The next job that fails
  # after that writes a line to the log (EmailGivesUp), and here is whether that line
  # still counts: until somebody asks to email again, or changes what was wrong.
  #
  # Always a last try before the line: an email that had to wait, for example because
  # giveaways were switched off, is not given up without one.
  module EmailFailures
    GIVE_UP_AFTER = 24.hours
    WINNER = "winner_email_failed".freeze
    GIFT = "fulfilment_request_failed".freeze
    REVIEW = "review_request_failed".freeze
    SUMMARY = "raffle_summary_failed".freeze
    # What makes an older failure a thing of the past: there is something new to email about.
    WINNER_NEWS = %w[winner_email_requested winner_email_sent gift_sent award_approved].freeze

    module_function

    # @param awards [Array<GiveawayAward>]
    # @return [Set<Integer>] ids of the ones whose winner could not be emailed
    def to_winners(awards)
      GiveawayEvent.where(giveaway_award_id: awards.map(&:id), action: [WINNER, *WINNER_NEWS]).order(:id)
        .pluck(:giveaway_award_id, :action).to_h.select { |_, action| action == WINNER }.keys.to_set
    end

    # When the tries for an email to a winner began.
    def winner_since(award)
      asked = GiveawayEvent.where(giveaway_award_id: award.id, action: "winner_email_requested").maximum(:created_at)
      [award.created_at, award.reviewed_at, award.delivered_at, asked].compact.max
    end

    # Emails to whoever runs the giveaway start anew once its settings are saved: the
    # address may be right now.
    #
    # @param awards [Array<GiveawayAward>] gifts nobody was asked to send yet
    # @return [Set<Integer>] ids of the ones nobody could be asked about
    def about_gifts(awards)
      failed = last_failures(GIFT, :giveaway_award_id, awards)
      awards.select { |award| failed[award.id]&.>=(gift_since(award)) }.to_set(&:id)
    end

    # The note of the winner changes the award.
    def gift_since(award)
      [award.updated_at, award.giveaway.updated_at].max
    end

    # @return [Set<Integer>] ids of giveaways nobody could be told about the held prizes of
    def about_reviews(giveaways)
      failed = last_failures(REVIEW, :giveaway_id, giveaways)
      return Set.new if failed.empty?

      newest = GiveawayAward.awaiting_review_notice.where(giveaway_id: failed.keys).group(:giveaway_id)
        .maximum(:created_at)
      giveaways.select { |one| failed[one.id]&.>=([one.updated_at, newest[one.id]].compact.max) }.to_set(&:id)
    end

    # @return [Set<Integer>] ids of raffles nobody could be told the end of
    def about_raffles(giveaways)
      failed = last_failures(SUMMARY, :giveaway_id, giveaways)
      giveaways.select { |one| failed[one.id]&.>=(one.updated_at) }.to_set(&:id)
    end

    # Is there anything whoever runs this giveaway could not be emailed about?
    def to_organizer?(giveaway)
      about_reviews([giveaway]).any? || about_raffles([giveaway]).any? ||
        about_gifts(giveaway.awards.awaiting_notice.includes(:giveaway).to_a).any?
    end

    def last_failures(action, column, records)
      GiveawayEvent.where(action: action).where(column => records.map(&:id)).group(column).maximum(:created_at)
    end
  end
end
