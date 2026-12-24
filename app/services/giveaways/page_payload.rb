module Giveaways
  # What the giveaway page's Preact app needs and what is the same for every
  # visitor, so the page itself holds nothing about them. Everything about the
  # member comes from MemberState.
  class PagePayload
    include Rails.application.routes.url_helpers

    PREVIEW_CARDS = Pool::Offer::SIZE

    def self.call(...)
      new(...).call
    end

    # @param locale [String, nil] from the address of the page: the answers of the server
    #   have texts too, and they must be in the same language
    def initialize(giveaway, locale: nil)
      @giveaway = giveaway
      @locale = locale
    end

    def call
      {
        giveaway: giveaway_json,
        # What a reputation gives, for "from 100 you get ...".
        tiers: Tiers.steps(giveaway),
        preview: preview_cards,
        myGamesUrl: my_giveaway_awards_path,
        badgesUrl: badges_path,
        creditsUrl: credits_path,
        keyInEmail: ::Settings::Giveaways.key_in_email && ForemInstance.smtp_enabled?,
        locale: I18n.locale,
        strings: I18n.t("views.giveaways.app")
      }
    end

    private

    attr_reader :giveaway, :locale

    def giveaway_json
      {
        slug: giveaway.slug,
        kind: giveaway.kind,
        url: giveaway_path(giveaway.slug, locale: locale),
        opensAt: giveaway.opens_at&.iso8601,
        closesAt: giveaway.closes_at&.iso8601,
        accountCutoffAt: giveaway.account_cutoff_at&.iso8601,
        rerollsDaily: giveaway.reroll_reset == "daily",
        holdMinutes: giveaway.offer_hold_minutes
      }
    end

    # Members can't see the page yet. Its managers see a few cards as an example:
    # they are not an offer, and the server refuses to give anything (Eligibility).
    def preview_cards
      return if Access.public?(giveaway)
      # The prizes of a raffle are on the page anyway.
      return [] if giveaway.raffle?

      giveaway.items.active.includes(:game).first(PREVIEW_CARDS).map { |item| Cards.prize(item) }
    end
  end
end
