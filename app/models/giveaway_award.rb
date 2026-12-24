# Fork-only: a prize given to a member: who got which GiveawayUnit.
#
#   held       a moderator checks the member first; the unit is reserved
#   pending    a prize sent by hand that is not sent yet
#   delivered  the member can see the key (or the gift was sent)
#   revoked    taken back; stays for the log and no longer counts
#
# Unique indexes guarantee, among awards that are not revoked, that a unit is
# given once and that a member has one award per slot and per game. Awards are
# written under the locks described in Giveaways.
class GiveawayAward < ApplicationRecord
  STATUSES = %w[held pending delivered revoked].freeze
  SOURCES = %w[pick draw grant].freeze
  SLOTS = (1..10)

  self.filter_attributes += %i[encrypted_admin_message]

  belongs_to :giveaway, inverse_of: :awards
  belongs_to :item, class_name: "GiveawayItem", foreign_key: :giveaway_item_id, inverse_of: :awards
  belongs_to :unit, class_name: "GiveawayUnit", foreign_key: :giveaway_unit_id, inverse_of: :awards
  # nil once the account is deleted, recipient_label still tells who it was.
  belongs_to :user, optional: true
  belongs_to :reviewed_by, class_name: "User", optional: true
  belongs_to :fulfilled_by, class_name: "User", optional: true
  belongs_to :revoked_by, class_name: "User", optional: true

  enum :status, STATUSES.index_by(&:itself), validate: true

  validates :source, inclusion: { in: SOURCES }
  validates :slot, inclusion: { in: SLOTS }

  scope :current, -> { where.not(status: "revoked") }
  # Promised, but the member has not received anything yet.
  scope :undelivered, -> { where(status: %w[held pending]) }

  # Takes back a prize nobody has seen: its key or copy can be given again.
  def return_to_stock!(reason:)
    transaction do
      update!(status: "revoked", revoked_at: Time.current, revoke_reason: reason)
      unit.update!(status: "available", assigned_at: nil)
    end
  end
end
