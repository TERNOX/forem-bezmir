# Fork-only: a game or another prize inside a giveaway. How many there are is
# the number of its units: one per key, or one per hand-delivered gift.
class GiveawayItem < ApplicationRecord
  DELIVERIES = %w[key manual].freeze
  PLATFORMS = %w[steam gog epic xbox playstation switch other].freeze
  METADATA_STATUSES = %w[pending ok failed skipped].freeze
  MAX_MANUAL_UNITS = 100

  belongs_to :giveaway, inverse_of: :items
  belongs_to :game, optional: true
  has_many :units, class_name: "GiveawayUnit", dependent: :delete_all, inverse_of: :item

  mount_uploader :image, GiveawayImageUploader

  before_validation :skip_metadata_for_manual, on: :create
  before_destroy :refuse_with_assigned_units, prepend: true

  validates :title, presence: true, length: { maximum: 255 }
  validates :delivery, inclusion: { in: DELIVERIES }
  validates :platform, inclusion: { in: PLATFORMS }
  validates :metadata_status, inclusion: { in: METADATA_STATUSES }
  validates :steam_app_id, numericality: { only_integer: true, in: 1..9_999_999_999 }, allow_nil: true
  validates :store_url, length: { maximum: 500 }, url: { allow_blank: true, no_local: true, schemes: %w[http https] }
  validates :note, length: { maximum: 140 }
  validates :winner_prompt, length: { maximum: 300 }
  validate :delivery_unchanged_with_units, if: :delivery_changed?, on: :update
  validate :notification_address_for_manual_prize, on: :create

  scope :active, -> { where(active: true) }

  # Shown until the real title arrives from Steam.
  def self.placeholder_title(steam_app_id)
    "Steam app #{steam_app_id}"
  end

  def placeholder_title?
    steam_app_id.present? && title == self.class.placeholder_title(steam_app_id)
  end

  def manual?
    delivery == "manual"
  end

  def image_url
    image.url.presence || game&.artwork_url
  end

  def store_link
    store_url.presence || ("https://store.steampowered.com/app/#{steam_app_id}/" if steam_app_id)
  end

  # Adds hand-delivered gifts: `count` units without a code.
  def add_manual_units!(count, created_by:)
    raise ArgumentError, "Only hand-delivered prizes have units without a key" unless manual?
    raise ArgumentError, "Quantity must be 1 to #{MAX_MANUAL_UNITS}" unless count.in?(1..MAX_MANUAL_UNITS)

    transaction do
      count.times { units.create!(giveaway: giveaway, created_by: created_by) }
      Giveaways::Log.call("prizes_added", giveaway: giveaway, item: self, actor: created_by, count: count)
    end
  end

  private

  def skip_metadata_for_manual
    self.metadata_status = "skipped" if manual?
  end

  def delivery_unchanged_with_units
    errors.add(:delivery, I18n.t("models.giveaway_item.delivery_locked")) if units.exists?
  end

  # The same rule as for publishing: somebody must be told to send the gift.
  def notification_address_for_manual_prize
    return unless manual? && giveaway&.published? && giveaway.notification_email.blank?

    errors.add(:base, I18n.t("models.giveaway.notify_email_required"))
  end

  def refuse_with_assigned_units
    return unless units.assigned.exists?

    errors.add(:base, I18n.t("models.giveaway_item.has_awards"))
    throw :abort
  end
end
