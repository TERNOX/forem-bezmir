module Giveaways
  module Awards
    # A gift sent by hand is on its way: either somebody has already sent it from
    # their mailbox, or the text (a code, a link) goes to the winner through the site.
    class MarkSent
      # @param text [String, nil] what the winner gets by email and on "My games"
      # @param note_version [String] of the winner's note the person has read
      # @return [String, nil] why it was not done
      def self.call(award:, actor:, text:, note_version:)
        text = text.to_s.gsub("\r\n", "\n").strip.presence
        if text && text.length > GiveawayAward::ADMIN_MESSAGE_LENGTH
          return "The text is too long: at most #{GiveawayAward::ADMIN_MESSAGE_LENGTH} characters."
        end

        sent = nil
        error = Giveaways.exclusively(award.giveaway, award.user, actor) do |giveaway|
          current = giveaway.awards.lock.find(award.id)
          problem = problem_with(current, note_version)
          next problem if problem

          # The next email is about the new status, whatever happened to the first one.
          current.update!(status: "delivered", delivered_at: Time.current, fulfilled_by: actor, admin_message: text,
                          delivery_emailed_at: nil)
          Log.call("gift_sent", giveaway: giveaway, user: current.user, actor: actor, award: current,
                                item: current.item, how: text ? "through the site" : "by the sender")
          sent = current
          nil
        end
        if sent
          DeliverAwardWorker.queue(sent)
          Notifications::GiveawayAwardWorker.queue(sent, "sent")
        end
        error
      end

      def self.problem_with(award, note_version)
        if award.delivered?
          "It was already marked as sent#{" by #{Log.label(award.fulfilled_by)}" if award.fulfilled_by}. " \
            "Nothing was sent now."
        elsif award.revoked?
          "This prize was taken back, so there is nothing to send."
        elsif award.held?
          "This member is still being checked."
        elsif award.user.nil?
          "The winner's account is deleted. The prize returns to the unused ones by itself in a few minutes."
        elsif award.note_version != note_version
          "The winner has just changed the note. Keep a copy of your text, reload the page and read the new note."
        end
      end
      private_class_method :problem_with
    end
  end
end
