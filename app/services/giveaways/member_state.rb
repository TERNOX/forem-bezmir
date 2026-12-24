module Giveaways
  # What the giveaway page knows about its visitor, as JSON. Only reads. Holds
  # nothing about other members except the public winners of a raffle, and never a
  # key: an award says only that there is one. How many games are left is only in the
  # facts under the title, and there only if the giveaway shows it.
  class MemberState
    def self.call(...)
      new(...).call
    end

    # @param user [User, nil]
    def initialize(giveaway, user)
      @giveaway = giveaway
      @user = user
      @participation = giveaway.participations.find_by(user_id: user.id) if user
    end

    def call
      eligibility = Eligibility.call(giveaway, user, participation)
      stock = Stock.by_giveaway([giveaway.id])[giveaway.id]
      phase = giveaway.phase(in_stock: stock.available.positive?)
      {
        signedIn: user.present?,
        eligible: eligibility.eligible?,
        reason: eligibility.reason,
        reputation: user&.reputation_score,
        minReputation: giveaway.min_reputation,
        phase: phase,
        # The same as in the HTML of the page, which gets old while it is open.
        facts: ApplicationController.helpers.giveaway_facts(giveaway, phase: phase, stock: stock),
        pool: (pool if user && giveaway.pool?),
        raffle: (Raffle::State.call(giveaway, user, participation) if giveaway.raffle?),
        awards: user ? awards : []
      }
    end

    private

    attr_reader :giveaway, :user, :participation

    def pool
      own = participation || GiveawayParticipation.new(giveaway: giveaway, user: user)
      allowance = Pool::Allowance.new(giveaway, user, own)
      offer = Pool::Offer.new(giveaway, own, allowance)
      {
        started: own.offer_started?,
        offer: cards(offer),
        # Some card is gone, there is room for more or the time to choose has not started
        # yet: ask for the offer again, it is free.
        offerStale: own.offer_started? && !allowance.limit_reached? && offer.stale?,
        # Seconds left, never a time: the clocks of visitors are wrong. holdOver: the cards
        # are no longer kept for the member. busySeconds: when a game that others are
        # choosing from may become free.
        holdSeconds: offer.hold_seconds,
        holdOver: offer.hold_over?,
        busySeconds: (offer.busy_seconds if own.offer_started?),
        rerollsUsed: own.rerolls_used,
        rerollsLeft: allowance.rerolls_left,
        rerollsLeftToday: allowance.rerolls_left_today,
        rerollsAllowance: allowance.rerolls,
        noOtherGames: offer.others.empty?,
        # Free games only, see Pool::Allowance.
        awardsUsed: allowance.awards_used,
        awardsAllowed: allowance.awards,
        extraOpensAt: allowance.extra_opens_at&.iso8601,
        credit: (credit(allowance) if giveaway.sells_games?)
      }
    end

    # Extra games for credits: left is how many the member may still buy, whatever
    # their balance.
    def credit(allowance)
      { cost: giveaway.credit_award_cost, balance: Credits.balance(user), left: allowance.purchases_left }
    end

    # A prize deleted in the meantime has no card, see offerStale.
    def cards(offer)
      items = giveaway.items.includes(:game).where(id: offer.item_ids).index_by(&:id)
      offer.item_ids.filter_map { |id| items[id] }.map do |item|
        Cards.prize(item).merge(available: offer.candidates.include?(item.id))
      end
    end

    def awards
      giveaway.awards.current.where(user_id: user.id).includes(item: :game).order(:slot).map do |award|
        Cards.award(award)
      end
    end
  end
end
