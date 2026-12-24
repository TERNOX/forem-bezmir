module Notifications
  # Fork-only: what other people did with a member's giveaway prize. A game the
  # member picked is no news to them.
  module GiveawayAwards
    # What happened => states of the prize in which that is still news: a job that
    # runs late must not announce a prize that was taken back since.
    #
    # For another event add it here, its texts to views.giveaways.notification, and
    # queue Notifications::GiveawayAwardWorker once the change is committed.
    ACTIONS = {
      "granted" => %w[pending delivered],
      # The winner is not on the page when the site draws, so also when a moderator
      # checks the prize first.
      "won" => %w[held pending delivered],
      "sent" => %w[delivered],
      "revoked" => %w[revoked],
      # A moderator has checked a held prize.
      "approved" => %w[pending delivered],
      "rejected" => %w[revoked]
    }.freeze
  end
end
