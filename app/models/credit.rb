class Credit < ApplicationRecord
  attr_accessor :number_to_purchase

  belongs_to :user, optional: true
  belongs_to :organization, optional: true
  belongs_to :purchase, polymorphic: true, optional: true

  scope :spent, -> { where(spent: true) }
  scope :unspent, -> { where(spent: false) }

  %i[user organization].each do |type|
    counter_culture type,
                    column_name: ->(model) { "#{model.spent ? 'spent' : 'unspent'}_credits_count" },
                    column_names: {
                      ["credits.spent = ?", true] => "spent_credits_count",
                      ["credits.spent = ?", false] => "unspent_credits_count",
                      ["credits.id > ?", 0] => "credits_count"
                    }
  end

  def self.add_to(user_or_org, amount)
    return unless amount.positive?

    now = Time.current
    association_id = "#{user_or_org.class.name.underscore}_id"
    attributes = Array.new(amount) do
      {
        association_id => user_or_org.id,
        :created_at => now,
        :updated_at => now
      }
    end

    one_change_at_a_time(user_or_org) do
      insert_all(attributes)
      update_cache_columns(user_or_org)
    end
  end

  # Remove an :amount of credits from the given :user_or_org.
  #
  # @param user_or_org [#credits] the "owner" of the credits.
  # @param amount [Integer] the amount of credits to remove from the
  #        owner.
  #
  # @note If you specify removing more credits than the owner has, it
  #       will remove all of their credits but not create a negative
  #       balance.
  def self.remove_from(user_or_org, amount)
    one_change_at_a_time(user_or_org) do
      user_or_org.credits.unspent.limit(amount).delete_all
      update_cache_columns(user_or_org)
    end
  end

  COUNTERS = %w[credits_count spent_credits_count unspent_credits_count].freeze
  private_constant :COUNTERS

  # Fork-only: members spend credits in giveaways (Giveaways::Credits) while badges and
  # admins add or remove some. Without the lock one of them would save counters that
  # don't know about the other, or an admin would remove a credit that is being spent.
  #
  # @param user_or_org [#credits] the "owner" of the credits.
  def self.one_change_at_a_time(user_or_org)
    transaction do
      saved = user_or_org.class.lock("FOR NO KEY UPDATE").where(id: user_or_org.id).pick(*COUNTERS)
      # Loaded before somebody else's change: `update` would skip a counter that
      # looks right only in memory.
      COUNTERS.zip(Array(saved)) { |name, value| user_or_org[name] = value } if saved
      user_or_org.clear_attribute_changes(COUNTERS)
      yield
    end
  end
  private_class_method :one_change_at_a_time

  # Update the given :user_or_org's cached information.
  #
  # @param user_or_org [#credits] the "owner" of the credits.
  def self.update_cache_columns(user_or_org)
    user_or_org.update(
      credits_count: user_or_org.credits.size,
      spent_credits_count: user_or_org.credits.spent.size,
      unspent_credits_count: user_or_org.credits.unspent.size,
    )
  end
end
