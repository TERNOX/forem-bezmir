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
  WINNER_NOTE_LENGTH = 500
  ADMIN_MESSAGE_LENGTH = 2000
  REVOKE_REASON_LENGTH = 300
  # Reasons written by the site itself. Members read them translated
  # (views.giveaways.app.revoked_*); any other reason was typed by a person.
  CANCELLED = "giveaway_cancelled".freeze
  SITE_REASONS = [CANCELLED, "account_removed", "not_approved"].freeze
  # "Please send this gift" goes out again after the winner changes the note, but
  # nobody can flood the mailbox that way.
  MAX_NOTICES = 5

  self.filter_attributes += %i[encrypted_admin_message ip_hash device_hash email_hash]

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
  validates :winner_note, length: { maximum: WINNER_NOTE_LENGTH }

  scope :current, -> { where.not(status: "revoked") }
  # Whoever has one of these had their chance in a raffle, also when it was taken back.
  # Not when that happened only because the raffle was cancelled: once it is published
  # again, everybody can win.
  scope :counted, lambda {
    where("giveaway_awards.status <> 'revoked' OR giveaway_awards.revoke_reason IS DISTINCT FROM ?", CANCELLED)
  }
  # Promised, but the member has not received anything yet.
  scope :undelivered, -> { where(status: %w[held pending]) }
  # The winner can be written to about these (GiveawayMailer.for_winner).
  scope :emailable, lambda {
    where(status: %w[pending delivered]).joins(:user).where.not(users: { email: [nil, ""] })
  }
  # The email about the current status has not been sent, or is not being sent right now.
  scope :awaiting_email, -> { emailable.where(delivery_emailed_at: nil) }
  # Gifts to send by hand that nobody has been told about, or not about the latest note.
  scope :awaiting_notice, -> { pending.where(fulfilment_notified_at: nil).where.not(user_id: nil) }

  # Held prizes nobody has been told about yet. The same column as for gifts to send:
  # it is about whatever somebody has to do with the prize now.
  scope :awaiting_review_notice, -> { held.where(fulfilment_notified_at: nil).where.not(user_id: nil) }
  # Something about the member is worth a look.
  scope :marked, -> { where("giveaway_awards.signals <> '{}'") }

  # Not simply "how many + 1": an earlier one may have been taken back. Call it on
  # the awards of one member in one giveaway.
  def self.free_slot
    (SLOTS.to_a - current.pluck(:slot)).first
  end

  # What came with a gift sent by hand: a code, a link, a few words.
  #
  # @raise [Giveaways::Cipher::UnreadableError]
  def admin_message
    Giveaways::Cipher.decrypt(encrypted_admin_message) if encrypted_admin_message
  end

  def admin_message=(text)
    self.encrypted_admin_message = (Giveaways::Cipher.encrypt(text) if text.present?)
  end

  # What only the winner may read: the key, or what came with the gift.
  #
  # @raise [Giveaways::Cipher::UnreadableError]
  def secret_text
    item.manual? ? admin_message : unit.code
  end

  # The winner has the gift, or may know the key: giving it to somebody else would
  # most likely give them nothing.
  def handed_over?
    delivered? && (item.manual? || revealed_at.present? || delivery_emailed_at.present?)
  end

  # Changes together with the note. The page sends it back, so that nobody sends a
  # gift by an outdated note.
  def note_version
    Digest::SHA256.hexdigest(winner_note.to_s).first(16)
  end

  # How many times somebody was asked by email to send this gift.
  def notices_count
    giveaway.events.where(action: "fulfilment_requested", giveaway_award_id: id).count
  end

  # Accounts that looked like the same person when this prize was taken, and had one
  # already or took part in the same draw: [{ "user_id", "award_id", "by", "entrant" }],
  # see Giveaways::Signals.
  def suspected_matches
    Array(signals["matches"]).select { |match| match["award_id"] || match["entrant"] }
  end

  # Takes the prize back. Its key or copy goes to the unused ones, or is put aside
  # for good. The credits it cost are another matter, see Giveaways::Credits.refund.
  def take_back!(reason:, actor: nil, to_stock: true)
    transaction do
      update!(status: "revoked", revoked_at: Time.current, revoked_by: actor, revoke_reason: reason)
      unit.update!(status: to_stock ? "available" : "void", assigned_at: nil,
                   void_reason: ("taken back from #{recipient_label}" unless to_stock))
    end
  end
end
