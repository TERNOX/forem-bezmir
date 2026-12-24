module Giveaways
  module Awards
    # Takes a prize back from a member. The member may then take another one.
    class Revoke
      # @param to_stock [Boolean] may somebody else get this key or copy?
      # @param known_handed_over [Boolean] did the person see on the page that the
      #   winner has the gift, or may know the key?
      # @param refund [Boolean] give the credits back that the prize cost?
      # @param reason [String, nil] shown to the member on "My games" and in the notification
      # @return [String, nil] why it was not done
      def self.call(award:, actor:, to_stock:, known_handed_over:, refund: true, reason: nil)
        taken_back = nil
        error = Giveaways.exclusively(award.giveaway, award.user, actor) do |giveaway|
          current = giveaway.awards.lock.find(award.id)
          if current.revoked?
            next "It was already taken back#{" by #{Log.label(current.revoked_by)}" if current.revoked_by}."
          end

          # Seen, emailed or sent since the page was opened.
          if to_stock && current.handed_over? && !known_handed_over
            next "Nothing was changed: the winner has got the prize since you opened this page. " \
                 "Reload the page and choose again."
          end

          current.take_back!(reason: reason.to_s.strip.first(GiveawayAward::REVOKE_REASON_LENGTH).presence,
                             actor: actor, to_stock: to_stock)
          Log.call("award_revoked", giveaway: giveaway, user: current.user, actor: actor, award: current,
                                    item: current.item, reason: current.revoke_reason,
                                    prize: to_stock ? "can be given again" : "put aside",
                                    credits: ("kept" if current.paid_credits.positive? && !refund))
          Credits.refund([current], actor: actor) if refund
          taken_back = current
          nil
        end
        Notifications::GiveawayAwardWorker.queue(taken_back, "revoked") if taken_back
        error
      end
    end
  end
end
