# Fork-only: game key giveaways, see Giveaway.
#
# LOCK ORDER. Every transaction that hands out, moves or takes back a prize locks
# rows in this order and skips the steps it does not need. A new kind of lock has
# to fit in, or two requests will wait for each other forever.
#
# 1. users FOR KEY SHARE (.lock_users): everybody whose id the transaction is going
#    to write, also in the log. An account can't be deleted in the middle: that
#    would wait for the giveaway it created. Nobody else waits.
# 2. The giveaway:
#    - FOR SHARE when a member acts (MemberAction). This doesn't make members wait
#      for each other, only for the changes below, and what they read stays true
#      until they are done: status, dates, tiers, prizes;
#    - FOR UPDATE for changes to its prizes or awards as a whole: key import,
#      joining two prizes, deleting a prize or the giveaway, removing or merging
#      an account, publishing, the draw of a raffle, and for everything an admin does with a
#      member's prize (.exclusively). No member is in the middle of something then.
#      A plain UPDATE of the giveaway (saving the form, cancelling) waits for
#      members just the same;
#    - FOR KEY SHARE for a change of one prize or one key. Such a change writes
#      the log at the end, and that needs the giveaway row.
# 3. The member's participation FOR UPDATE: one request of a member at a time.
# 4. Advisory lock on the cards of the whole pool (Pool::MemberAction#lock_cards), when
#    the giveaway keeps cards for whoever is choosing: drawing, rerolling and taking go
#    one after another, or two members could hold the same last key. Stock and holds
#    are read only after it. Never before step 3, because whoever has this lock would
#    then wait for a member who waits for it. An admin who holds the giveaway FOR
#    UPDATE doesn't need it.
# 5. Advisory locks on what a member has in common with their other accounts
#    (Signals#lock!), sorted, when a member takes a prize. Nobody waits for them
#    while holding a prize or a key, and whoever holds the giveaway FOR UPDATE does
#    not need them: no member is taking anything then.
# 6. Prizes by id, then awards, then units.
# 7. Whose credits change (Giveaways::Credits): users again, by id, this time FOR NO KEY
#    UPDATE, then the credits. Always the last step, so whoever holds this lock waits
#    for nobody. It goes well with the FOR KEY SHARE of step 1, which doesn't stand in
#    the way of another transaction either. One member may pay in two giveaways, and
#    Credit.add_to and .remove_from (badges, admins) take the same lock.
#
# Sightings are written before all this, in a transaction of their own. Raffle::Draw
# learns who wins, and who is a second account, only after step 2, so it locks these
# accounts with NOWAIT: whoever never waits can't be waited for in a circle.
#
# After waiting for a lock read again whatever the decision depends on.
module Giveaways
  # "Rerolls a day" are counted by the community's calendar.
  TIME_ZONE = Articles::TopArticles::DigestSchedule::TIME_ZONE

  def self.lock_users(*users)
    User.lock("FOR KEY SHARE").where(id: users.compact.map(&:id)).order(:id).load
  end

  # For whoever manages a giveaway and changes who has or may get its prizes: one
  # such change at a time, and no member is in the middle of taking a prize or
  # looking at a key. Yields the giveaway read under the lock; read everything else
  # inside the block too.
  #
  # @param users [Array<User>] everybody whose id is going to be written
  def self.exclusively(giveaway, *users)
    Giveaway.uncached do
      Giveaway.transaction(requires_new: true) do
        lock_users(*users)
        yield Giveaway.lock.find(giveaway.id)
      end
    end
  end
end
