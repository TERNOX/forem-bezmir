module Admin
  # Fork-only: prizes of a giveaway: games filled by pasting keys, and prizes
  # sent by hand (cards, Steam gifts).
  class GiveawayItemsController < Admin::GiveawaysBaseController
    before_action :set_giveaway
    before_action :set_item, only: %i[edit update destroy]

    def edit; end

    # A prize sent by hand; games with keys come from #import.
    def create
      item = @giveaway.items.new(item_params.merge(delivery: "manual", platform: "other"))
      item.position = @giveaway.items.maximum(:position).to_i + 1
      errors = save_with_copies(item, required: true)
      return respond_invalid(errors, admin_giveaway_path(@giveaway)) if errors.any?

      respond_saved(admin_giveaway_path(@giveaway), "“#{item.title}” added.")
    end

    def update
      @item.assign_attributes(item_params)
      errors = save_with_copies(@item)
      return respond_invalid(errors, edit_admin_giveaway_giveaway_item_path(@giveaway, @item)) if errors.any?

      respond_saved(admin_giveaway_path(@giveaway), "“#{@item.title}” saved.")
    end

    def destroy
      GiveawayItem.transaction do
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
      return respond_invalid(["No new keys.", *result.problems], admin_giveaway_path(@giveaway)) if result.games.empty?

      respond_saved(admin_giveaway_path(@giveaway), import_notice(result))
    end

    private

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
        item.save!
        changed = changed_names(item)
        log("giveaway_settings_changed", item: item, changed: changed) if existing && changed.any?
        item.add_manual_units!(count, created_by: current_user) if item.manual? && count.positive?
      end
      []
    end

    # The parameter with the keys is named secret_* so that logs filter it.
    def importer
      input = params.require(:giveaway_import).permit(:secret_lines, :platform)
      platform = input[:platform].presence_in(GiveawayItem::PLATFORMS) || "steam"
      Giveaways::KeyImporter.new(giveaway: @giveaway, text: input[:secret_lines], actor: current_user,
                                 platform: platform)
    end

    def import_notice(result)
      notice = "Added #{helpers.pluralize(result.keys_count, 'key')} for " \
               "#{helpers.pluralize(result.games.size, 'game')}."
      skipped = result.problems
      return notice if skipped.empty?

      more = " And #{skipped.size - 5} more." if skipped.size > 5
      "#{notice} Skipped: #{skipped.first(5).join('; ')}.#{more}"
    end
  end
end
