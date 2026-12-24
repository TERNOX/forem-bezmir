module Giveaways
  module Awards
    # Gives a prize to a member who took it (Pool::Claim) or won it (Raffle::Draw),
    # by the verdict of Signals, and writes the log. Call it under the locks described
    # in Giveaways.
    module Give
      module_function

      # A held prize is the member's like any other: it takes a slot and nobody else
      # can get the key. Only the key itself has to wait for a moderator.
      #
      # @param actor [User, nil] nil: the site itself
      # @return [GiveawayAward]
      def call(unit:, user:, source:, signals:, actor:)
        held = signals.verdict == :hold
        details = held ? { status: "held", hold_reason: signals.grounds.join(", ") } : {}
        award = unit.give_to!(user, source: source, **signals.evidence, **details)
        about = { giveaway: award.giveaway, user: user, actor: actor, award: award, item: award.item }
        Log.call("award_created", **about, status: award.status, slot: award.slot)
        Log.call("award_held", **about, same: award.hold_reason) if held
        award
      end

      # The verdict was :refuse. Logged once, however often it happens.
      def refuse(giveaway:, user:, signals:, actor:, item: nil)
        return if giveaway.events.exists?(action: "claim_blocked", user_id: user.id)

        Log.call("claim_blocked", giveaway: giveaway, user: user, actor: actor, item: item,
                                  same: signals.grounds.join(", "), as: signals.accused_names)
      end
    end
  end
end
