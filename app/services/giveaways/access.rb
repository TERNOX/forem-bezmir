module Giveaways
  # The one place that decides who may manage giveaways:
  #
  # - full access (admins, super admins): everything, including settings and bans;
  # - creators: people holding a role ticked in Settings::Giveaways.creator_roles,
  #   or the personal role "Resource Admin: Giveaway". They manage only the
  #   giveaways they created themselves;
  # - suspended and spam members: nothing, whatever other roles they hold.
  #
  # Roles are read from the database on every call. The cached checks
  # (User#trusted?, #cached_role_names) can stay true for days if a role is
  # removed without callbacks, and access to keys must end with the role.
  module Access
    FULL_ROLES = Authorizer::RoleBasedQueries::ANY_ADMIN_ROLES.map(&:to_s).freeze
    BLOCKED_ROLES = %w[suspended spam].freeze
    RESOURCE_ROLE = "single_resource_admin".freeze

    module_function

    def full?(user)
      level(user) == :full
    end

    def creator?(user)
      level(user).present?
    end

    def manage?(user, giveaway)
      case level(user)
      when :full then true
      when :creator then giveaway.created_by_id.present? && giveaway.created_by_id == user.id
      else false
      end
    end

    # May the person open the giveaway's page? A draft and everything while the
    # feature is off exist only for people who manage them.
    def visible?(user, giveaway)
      public?(giveaway) || manage?(user, giveaway)
    end

    def public?(giveaway)
      ::Settings::Giveaways.enabled && giveaway.published_at.present?
    end

    # Giveaways the person may see and manage. Load records through it, so
    # somebody else's giveaway is "not found" and not "forbidden".
    def scope(user, relation = Giveaway.all)
      case level(user)
      when :full then relation
      when :creator then relation.where(created_by_id: user.id)
      else relation.none
      end
    end

    # @return [:full, :creator, nil]
    def level(user)
      return if user.nil? || user.new_record?

      ticked = ::Settings::Giveaways.allowed_creator_roles
      roles = user.roles.where(name: FULL_ROLES + BLOCKED_ROLES + [RESOURCE_ROLE] + ticked)
        .pluck(:name, :resource_type)
      names = roles.map(&:first)

      return if names.intersect?(BLOCKED_ROLES)
      return :full if names.intersect?(FULL_ROLES)

      :creator if names.intersect?(ticked) || roles.include?([RESOURCE_ROLE, "Giveaway"])
    end
  end
end
