# Fork-only: one member's state in one giveaway: the cards on the screen of a
# pool, rerolls spent, the entry of a raffle, a block. Its row is also the lock
# that lets a member do one thing at a time (see Giveaways).
class GiveawayParticipation < ApplicationRecord
  # The page counts down to offer_held_until. A request sent in the last second still
  # finds the cards kept.
  HOLD_GRACE = 5.seconds

  belongs_to :giveaway, inverse_of: :participations
  belongs_to :user
  belongs_to :blocked_by, class_name: "User", optional: true

  # Whom the draw of a raffle chooses from. Whether they may still win is decided then.
  scope :entrants, -> { where.not(entered_at: nil).where(blocked_at: nil) }

  # Whose cards nobody else may take at this moment (Giveaways::Pool::Offer).
  scope :holding, -> { where("giveaway_participations.offer_held_until > ?", HOLD_GRACE.ago) }

  def blocked?
    blocked_at.present?
  end

  # Has the member already asked for games?
  def offer_started?
    offer_drawn_at.present?
  end

  # The same as the scope.
  def holding?
    offer_held_until.present? && offer_held_until > HOLD_GRACE.ago
  end

  def rerolls_used_on_day(date)
    rerolls_used_on == date ? rerolls_used_that_day : 0
  end
end
