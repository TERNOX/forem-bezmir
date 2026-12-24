module Settings
  # Fork-only: site-wide settings of game key giveaways. Only people with full
  # access may change them (GiveawayPolicy#administer?).
  class Giveaways < Base
    self.table_name = :settings_giveaways

    CREATOR_ROLE_CHOICES = %w[super_moderator tag_moderator trusted].freeze
    DEFAULT_CREATOR_ROLES = %w[super_moderator tag_moderator].freeze
    DUPLICATE_POLICIES = %w[log hold block].freeze

    # Off keeps every member-facing page, embed and job dark. Admin pages always work.
    setting :enabled, type: :boolean, default: false

    # Who may create giveaways besides admins (see Giveaways::Access).
    setting :creator_roles, type: :array, default: DEFAULT_CREATOR_ROLES

    # Where "please send this prize" goes when neither the giveaway nor its
    # creator has an address (see Giveaway#notification_email).
    setting :fulfilment_email, type: :string, validates: { email: true, allow_blank: true }
    setting :key_in_email, type: :boolean, default: true

    # What a new giveaway starts with
    setting :default_min_reputation, type: :integer, default: 10,
                                     validates: { numericality: { only_integer: true, in: 0..1_000_000 } }
    setting :default_require_account_before_start, type: :boolean, default: true
    setting :default_tiers, type: :array, default: ::Giveaways::Tiers::PRESETS["standard"]
    setting :default_duplicate_policy, type: :string, default: "hold",
                                       validates: { inclusion: { in: DUPLICATE_POLICIES } }
    # Only a suggestion in the form: extra games for credits stay off per giveaway.
    setting :default_credit_award_cost, type: :integer, default: 250,
                                        validates: { numericality: { only_integer: true, in: 1..100_000 } }

    # Duplicate-account checks
    setting :new_account_days, type: :integer, default: 30,
                               validates: { numericality: { only_integer: true, in: 0..3650 } }
    setting :fingerprint_retention_days, type: :integer, default: 180,
                                         validates: { numericality: { only_integer: true, in: 1..3650 } }

    validate :creator_roles_known, if: -> { var == "creator_roles" }
    validate :default_tiers_valid, if: -> { var == "default_tiers" }

    # Giveaways are site-wide. Web requests carry a subforem in RequestStore
    # while Sidekiq jobs don't, so every accessor ignores the request's
    # subforem: both sides read and write the same global rows
    # (same as Settings::SocialAutopost).
    SUBFOREM_STORE_KEYS = %i[subforem_id default_subforem_id].freeze

    def self.globally
      saved = RequestStore.store.slice(*SUBFOREM_STORE_KEYS)
      SUBFOREM_STORE_KEYS.each { |key| RequestStore.store.delete(key) }
      yield
    ensure
      saved&.each { |key, value| RequestStore.store[key] = value }
    end

    keys.each do |key|
      [key, :"set_#{key}", :"#{key}="].each do |name|
        original = method(name)
        define_singleton_method(name) do |*args, **kwargs|
          globally { original.call(*args, **kwargs.except(:subforem_id)) }
        end
      end
    end

    # Ticked roles, limited to the ones on offer, so no stored value can open
    # giveaways to a role like "warned".
    def self.allowed_creator_roles
      Array(creator_roles) & CREATOR_ROLE_CHOICES
    end

    private

    def creator_roles_known
      unknown = Array(value) - CREATOR_ROLE_CHOICES
      errors.add(:base, "Unknown creator roles: #{unknown.join(', ')}") if unknown.any?
    end

    def default_tiers_valid
      errors.add(:base, I18n.t("models.giveaway.tiers_invalid")) unless ::Giveaways::Tiers.valid?(value)
    end
  end
end
