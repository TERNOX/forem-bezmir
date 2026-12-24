module Admin
  # Fork-only: prizes of a giveaway: games filled by pasting keys, and prizes
  # sent by hand (cards, Steam gifts).
  class GiveawayItemsController < Admin::GiveawaysBaseController
    before_action :set_giveaway
    before_action :set_item, only: %i[edit update destroy]

    def edit; end

    # A prize sent by hand; games with keys come from #import.
    def create
      item = @giveaway.items.new(item_params)
      item.assign_attributes(delivery: "manual", platform: "other", metadata_status: "skipped")
      item.position = @giveaway.items.maximum(:position).to_i + 1
      errors = save_with_copies(item, required: true)
      return respond_invalid(errors, admin_giveaway_path(@giveaway)) if errors.any?

      respond_saved(admin_giveaway_path(@giveaway), "“#{item.title}” added.")
    end

    def update
      @item.assign_attributes(item_params)
      @item.plan_metadata_lookup
      errors = save_with_copies(@item)
      return respond_invalid(errors, edit_admin_giveaway_giveaway_item_path(@giveaway, @item)) if errors.any?

      queue_lookups
      respond_saved(admin_giveaway_path(@giveaway), "“#{@item.title}” saved.")
    end

    def destroy
      GiveawayItem.transaction do
        Giveaways.lock_users(current_user)
        @giveaway.lock!
        log("item_deleted", item: @item, units: @item.units.count)
        @item.destroy!
      end
      redirect_to admin_giveaway_path(@giveaway),
                  flash: { success: "“#{@item.title}” is deleted with its unused keys." }
    end

    # What a paste would do, as an HTML fragment without any key in it.
    def preview_import
      @result = importer.preview
      return respond_invalid([@result.error_message], admin_giveaway_path(@giveaway)) if @result.error

      render json: { html: render_to_string(partial: "admin/giveaway_items/import_preview", formats: [:html]) }
    end

    def import
      result = importer.import
      return respond_invalid([result.error_message], admin_giveaway_path(@giveaway)) if result.error
      if result.games.empty?
        return respond_invalid(["No new keys.", *left_out(result)], admin_giveaway_path(@giveaway))
      end

      queue_lookups
      respond_saved(admin_giveaway_path(@giveaway), import_notice(result))
    end

    # Looks again for the picture of one prize (params[:id]) or of all that failed.
    def find_pictures
      items = @giveaway.items.where(image: nil, game_id: nil)
      items = params[:id] ? items.where(id: params[:id]) : items.where(metadata_status: "failed")
      items.update_all(metadata_status: "pending", updated_at: Time.current)
      queue_lookups
      redirect_to admin_giveaway_path(@giveaway)
    end

    # One game that became two prizes, see Giveaways::SameGames.
    def join
      item = Giveaways::JoinItems.call(giveaway: @giveaway, keep_id: params[:keep_id], extra_id: params[:extra_id],
                                       actor: current_user)
      flash = if item
                queue_lookups
                { success: "Joined into “#{item.title}”." }
              else
                { danger: "These two can't be joined: the list has changed, or somebody already has both." }
              end
      redirect_to admin_giveaway_path(@giveaway), flash: flash
    end

    private

    def queue_lookups
      Giveaways::FetchItemMetadataWorker.queue_for(@giveaway)
    end

    def set_item
      @item = @giveaway.items.find(params[:id])
    end

    def item_params
      params.require(:giveaway_item).permit(:title, :note, :winner_prompt, :image, :remove_image, :active, :platform,
                                            :store_url, :steam_app_id)
    end

    # @return [Array<String>] errors
    def save_with_copies(item, required: false)
      copies = params[:giveaway_item][:copies].to_s.strip
      count = Integer(copies.presence || 0, exception: false)
      if count.nil? || count.negative? || count > GiveawayItem::MAX_MANUAL_UNITS || (required && count.zero?)
        return ["Copies must be a number from 1 to #{GiveawayItem::MAX_MANUAL_UNITS}."]
      end

      return item.errors.full_messages unless item.valid?

      existing = item.persisted?
      GiveawayItem.transaction do
        # Before the prize itself: the order of locks in Giveaways.
        @giveaway.lock!("FOR KEY SHARE")
        item.save!
        changed = changed_names(item)
        log("giveaway_settings_changed", item: item, changed: changed) if existing && changed.any?
        item.add_manual_units!(count, created_by: current_user) if item.manual? && count.positive?
      end
      []
    end

    # The parameter with the keys is named secret_* so that logs filter it.
    def importer
      input = params.require(:giveaway_import).permit(:secret_lines, :platform, :doubtful)
      platform = input[:platform].presence_in(GiveawayItem::PLATFORMS) || "steam"
      Giveaways::KeyImporter.new(giveaway: @giveaway, text: input[:secret_lines], actor: current_user,
                                 platform: platform, doubtful: input[:doubtful])
    end

    # What was not added. The doubtful cells themselves were in the preview.
    def left_out(result)
      count = result.left_out.size
      cells = ["#{helpers.pluralize(count, 'cell')} that didn't look like a key"] if count.positive?
      [*cells, *result.problems]
    end

    def import_notice(result)
      notice = "Added #{helpers.pluralize(result.keys_count, 'key')} for " \
               "#{helpers.pluralize(result.games.size, 'game')}."
      skipped = left_out(result)
      return notice if skipped.empty?

      more = " And #{skipped.size - 5} more." if skipped.size > 5
      "#{notice} Skipped: #{skipped.first(5).join('; ')}.#{more}"
    end
  end
end
