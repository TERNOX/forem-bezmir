# Fork-only: a giveaway of game keys and other prizes. Two kinds:
#
# - pool: many games; a member gets a few random ones to choose from, may reroll
#   a limited number of times and takes one (or more, with bonus tiers);
# - raffle: members enter, winners are drawn at closes_at (Giveaways::Raffle::Draw).
#
# Prizes are GiveawayItem, every single key or gift is a GiveawayUnit.
# Who may manage a giveaway is decided in Giveaways::Access.
class Giveaway < ApplicationRecord
  resourcify

  KINDS = %w[pool raffle].freeze
  # Kinds that have a page for members. The list and the embed go by it too.
  KINDS_WITH_PAGE = %w[pool raffle].freeze
  STATUSES = %w[draft published cancelled].freeze
  DUPLICATE_POLICIES = Settings::Giveaways::DUPLICATE_POLICIES
  REROLL_RESETS = %w[never daily].freeze
  POOL_VISIBILITIES = %w[counts titles hidden].freeze
  SLUG_FORMAT = /\A[0-9a-z\-_]+\z/
  SLUG_LENGTH = 100
  # Backgrounds of the drawn picture, see components/giveaway-cover.scss.
  COVER_TONES = 5
  # Addresses under /giveaways/ that are pages of their own.
  RESERVED_SLUGS = %w[mine awards new].freeze

  mount_uploader :banner_image, GiveawayImageUploader

  belongs_to :created_by, class_name: "User", optional: true
  # First, so that it refuses before any prize is deleted.
  has_many :awards, class_name: "GiveawayAward", dependent: :restrict_with_error, inverse_of: :giveaway
  has_many :items, -> { order(:position, :id) }, class_name: "GiveawayItem", dependent: :destroy, inverse_of: :giveaway
  has_many :units, class_name: "GiveawayUnit", dependent: :delete_all, inverse_of: :giveaway
  has_many :participations, class_name: "GiveawayParticipation", dependent: :delete_all, inverse_of: :giveaway
  has_many :events, class_name: "GiveawayEvent", dependent: :nullify, inverse_of: :giveaway

  enum :kind, KINDS.index_by(&:itself), validate: true
  enum :status, STATUSES.index_by(&:itself), validate: true

  before_validation :normalize_slug
  before_validation :stamp_status_dates
  before_save :render_description
  before_destroy :refuse_with_given_prizes, prepend: true
  after_commit :refresh_embeds, on: %i[update destroy], if: :embeds_outdated?

  validates :title, presence: true, length: { maximum: 150 }
  validates :slug, presence: true, length: { maximum: SLUG_LENGTH }, format: { with: SLUG_FORMAT },
                   exclusion: { in: RESERVED_SLUGS }, uniqueness: { case_sensitive: false }
  validates :duplicate_policy, inclusion: { in: DUPLICATE_POLICIES }
  validates :reroll_reset, inclusion: { in: REROLL_RESETS }
  validates :pool_visibility, inclusion: { in: POOL_VISIBILITIES }
  validates :notify_email, length: { maximum: 254 }, email: true, allow_blank: true
  validates :min_reputation, numericality: { only_integer: true, in: 0..1_000_000 }
  validates :base_rerolls, numericality: { only_integer: true, in: 0..20 }
  validates :base_awards, numericality: { only_integer: true, in: 1..5 }
  validates :reroll_daily_cap, numericality: { only_integer: true, in: 0..20 }, allow_nil: true
  validates :extra_awards_delay_hours, numericality: { only_integer: true, in: 0..8760 }
  validates :offer_hold_minutes, numericality: { only_integer: true, in: 0..60 }
  validates :credit_award_cost, numericality: { only_integer: true, in: 1..100_000 }, allow_nil: true
  validates :credit_awards_max, numericality: { only_integer: true, in: 0..5 }
  validate :kind_unchanged, on: :update
  validate :tiers_valid
  validate :closes_after_opens
  # Checked only when one of their own fields changes, so that later saves of a
  # running giveaway (the draw, for one) can't fail on them.
  validate :ready_to_publish, if: -> { published? && will_save_change_to_status? }
  validate :draw_time_can_change,
           if: -> { raffle? && published? && !will_save_change_to_status? && will_save_change_to_closes_at? }
  validate :prizes_have_notification_address,
           if: -> { published? && (will_save_change_to_status? || will_save_change_to_notify_email?) }

  scope :with_page, -> { where(kind: KINDS_WITH_PAGE) }
  # Members have seen it, or could have. A cancelled one keeps its page.
  scope :ever_published, -> { where.not(published_at: nil) }
  # Entries are closed, and the winners are not drawn yet. The same as #winners_drawn?.
  scope :awaiting_draw, lambda {
    raffle.published.where(closes_at: ..Time.current).where("drawn_at IS NULL OR drawn_at < closes_at")
  }
  # Raffles that were drawn without an email about it (Giveaways::RaffleSummaryWorker).
  scope :waiting_for_summary, lambda {
    told = GiveawayEvent.where(action: "raffle_summary_sent")
      .where("giveaway_events.giveaway_id = giveaways.id AND giveaway_events.created_at >= giveaways.drawn_at")
    raffle.published.where.not(drawn_at: nil).where.not(told.arel.exists)
  }

  # An unsaved giveaway with the site-wide defaults filled in.
  def self.with_defaults(attributes = {})
    settings = Settings::Giveaways
    new({ min_reputation: settings.default_min_reputation,
          require_account_before_start: settings.default_require_account_before_start,
          duplicate_policy: settings.default_duplicate_policy,
          tiers: settings.default_tiers }.merge(attributes))
  end

  # Moves a draft (or a cancelled giveaway) to members. Returns false with errors
  # when something is missing: no prizes, no draw time, nobody to notify.
  def publish
    return true if update(status: "published")

    restore_attributes
    false
  end

  def cancel
    update(status: "cancelled")
  end

  # What visitors see it as, at a given moment.
  #
  # @param in_stock [Boolean, nil] pass it when the stock is already known (lists)
  def phase(now = Time.current, in_stock: nil)
    return status.to_sym unless published?
    return :upcoming if opens_at.present? && opens_at > now
    return raffle_closed_phase if closes_at.present? && closes_at <= now

    return :open unless pool?

    in_stock = in_stock? if in_stock.nil?
    in_stock ? :open : :exhausted
  end

  # Has the raffle been drawn for the closing time it has now? Compared rather than
  # only stored: moving the time to a later date opens the raffle again, and then the
  # site draws once more, for what is left.
  def winners_drawn?
    drawn_at.present? && closes_at.present? && drawn_at >= closes_at
  end

  # Whom a draw chooses from. Nobody wins twice in one raffle, also not after their
  # prize was taken back (GiveawayAward.counted).
  def entrants_without_prize
    participations.entrants.where.not(user_id: awards.counted.where.not(user_id: nil).select(:user_id))
  end

  # May everybody see the list of prizes? What a raffle is about is no secret.
  def prizes_listed?
    raffle? || pool_visibility == "titles"
  end

  # For a giveaway without a picture of its own. From the id, because the picture stays
  # in the saved HTML of posts.
  def cover_tone
    id % COVER_TONES
  end

  def page?
    kind.in?(KINDS_WITH_PAGE)
  end

  # The moment members could first take part; nil for a draft.
  def started_at
    [opens_at, published_at].compact.max if published_at
  end

  # Prizes that can still be given: free units of active items.
  def available_units
    units.available.joins(:item).where(giveaway_items: { active: true })
  end

  def in_stock?
    available_units.exists?
  end

  # Rows [{ "min_reputation", "rerolls", "awards" }], sorted by reputation.
  def tiers=(rows)
    super(Giveaways::Tiers.normalize(rows))
  end

  # How many rerolls and games a member with this reputation gets.
  def allowance_for(reputation)
    tier = Giveaways::Tiers.reached(tiers, reputation)
    { rerolls: tier ? tier["rerolls"] : base_rerolls, awards: tier ? tier["awards"] : base_awards }
  end

  # May members buy a game for credits after their free ones? A raffle ignores the price.
  def sells_games?
    pool? && credit_award_cost.present? && credit_awards_max.positive?
  end

  # Are the cards of a pool kept for the member who is choosing? See Giveaways::Pool::Offer.
  def holds_offers?
    pool? && offer_hold_minutes.positive?
  end

  # Where "please send this prize by hand" and the raffle summary go. These emails
  # hold the winner's address, so a creator who may no longer manage giveaways
  # doesn't get them.
  def notification_email
    notify_email.presence || creator_email || Settings::Giveaways.fulfilment_email.presence
  end

  private

  def creator_email
    created_by.email.presence if created_by && Giveaways::Access.manage?(created_by, self)
  end

  def raffle_closed_phase
    return :closed unless raffle?

    winners_drawn? ? :drawn : :drawing
  end

  # A slug typed by hand is kept as it is; one made from the title gets a
  # number when it is taken.
  def normalize_slug
    self.slug = slug.to_s.strip.downcase.presence || slug_from_title
  end

  def slug_from_title
    base = Sterile.sluggerize(title.to_s).to_s.gsub(/[^0-9a-z\-_]/, "").first(SLUG_LENGTH - 10).presence || "giveaway"
    numbered = (2..50).map { |number| "#{base}-#{number}" }
    [base, *numbered].detect { |slug| RESERVED_SLUGS.exclude?(slug) && !Giveaway.exists?(slug: slug) } ||
      "#{base}-#{SecureRandom.hex(4)}"
  end

  def stamp_status_dates
    self.cancelled_at = cancelled? ? cancelled_at || Time.current : nil
    return unless published?

    self.published_at ||= Time.current
    self.account_cutoff_at ||= published_at
  end

  def render_description
    return unless description_markdown_changed?

    self.description_html = MarkdownProcessor::Parser.new(description_markdown).evaluate_limited_markdown
  end

  def kind_unchanged
    errors.add(:kind, I18n.t("models.giveaway.kind_locked")) if will_save_change_to_kind?
  end

  def tiers_valid
    errors.add(:base, I18n.t("models.giveaway.tiers_invalid")) unless Giveaways::Tiers.valid?(tiers)
  end

  def closes_after_opens
    return if opens_at.blank? || closes_at.blank? || closes_at > opens_at

    errors.add(:closes_at, I18n.t("models.giveaway.closes_before_opens"))
  end

  def ready_to_publish
    errors.add(:base, I18n.t("models.giveaway.no_prizes")) unless in_stock?
    if raffle?
      draw_time_ahead
    elsif closes_at.present? && closes_at <= Time.current
      errors.add(:closes_at, I18n.t("models.giveaway.closes_in_past"))
    end
  end

  # Whole sentences, because the form doesn't call it "Closes at".
  def draw_time_ahead
    if closes_at.blank?
      errors.add(:base, I18n.t("models.giveaway.draw_time_required"))
    elsif closes_at <= Time.current
      errors.add(:base, I18n.t("models.giveaway.draw_time_in_past"))
    end
  end

  # A time in the past would draw the winners at once, most likely by mistake. After
  # the draw a later time opens the raffle again, so there must be something to win.
  # The draw may be running at this moment: wait for it and look at what it has left.
  def draw_time_can_change
    draw_time_ahead
    return if errors.include?(:base)

    drawn_at, closes_at = self.class.lock.where(id: id).pick(:drawn_at, :closes_at)
    return if drawn_at.nil? || closes_at.nil? || drawn_at < closes_at
    return if self.class.uncached { in_stock? }

    errors.add(:base, I18n.t("models.giveaway.nothing_to_draw"))
  end

  def prizes_have_notification_address
    return if notification_email.present? || !items.exists?(delivery: "manual")

    errors.add(:base, I18n.t("models.giveaway.notify_email_required"))
  end

  def embeds_outdated?
    destroyed? || saved_change_to_title? || saved_change_to_banner_image? || saved_change_to_slug?
  end

  def refresh_embeds
    [slug, slug_before_last_save].compact.uniq.each { |name| Giveaways::RefreshEmbedsWorker.perform_async(name) }
  end

  # Prizes already given must stay in the log and on "My games": cancel instead.
  def refuse_with_given_prizes
    return unless units.assigned.exists?

    errors.add(:base, I18n.t("models.giveaway.has_awards"))
    throw :abort
  end
end
