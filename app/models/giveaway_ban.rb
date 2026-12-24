# Fork-only: keeps a member out of every giveaway. Written by Giveaways::Ban; one
# giveaway only: GiveawayParticipation#blocked_at.
class GiveawayBan < ApplicationRecord
  REASON_LENGTH = 200

  belongs_to :user
  belongs_to :created_by, class_name: "User", optional: true

  validates :reason, length: { maximum: REASON_LENGTH }
end
