module Giveaways
  # What the giveaway page knows about its visitor, as JSON. Only reads. Holds
  # nothing about other members and no number of keys left, and never a key: an
  # award says only that there is one.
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
      {
        signedIn: user.present?,
        eligible: eligibility.eligible?,
        reason: eligibility.reason,
        reputation: user&.reputation_score,
        minReputation: giveaway.min_reputation,
        phase: giveaway.phase,
        pool: (pool if user && giveaway.pool?),
        awards: user ? awards : []
      }
    end

    private

    attr_reader :giveaway, :user, :participation

    def pool
      own = participation || GiveawayParticipation.new(giveaway: giveaway, user: user)
      offer = Pool::Offer.new(giveaway, own)
      allowance = Pool::Allowance.new(giveaway, user, own)
      {
        started: own.offer_started?,
        offer: cards(offer),
        # Some card is gone or there is room for more: ask for the offer again, it is free.
        offerStale: own.offer_started? && !allowance.limit_reached? && offer.stale?,
        rerollsUsed: own.rerolls_used,
        rerollsLeft: allowance.rerolls_left,
        rerollsLeftToday: allowance.rerolls_left_today,
        rerollsAllowance: allowance.rerolls,
        noOtherGames: offer.others.empty?,
        awardsUsed: allowance.awards_used,
        awardsAllowed: allowance.awards,
        extraOpensAt: allowance.extra_opens_at&.iso8601,
        # Price, balance and how many are left, once games can be bought for credits.
        credit: nil
      }
    end

    # A prize deleted in the meantime has no card, see offerStale.
    def cards(offer)
      items = giveaway.items.includes(:game).where(id: offer.item_ids).index_by(&:id)
      offer.item_ids.filter_map { |id| items[id] }.map do |item|
        picture(item).merge(platform: item.platform, note: item.note, delivery: item.delivery,
                            storeUrl: item.store_link, available: offer.candidates.include?(item.id))
      end
    end

    def awards
      giveaway.awards.current.where(user_id: user.id).includes(item: :game).order(:slot).map do |award|
        picture(award.item).merge(id: award.id, status: award.status, delivery: award.item.delivery)
      end
    end

    def picture(item)
      { itemId: item.id, title: item.title, imageUrl: item.image_url, placeholderTone: item.placeholder_tone }
    end
  end
end
