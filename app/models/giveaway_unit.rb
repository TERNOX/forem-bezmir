# Fork-only: one deliverable of a giveaway: a key, or one hand-delivered gift
# (then there is no code). The key is stored encrypted (Giveaways::Cipher);
# lists show only its last characters (#masked_code).
class GiveawayUnit < ApplicationRecord
  STATUSES = %w[available assigned void].freeze
  HINT_LENGTH = 4

  self.filter_attributes += %i[encrypted_code code_digest]

  belongs_to :giveaway, inverse_of: :units
  belongs_to :item, class_name: "GiveawayItem", foreign_key: :giveaway_item_id, inverse_of: :units
  belongs_to :created_by, class_name: "User", optional: true
  has_many :awards, class_name: "GiveawayAward", dependent: :restrict_with_error, inverse_of: :unit

  enum :status, STATUSES.index_by(&:itself), validate: true

  before_validation { self.giveaway ||= item&.giveaway }
  before_destroy :refuse_when_assigned

  # Columns for a new key; also used by the bulk import.
  def self.code_attributes(code)
    { encrypted_code: Giveaways::Cipher.encrypt(code), code_digest: Giveaways::Cipher.digest(code),
      code_hint: hint_for(code) }
  end

  # The last characters, but never more than a third of a short key.
  def self.hint_for(code)
    code.last([HINT_LENGTH, code.length / 3].min)
  end

  # The key in plain text, nil for a hand-delivered gift. Call it only to answer
  # a reveal or an export, or to write the winner's email.
  #
  # @raise [Giveaways::Cipher::UnreadableError]
  def code
    Giveaways::Cipher.decrypt(encrypted_code) if encrypted_code
  end

  def code=(value)
    assign_attributes(self.class.code_attributes(value))
  end

  # Opens Steam with the key filled in. Other stores have no such address.
  def activation_url
    return unless encrypted_code && item.platform == "steam"

    "https://store.steampowered.com/account/registerkey?#{{ key: code }.to_query}"
  end

  # Gives this key or copy to a member. Call it under the locks described in
  # Giveaways; the member hears about it from Giveaways::DeliverAwardWorker.
  #
  # @param evidence [Hash] what Giveaways::Signals found out, and why it is held
  def give_to!(user, source:, status: item.manual? ? "pending" : "delivered", **evidence)
    now = Time.current
    update!(status: "assigned", assigned_at: now)
    awards.create!(
      giveaway: giveaway, item: item, user: user, recipient_label: Giveaways::Log.label(user),
      slot: giveaway.awards.where(user_id: user.id).free_slot, source: source, status: status,
      delivered_at: (now if status == "delivered"), email_hash: Giveaways::Fingerprint.email_hash(user.email),
      **evidence
    )
  end

  def masked_code
    "•••••-•••••-#{code_hint}" if encrypted_code
  end

  private

  def refuse_when_assigned
    return unless assigned?

    errors.add(:base, I18n.t("models.giveaway_unit.assigned"))
    throw :abort
  end
end
