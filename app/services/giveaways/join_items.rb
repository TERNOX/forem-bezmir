module Giveaways
  # Makes one prize out of two that are the same game (see SameGames): moves every
  # key or copy, whatever its state, and removes the empty prize.
  class JoinItems
    # @return [GiveawayItem, nil] the prize that stays; nil when the two are not
    #   (or no longer) the same game
    def self.call(giveaway:, keep_id:, extra_id:, actor:)
      # The key import takes the same lock, so no key arrives in between.
      giveaway.with_lock do
        pair = SameGames.pairs(giveaway.items.includes(:game).to_a)
          .detect { |found| [found.keep.id, found.extra.id] == [keep_id.to_i, extra_id.to_i] }
        next unless pair&.joinable?

        keep, extra = pair.to_a
        [keep, extra].sort_by(&:id).each(&:lock!)
        moved = extra.units.update_all(giveaway_item_id: keep.id, updated_at: Time.current)
        fill_gaps(keep, extra)
        extra.reload.destroy!
        Log.call("items_joined", giveaway: giveaway, item: keep, actor: actor, joined: extra.title, moved: moved)
        keep
      end
    end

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
