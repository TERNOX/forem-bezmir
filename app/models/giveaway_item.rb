# Fork-only: a game or another prize inside a giveaway. How many there are is
# the number of its units: one per key, or one per hand-delivered gift.
class GiveawayItem < ApplicationRecord
  DELIVERIES = %w[key manual].freeze
  PLATFORMS = %w[steam gog epic xbox playstation switch other].freeze
  METADATA_STATUSES = %w[pending ok failed skipped].freeze
  MAX_MANUAL_UNITS = 100
  PLACEHOLDER_TONES = 6
  # After this long the search for a picture is considered lost.
  LOOKUP_TIMEOUT = 15.minutes

  belongs_to :giveaway, inverse_of: :items
  belongs_to :game, optional: true
  # First, so that it refuses before any unit is deleted.
  has_many :awards, class_name: "GiveawayAward", dependent: :restrict_with_error, inverse_of: :item
  has_many :units, class_name: "GiveawayUnit", dependent: :delete_all, inverse_of: :item

  mount_uploader :image, GiveawayImageUploader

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
  scope :looking_for_metadata, -> { where(metadata_status: "pending") }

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

  # metadata_status:
  # - pending: the site is looking for the title and the picture;
  # - ok: found by the site; an uploaded picture never has this status;
  # - failed: nothing found, somebody may try again;
  # - skipped: the site doesn't look, the picture is up to people.
  def looking_for_metadata?
    metadata_status == "pending"
  end

  def lookup_stalled?
    looking_for_metadata? && updated_at < LOOKUP_TIMEOUT.ago
  end

  # Call it before saving what a person changed in the form: decides whether the
  # site has to look for the picture again. Saving does not start the search,
  # Giveaways::FetchItemMetadataWorker.queue_for does.
  def plan_metadata_lookup
    follow_steam_app_id
    if image.cached? || own_picture?
      # The picture is here, but the real title may still be missing.
      self.metadata_status = placeholder_title? ? "pending" : "skipped"
    elsif remove_image?
      # Somebody didn't like the picture; the next search would bring it back.
      assign_attributes(game: nil, metadata_status: "skipped")
    elsif steam_app_id_changed? || (title_changed? && metadata_status == "failed")
      assign_attributes(remove_image: true, game: nil, metadata_status: "pending")
    end
  end

  # Colour of the card that stands in for a missing picture (0 to 5), the same
  # for the same title everywhere. See giveaways/_picture.html.erb.
  def placeholder_tone
    Zlib.crc32(title.to_s) % PLACEHOLDER_TONES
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

  def own_picture?
    image.present? && metadata_status != "ok" && !remove_image?
  end

  def follow_steam_app_id
    return unless steam_app_id_changed? && steam_app_id && title == self.class.placeholder_title(steam_app_id_was)

    self.title = self.class.placeholder_title(steam_app_id)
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
