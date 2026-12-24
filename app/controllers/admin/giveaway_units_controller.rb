module Admin
  # Fork-only: keys (and hand-sent copies) of one giveaway. Lists are masked. A
  # key leaves the server only through #reveal and #export, and both are logged
  # before they answer.
  class GiveawayUnitsController < Admin::GiveawaysBaseController
    PER_PAGE = 100
    UNREADABLE = "This key can't be read any more: the site's secret (SECRET_KEY_BASE) has changed " \
                 "since it was stored.".freeze

    before_action :set_giveaway
    before_action :set_unit, only: %i[destroy reveal void]

    def index
      @item = @giveaway.items.find(params[:item_id]) if params[:item_id].present?
      units = @item ? @item.units : @giveaway.units
      @status = params[:status].presence_in(GiveawayUnit::STATUSES)
      units = units.where(status: @status) if @status
      @units = units.includes(:item).order(:giveaway_item_id, :id).page(params[:page]).per(PER_PAGE)
    end

    def reveal
      code = @unit.code
      return render json: { errors: ["This copy has no key."] }, status: :unprocessable_entity unless code

      log_unit("key_revealed_by_admin")
      render json: { code: code }
    rescue Giveaways::Cipher::UnreadableError
      render json: { errors: [UNREADABLE] }, status: :unprocessable_entity
    end

    # Takes a key out of the giveaway (used elsewhere, broken) but keeps its line.
    def void
      # In one statement, so that a key being given right now is not touched.
      voided = GiveawayUnit.available.where(id: @unit.id)
        .update_all(status: "void", void_reason: params[:void_reason].to_s.strip.first(200).presence,
                    updated_at: Time.current)
      return back_to_keys(danger: "Only an unused key can be put aside.") if voided.zero?

      log_unit("unit_voided")
      back_to_keys(success: "Put aside: it will not be given to anybody.")
    end

    def destroy
      GiveawayUnit.transaction do
        # Before the key itself: the order of locks in Giveaways.
        @giveaway.lock!("FOR KEY SHARE")
        @unit.lock!
        @unit.destroy!
        log_unit("unit_deleted")
      end
      back_to_keys(success: "Deleted.")
    end

    # Unused keys as CSV.
    def export
      units = @giveaway.units.available.where.not(encrypted_code: nil).includes(:item).order(:giveaway_item_id, :id)
      csv = keys_csv(units)
      log("keys_exported", keys: units.size)
      send_data csv, filename: "#{@giveaway.slug}-unused-keys-#{Date.current}.csv", type: "text/csv; charset=utf-8"
      set_no_cache_header
    rescue Giveaways::Cipher::UnreadableError
      back_to_keys(danger: UNREADABLE)
    end

    private

    def set_unit
      @unit = @giveaway.units.find(params[:id])
    end

    def back_to_keys(message)
      redirect_to admin_giveaway_giveaway_units_path(@giveaway, item_id: params[:item_id].presence,
                                                                status: params[:status].presence,
                                                                page: params[:page].presence), flash: message
    end

    def log_unit(action)
      log(action, item: @unit.item, unit_id: @unit.id, ending: @unit.code_hint)
    end

    def keys_csv(units)
      require "csv"
      CSV.generate do |csv|
        csv << ["Game", "Platform", "Steam app", "Key"]
        units.each do |unit|
          item = unit.item
          csv << [spreadsheet_text(item.title), item.platform, item.steam_app_id, spreadsheet_text(unit.code)]
        end
      end
    end

    # A title or a key starting with one of these would run as a formula in a
    # spreadsheet. Keys normally start with a letter or a digit and stay as they are.
    def spreadsheet_text(text)
      text.start_with?("=", "+", "-", "@") ? "'#{text}" : text
    end
  end
end
