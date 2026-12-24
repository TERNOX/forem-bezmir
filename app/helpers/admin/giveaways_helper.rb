module Admin
  # Fork-only: giveaway admin pages (English only).
  module GiveawaysHelper
    PHASES = {
      draft: ["Draft", ""], upcoming: ["Opens later", "c-indicator--warning"],
      open: ["Open", "c-indicator--success"], exhausted: ["No prizes left", "c-indicator--warning"],
      closed: ["Closed", "c-indicator--danger"],
      drawing: ["Waiting for the draw", "c-indicator--warning"], drawn: ["Winners drawn", "c-indicator--info"],
      cancelled: ["Cancelled", "c-indicator--danger"]
    }.freeze
    KIND_LABELS = { "pool" => "Pool", "raffle" => "Raffle" }.freeze
    PLATFORM_LABELS = {
      "steam" => "Steam", "gog" => "GOG", "epic" => "Epic Games", "xbox" => "Xbox", "playstation" => "PlayStation",
      "switch" => "Nintendo Switch", "other" => "Other"
    }.freeze
    EVENT_LABELS = {
      "giveaway_settings_changed" => "Settings changed", "keys_imported" => "Keys added",
      "prizes_added" => "Copies to send by hand added", "item_deleted" => "Prize deleted",
      "items_joined" => "Two prizes joined",
      "unit_voided" => "Key put aside", "unit_deleted" => "Key deleted",
      "key_revealed_by_admin" => "Key looked at", "keys_exported" => "Unused keys downloaded"
    }.freeze
    DUPLICATE_POLICIES = [
      ["Hold the prize until somebody checks", "hold"],
      ["Give the prize, only mark it in the list", "log"],
      ["Refuse", "block"],
    ].freeze
    CREATOR_ROLES = {
      "super_moderator" => "Super moderators", "tag_moderator" => "Tag moderators", "trusted" => "Trusted members"
    }.freeze

    def giveaway_phase_badge(giveaway, in_stock:)
      label, style = PHASES.fetch(giveaway.phase(in_stock: in_stock))
      tag.span(label, class: "c-indicator #{style}")
    end

    # A labelled input with one line of help above it.
    def giveaway_field(form, name, label, hint = nil, &block)
      tag.div(class: "crayons-field") do
        safe_join([form.label(name, label, class: "crayons-field__label"),
                   (tag.p(hint, class: "crayons-field__description") if hint), capture(&block)].compact)
      end
    end

    def giveaway_checkbox(form, name, label, hint = nil, **options)
      tag.label(class: "crayons-field crayons-field--checkbox") do
        text = [tag.div(label, class: "crayons-field__label"),
                (tag.p(hint, class: "crayons-field__description") if hint)]
        form.check_box(name, { class: "crayons-checkbox", **options }) + tag.div(safe_join(text.compact))
      end
    end

    def giveaway_time(time)
      time ? l(time, format: "%-d %b %Y, %H:%M") : "—"
    end

    def giveaway_event_label(event)
      EVENT_LABELS.fetch(event.action) { event.action.humanize }
    end

    # "keys: 9, duplicates: 1". Titles have columns of their own.
    def giveaway_event_details(event)
      details = event.data.except("giveaway_title", "item_title", "unit_id").reject do |_, value|
        value.to_s.in?(["", "0"])
      end
      details.map do |name, value|
        value = "…#{value}" if name == "ending"
        value = value.map { |attribute| attribute.humanize(capitalize: false) }.join(", ") if value.is_a?(Array)
        "#{name.humanize.downcase}: #{value}"
      end.join(" · ")
    end

    # ?pictures=missing on the giveaway page.
    def giveaway_shown_prizes(items)
      params[:pictures] == "missing" ? items.reject(&:image_url) : items
    end

    def giveaway_prize_stock(counts)
      parts = ["#{counts.available + counts.paused} left"]
      parts << "#{counts.assigned} given" if counts.assigned.positive?
      parts << "#{counts.void} put aside" if counts.void.positive?
      parts.join(" · ")
    end
  end
end
