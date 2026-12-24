module Giveaways
  # Prizes and awards as JSON for the member's pages. An award says only that
  # there is a key or a message, never what it is.
  module Cards
    module_function

    def prize(item)
      { itemId: item.id, title: item.title, imageUrl: item.image_url, placeholderTone: item.placeholder_tone,
        platform: item.platform, note: item.note, delivery: item.delivery, storeUrl: item.store_link }
    end

    # @param credits_returned [Boolean] see Credits.returned_ids
    def award(award, credits_returned: false)
      item = award.item
      prize(item).merge(id: award.id, status: award.status, winnerPrompt: item.winner_prompt,
                        paidCredits: award.paid_credits, creditsReturned: credits_returned,
                        winnerNote: award.winner_note, hasMessage: award.encrypted_admin_message.present?,
                        revokeReason: revoke_reason(award.revoke_reason))
    end

    # The site's own reasons are translated, the others are shown as somebody wrote them.
    def revoke_reason(reason)
      reason.in?(GiveawayAward::SITE_REASONS) ? I18n.t("views.giveaways.app.revoked_#{reason}") : reason
    end
  end
end
