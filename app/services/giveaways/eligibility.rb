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
    # @param banned [Boolean, nil] nil: look it up, like staff
    # @param staff [Boolean, nil] do they have full access to giveaways?
    # @return [Symbol, nil] nil when the member may take part
    def self.user_reason(giveaway, user, participation, banned: nil, staff: nil)
      account = account_reason(user, banned)
      return account if account
      return :blocked if participation&.blocked?
      return :own_giveaway if giveaway.created_by_id == user.id
      return :staff if !giveaway.allow_staff? && (staff.nil? ? Access.full?(user) : staff)
      return :low_reputation if user.reputation_score < giveaway.min_reputation

      :account_too_new if account_too_new?(giveaway, user)
    end

    # The members of these participations who may take part, by the same rules. A
    # few queries for a thousand of them.
    #
    # @param participations [ActiveRecord::Relation<GiveawayParticipation>]
    # @return [Array<User>]
    def self.select_members(giveaway, participations)
      banned = GiveawayBan.where(user_id: participations.select(:user_id)).pluck(:user_id).to_set
      participations.preload(user: :roles).find_each.filter_map do |participation|
        # The account may be deleted at this moment.
        next unless (user = participation.user)

        staff = user.roles.any? { |role| Access::FULL_ROLES.include?(role.name) }
        reason = user_reason(giveaway, user, participation, banned: banned.include?(user.id), staff: staff)
        user if reason.nil?
      end
    end

    # What is wrong with the giveaway itself, for everybody.
    def self.giveaway_reason(giveaway)
      return :disabled unless ::Settings::Giveaways.enabled

      case phase = giveaway.phase
      when :open then nil
      when :drawing, :drawn then :closed
      else phase
      end
    end

    # What is wrong with the account in every giveaway.
    def self.account_reason(user, banned)
      return :unconfirmed unless user.confirmed? && user.email.present?
      return :restricted if user.spam_or_suspended? || user.banished? || user.score.to_i.negative?

      :banned if banned.nil? ? GiveawayBan.exists?(user_id: user.id) : banned
    end
    private_class_method :account_reason

    def self.account_too_new?(giveaway, user)
      giveaway.require_account_before_start? && giveaway.account_cutoff_at.present? &&
        user.created_at >= giveaway.account_cutoff_at
    end
    private_class_method :account_too_new?

    def initialize(giveaway, user, participation)
      @reason = self.class.giveaway_reason(giveaway)
      @reason ||= user ? self.class.user_reason(giveaway, user, participation) : :sign_in
    end

    def eligible?
      reason.nil?
    end
  end
end
