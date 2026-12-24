module Giveaways
  # The accounts a prize was marked for, as they are now: for the moderator who
  # decides whether it is one person. The award remembers only ids, so a renamed,
  # joined or deleted account and a prize that was taken back show up correctly.
  class DuplicateReview
    # by: Signals::KINDS. awards: everything the account got in this giveaway, also
    # what was taken back. user: nil when the account is deleted, then label tells
    # who it was. entry: the participation in a raffle, nil when it doesn't take part.
    # rival: the prize is held because this account took part in the same draw.
    Account = Struct.new(:user, :label, :awards, :by, :entry, :rival, keyword_init: true)

    def initialize(award)
      @award = award
      @giveaway = award.giveaway
    end

    # The member whose prize it is.
    def member
      @member ||= Account.new(user: award.user, label: award.recipient_label, awards: awards_of(award.user), by: [],
                              entry: entry_of(award.user))
    end

    # Accounts to compare with: they have, or had, a prize here, or a chance to win
    # this one.
    def others
      accounts.select { |account| account.awards.any? || account.rival }
    end

    # Accounts that only opened the giveaway.
    def onlookers
      accounts - others
    end

    # Accounts the prize is held for that are too many to be kept.
    def more
      award.signals["more_matches"].to_i
    end

    private

    attr_reader :award, :giveaway

    def accounts
      @accounts ||= Array(award.signals["matches"]).filter_map { |match| account(match) }
        .group_by { |account| account.user || account.label }.values.map do |same|
          same.first.tap { |account| account.by = Signals::KINDS & same.flat_map(&:by) }
        end
    end

    def account(match)
      other = giveaway.awards.includes(:item, :user).find_by(id: match["award_id"]) if match["award_id"]
      user = other ? other.user : User.find_by(id: match["user_id"])
      # Joined with the member since, or gone without having got anything.
      return if user == award.user || (user.nil? && other.nil?)

      Account.new(user: user, label: user ? Log.label(user) : other.recipient_label,
                  awards: user ? awards_of(user) : [other], by: match["by"], entry: entry_of(user),
                  rival: match["entrant"])
    end

    def entry_of(user)
      giveaway.participations.entrants.find_by(user_id: user.id) if user && giveaway.raffle?
    end

    def awards_of(user)
      user ? giveaway.awards.where(user_id: user.id).includes(:item).order(:id).to_a : []
    end
  end
end
