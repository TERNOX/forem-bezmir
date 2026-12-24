module Giveaways
  # Makes one prize out of two that are the same game (see SameGames): moves every
  # key or copy, whatever its state, with the awards, and removes the empty prize.
  class JoinItems
    # @return [GiveawayItem, nil] the prize that stays; nil when the two are not
    #   (or no longer) the same game, or when a member already has both
    def self.call(giveaway:, keep_id:, extra_id:, actor:)
      # No key arrives and no member takes a game in between, see Giveaways.
      Giveaway.transaction do
        Giveaways.lock_users(actor)
        giveaway.lock!
        pair = SameGames.pairs(giveaway.items.includes(:game).to_a)
          .detect { |found| [found.keep.id, found.extra.id] == [keep_id.to_i, extra_id.to_i] }
        next unless pair&.joinable?

        keep, extra = pair.to_a
        next if taken_by_one_member?(keep, extra)

        [keep, extra].sort_by(&:id).each(&:lock!)
        extra.awards.update_all(giveaway_item_id: keep.id, updated_at: Time.current)
        moved = extra.units.update_all(giveaway_item_id: keep.id, updated_at: Time.current)
        fill_gaps(keep, extra)
        extra.reload.destroy!
        Log.call("items_joined", giveaway: giveaway, item: keep, actor: actor, joined: extra.title, moved: moved)
        keep
      end
    end

    # A member can't have two awards for one prize.
    def self.taken_by_one_member?(keep, extra)
      owners = keep.awards.current.where.not(user_id: nil).select(:user_id)
      extra.awards.current.exists?(user_id: owners)
    end
    private_class_method :taken_by_one_member?

    # What the prize that stays did not have.
    def self.fill_gaps(keep, extra)
      %i[steam_app_id game_id store_url winner_prompt].each do |name|
        keep[name] = keep[name].presence || extra[name]
      end
      keep.note = [keep.note, extra.note].compact_blank.uniq.join(" · ").first(140).presence
      keep.save!
    end
    private_class_method :fill_gaps
  end
end
