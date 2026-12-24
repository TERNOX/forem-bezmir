# Fork-only: one line of the giveaway log ("who got, did or saw what").
# Append-only; written through Giveaways::Log. Never holds a key or a gift message.
class GiveawayEvent < ApplicationRecord
  ACTIONS = %w[
    giveaway_published giveaway_cancelled giveaway_settings_changed giveaway_deleted
    keys_imported prizes_added item_deleted items_joined unit_voided unit_deleted key_revealed_by_admin keys_exported
    offer_drawn rerolled award_created award_held review_requested award_approved award_rejected
    award_delivered winner_email_sent winner_email_failed
    key_revealed fulfilment_requested gift_sent gift_text_seen_by_admin winner_email_requested award_revoked
    credits_spent credits_refunded
    fulfilment_request_failed review_request_failed raffle_summary_failed
    raffle_entered raffle_left raffle_drawn raffle_summary_sent
    claim_blocked member_blocked member_unblocked member_banned member_unbanned user_removed user_merged
  ].freeze

  belongs_to :giveaway, optional: true, inverse_of: :events
  belongs_to :user, optional: true
  belongs_to :actor, class_name: "User", optional: true

  validates :action, inclusion: { in: ACTIONS }

  def readonly?
    persisted?
  end
end
