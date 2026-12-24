module Giveaways
  # Stops a giveaway. Prizes that were promised but not handed over go back to the
  # unused ones, and the credits paid for them to the members; the keys and gifts
  # members already have stay theirs.
  module Cancel
    module_function

    # @return [String, nil] why it was not done
    def call(giveaway:, actor:)
      winners = User.where(id: giveaway.awards.undelivered.select(:user_id))
      returned = []
      error = Giveaways.exclusively(giveaway, actor, *winners) do |current|
        next if current.cancelled?
        next current.errors.full_messages.to_sentence unless current.cancel

        returned = current.awards.undelivered.order(:id).lock.each { |award| take_back(award, current, actor) }
        Log.call("giveaway_cancelled", giveaway: current, actor: actor, taken_back: returned.size)
        Credits.refund(returned, actor: actor)
        nil
      end
      returned.each { |award| Notifications::GiveawayAwardWorker.queue(award, "revoked") }
      error
    end

    def take_back(award, giveaway, actor)
      award.take_back!(reason: GiveawayAward::CANCELLED, actor: actor)
      Log.call("award_revoked", giveaway: giveaway, user: award.user, actor: actor, award: award, item: award.item,
                                reason: award.revoke_reason, prize: "can be given again")
    end
  end
end
