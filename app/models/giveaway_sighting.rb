# Fork-only: a member took part in giveaways from this device or address. Only
# keyed hashes, see Giveaways::Fingerprint. Written by Giveaways::Sightings,
# compared by Giveaways::Signals, forgotten by Giveaways::ForgetSightingsWorker.
class GiveawaySighting < ApplicationRecord
  KINDS = %w[ip device].freeze

  self.filter_attributes += %i[value_hash]

  belongs_to :user

  validates :kind, inclusion: { in: KINDS }
end
