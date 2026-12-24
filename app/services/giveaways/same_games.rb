module Giveaways
  # Finds one game that became two prizes of a giveaway, for example once added
  # by title and once by a Steam link. A member could be shown both and take both.
  module SameGames
    # `keep` stays when the two are joined, `extra` is the other one.
    Pair = Struct.new(:keep, :extra) do
      # Keys and copies sent by hand, or keys for different stores, don't mix.
      def joinable?
        keep.delivery == extra.delivery && keep.platform == extra.platform
      end
    end

    module_function

    # Switched off prizes don't count: members never see them.
    #
    # @param items [Enumerable<GiveawayItem>] all prizes of one giveaway, in order
    # @return [Array<Pair>]
    def pairs(items)
      # The one with a picture stays.
      with_picture, without = items.select(&:active?).partition(&:image_url)
      (with_picture + without).each_with_object([[], []]) do |item, (first_ones, found)|
        keep = first_ones.detect { |other| same?(other, item) }
        keep ? found << Pair.new(keep, item) : first_ones << item
      end.last
    end

    def same?(one, other)
      # Two different Steam numbers are two games, even with one title ("Prey").
      return one.steam_app_id == other.steam_app_id if one.steam_app_id && other.steam_app_id
      return true if one.game_id && one.game_id == other.game_id

      key = TitleKey.call(one.title)
      key.present? && key == TitleKey.call(other.title)
    end
  end
end
