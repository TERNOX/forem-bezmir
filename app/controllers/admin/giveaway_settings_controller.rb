module Admin
  # Fork-only: site-wide giveaway settings, for people with full access only.
  class GiveawaySettingsController < Admin::GiveawaysBaseController
    SETTINGS = %i[
      enabled fulfilment_email key_in_email default_min_reputation default_require_account_before_start
      default_duplicate_policy default_credit_award_cost new_account_days fingerprint_retention_days
    ].freeze
    NUMBERS = %w[default_min_reputation default_credit_award_cost new_account_days fingerprint_retention_days].freeze

    before_action { authorize(Giveaway, :administer?) }

    def show
      @settings = ::Settings::Giveaways
    end

    def update
      values = submitted_values
      # The settings themselves would quietly turn an empty or odd value into 0.
      odd = values.slice(*NUMBERS).reject { |_, value| value.match?(/\A\d+\z/) }.keys
      if odd.any?
        messages = odd.map { |name| "#{name.humanize} must be a whole number." }
        return respond_invalid(messages, admin_giveaway_settings_path)
      end

      changed = changed_settings(values)
      ::Settings::Giveaways.transaction do
        changed.each { |name| ::Settings::Giveaways.public_send(:"#{name}=", values[name]) }
        log("giveaway_settings_changed", changed: changed) if changed.any?
      end
      respond_saved(admin_giveaway_settings_path, "Settings saved.")
    rescue ActiveRecord::RecordInvalid => e
      respond_invalid(e.record.errors.full_messages, admin_giveaway_settings_path)
    ensure
      # A value read by another request while the transaction was open must not stay cached.
      ::Settings::Giveaways.clear_cache
    end

    private

    def submitted_values
      permitted = params.require(:giveaway_settings)
        .permit(*SETTINGS, creator_roles: [], default_tiers: Giveaways::Tiers::FIELDS)
      values = permitted.slice(*SETTINGS).to_h.transform_values { |value| value.to_s.strip }
      values["creator_roles"] = Array(permitted[:creator_roles]).compact_blank if permitted.key?(:creator_roles)
      values["default_tiers"] = Giveaways::Tiers.normalize(permitted[:default_tiers]) if permitted.key?(:default_tiers)
      values
    end

    def changed_settings(values)
      values.reject do |name, value|
        current = ::Settings::Giveaways.public_send(name)
        value == (value.is_a?(Array) ? current : stored_form(current))
      end.keys
    end

    def stored_form(value)
      case value
      when true then "1"
      when false, nil then value.nil? ? "" : "0"
      else value.to_s
      end
    end
  end
end
