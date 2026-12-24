# Fork-only: one member's state in one giveaway: the cards on the screen of a
# pool, rerolls spent, the entry of a raffle, a block. Its row is also the lock
# that lets a member do one thing at a time (see Giveaways).
class GiveawayParticipation < ApplicationRecord
  belongs_to :giveaway, inverse_of: :participations
  belongs_to :user
  belongs_to :blocked_by, class_name: "User", optional: true

  # Whom the draw of a raffle chooses from. Whether they may still win is decided then.
  scope :entrants, -> { where.not(entered_at: nil).where(blocked_at: nil) }

  def blocked?
    blocked_at.present?
  end

  # Has the member already asked for games?
  def offer_started?
    offer_drawn_at.present?
  end

  def rerolls_used_on_day(date)
    rerolls_used_on == date ? rerolls_used_that_day : 0
  end
end
