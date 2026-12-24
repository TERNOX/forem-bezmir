# Fork-only: who may manage giveaways. The rules live in Giveaways::Access.
class GiveawayPolicy < ApplicationPolicy
  class Scope < Scope
    def resolve
      Giveaways::Access.scope(user, scope)
    end
  end

  # The menu link stays hidden until the browser knows who the visitor is
  # (AsyncInfo, applyApplicationPolicyToggles).
  def self.include_hidden_dom_class_for?(query:) # rubocop:disable Lint/UnusedMethodArgument
    true
  end

  def index?
    Giveaways::Access.creator?(user)
  end

  alias create? index?

  # Everything inside one giveaway: its form, prizes, keys (also revealing and
  # exporting them), members and log.
  def manage?
    Giveaways::Access.manage?(user, record)
  end

  alias show? manage?
  alias update? manage?
  alias destroy? manage?

  # What is not tied to one giveaway: global settings, bans, the whole log.
  def administer?
    Giveaways::Access.full?(user)
  end
end
