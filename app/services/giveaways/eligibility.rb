module Giveaways
  # Can this person take part in this giveaway right now?
  class Eligibility
    # The first one that applies is the answer.
    REASONS = %i[
      disabled draft cancelled upcoming closed exhausted
      sign_in unconfirmed restricted banned blocked own_giveaway staff low_reputation account_too_new
    ].freeze

    attr_reader :reason

    def self.call(...)
      new(...)
    end

    # The rules about the member alone, whatever state the giveaway is in.
    #
    # @param participation [GiveawayParticipation, nil] of this member here
    # @return [Symbol, nil] nil when the member may take part
    def self.user_reason(giveaway, user, participation)
      account = account_reason(user)
      return account if account
      return :blocked if participation&.blocked?
      return :own_giveaway if giveaway.created_by_id == user.id
      return :staff if !giveaway.allow_staff? && Access.full?(user)
      return :low_reputation if user.reputation_score < giveaway.min_reputation

      :account_too_new if account_too_new?(giveaway, user)
    end

    # What is wrong with the account in every giveaway.
    def self.account_reason(user)
      return :unconfirmed unless user.confirmed? && user.email.present?
      return :restricted if user.spam_or_suspended? || user.banished? || user.score.to_i.negative?

      :banned if GiveawayBan.exists?(user_id: user.id)
    end
    private_class_method :account_reason

    def self.account_too_new?(giveaway, user)
      giveaway.require_account_before_start? && giveaway.account_cutoff_at.present? &&
        user.created_at >= giveaway.account_cutoff_at
    end
    private_class_method :account_too_new?

    def initialize(giveaway, user, participation)
      @reason = giveaway_reason(giveaway)
      @reason ||= user ? self.class.user_reason(giveaway, user, participation) : :sign_in
    end

    def eligible?
      reason.nil?
    end

    private

    def giveaway_reason(giveaway)
      return :disabled unless ::Settings::Giveaways.enabled

      case phase = giveaway.phase
      when :open then nil
      when :drawing, :drawn then :closed
      else phase
      end
    end
  end
end
