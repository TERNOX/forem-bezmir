module Giveaways
  # Two accounts of one person become one: what the account that goes away has in
  # giveaways moves to the one that stays, together with a ban and the devices it was
  # seen with. Where both have a prize of the same giveaway no prize moves, or the
  # member would have more than allowed; UserRemoval then deals with the rest.
  #
  # Never raises: the content of the account has already been moved by now, so
  # stopping halfway would only make it worse.
  class UserMerge
    def self.call(...)
      new(...).call
    end

    def initialize(keep_user:, delete_user:, actor: nil)
      @keep = keep_user
      @removed = delete_user
      @actor = actor
    end

    def call
      guarded { move_created_giveaways }
      guarded { move_ban }
      guarded { Sightings.move(from: removed, to: keep) }
      giveaway_ids = [GiveawayParticipation, GiveawayAward].flat_map do |model|
        model.where(user_id: removed.id).distinct.pluck(:giveaway_id)
      end
      giveaway_ids.uniq.each { |id| guarded { merge(id) } }
    end

    private

    attr_reader :keep, :removed, :actor

    def guarded(&block)
      Giveaway.transaction(requires_new: true, &block)
    rescue StandardError => e
      Rails.logger.error("Giveaways::UserMerge: user #{removed.id} into #{keep.id}: #{e.class}")
      Honeybadger.notify(e)
    end

    def move_created_giveaways
      lock_users
      Giveaway.where(created_by_id: removed.id).update_all(created_by_id: keep.id, updated_at: Time.current)
    end

    # Joining accounts must not be a way out of a ban.
    def move_ban
      lock_users
      return if GiveawayBan.exists?(user_id: keep.id)

      GiveawayBan.where(user_id: removed.id).update_all(user_id: keep.id)
    end

    def merge(giveaway_id)
      lock_users
      giveaway = Giveaway.lock.find(giveaway_id)
      merge_participations(giveaway)
      merge_awards(giveaway)
    end

    def lock_users
      Giveaways.lock_users(keep, removed, actor)
    end

    def merge_participations(giveaway)
      from = giveaway.participations.find_by(user_id: removed.id)
      return unless from

      to = giveaway.participations.find_by(user_id: keep.id)
      return from.update!(user_id: keep.id) unless to

      # A block and an entry must not get lost with the account.
      to.entered_at ||= from.entered_at
      if from.blocked? && !to.blocked?
        to.assign_attributes(from.slice(:blocked_at, :blocked_reason, :blocked_by_id))
      end
      to.save!
    end

    def merge_awards(giveaway)
      awards = giveaway.awards.where(user_id: removed.id)
      return if awards.none?

      label = Log.label(keep)
      moved = [awards, giveaway.awards.where(user_id: keep.id)].any? { |own| own.current.none? }
      if moved
        award_ids = awards.ids
        awards.update_all(user_id: keep.id, recipient_label: label, updated_at: Time.current)
      else
        awards.update_all(recipient_label: "#{Log.label(removed)} (merged into #{label})", updated_at: Time.current)
      end
      Log.call("user_merged", giveaway: giveaway, user: keep, actor: actor, from: Log.label(removed), moved: moved)
      Credits.move(award_ids, from: removed, to: keep) if moved
    end
  end
end
