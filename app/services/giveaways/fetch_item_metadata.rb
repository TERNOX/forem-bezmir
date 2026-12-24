module Giveaways
  # Finds the picture of a prize, and its title when it was given as a Steam
  # link. Called by FetchItemMetadataWorker for prizes that are "pending".
  #
  # - Steam link: the store page of that game.
  # - Title only: our own game catalog, IGDB, then Steam's search. Taken only when
  #   exactly one game has the same title: a wrong picture is worse than none.
  #
  # A title typed by hand and an uploaded picture are never replaced.
  class FetchItemMetadata
    Found = Struct.new(:steam_app_id, :game, :picture, keyword_init: true)

    def self.call(...)
      new(...).call
    end

    def initialize(item, steam: Steam::Store.new)
      @item = item
      @steam = steam
    end

    # @raise [Steam::Store::Unavailable] when it is worth trying again later
    def call
      return unless item.looking_for_metadata?

      asked_id = item.steam_app_id
      app = steam.app(asked_id) if asked_id
      save_title(app.title) if app && item.placeholder_title?
      # save_title reloads the prize: Steam's answer may be about its old number.
      return if item.steam_app_id != asked_id

      asked = subject
      found = app ? from_steam(app) : by_title
      item.with_lock { save(found) if item.looking_for_metadata? && subject == asked }
    ensure
      found&.picture&.close!
    end

    private

    attr_reader :item, :steam

    # When it changes during the search, the change has queued a new job.
    def subject
      [item.steam_app_id, item.title]
    end

    # At once, so that the title is there even if the picture can't be downloaded.
    # The condition keeps a title that was typed in the meantime. updated_at stays:
    # the worker reads it as "changed by a person after the job was queued".
    def save_title(title)
      GiveawayItem.where(id: item.id, title: item.title).update_all(title: title.first(255))
      item.reload
    end

    def save(found)
      return item.update!(metadata_status: "skipped") if item.image.present?
      return item.update!(metadata_status: "failed") unless found&.picture || found&.game

      item.assign_attributes(game: found.game, image: found.picture, metadata_status: "ok",
                             steam_app_id: item.steam_app_id || found.steam_app_id)
      # Not an image after all.
      item.save || item.reload.update!(metadata_status: "failed")
    end

    def from_steam(app)
      picture = steam.download_image(app.image_url) if item.image.blank?
      # Only for prizes activated on Steam: the number also makes the store link.
      Found.new(picture: picture, steam_app_id: (app.id if item.platform == "steam"))
    end

    def by_title
      return if item.placeholder_title?

      game = catalog_game || igdb_game
      return Found.new(game: game) if game
      return if item.steam_app_id

      match = only_match(steam.search(item.title), &:title)
      app = steam.app(match.id) if match
      from_steam(app) if app
    end

    def catalog_game
      id, = only_match(Game.pluck(:id, :title), &:last)
      game = Game.find_by(id: id) if id
      game if game&.artwork_url
    end

    def igdb_game
      return unless Igdb::Client.configured?

      result = only_match(Igdb::Client.new.search(item.title), &:title)
      Games::ImportFromIgdb.call(result) if result&.artwork_image_id || result&.cover_image_id
    rescue Igdb::Client::Error => e
      Rails.logger.warn("Giveaways::FetchItemMetadata: #{e.message}")
      nil
    end

    def only_match(candidates)
      key = TitleKey.call(item.title)
      matches = candidates.select { |candidate| key && TitleKey.call(yield(candidate)) == key }
      matches.first if matches.one?
    end
  end
end
