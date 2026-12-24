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
      "key_revealed_by_admin" => "Key looked at", "keys_exported" => "Unused keys downloaded",
      "offer_drawn" => "Cards shown", "award_created" => "Got a prize", "key_revealed" => "Member opened the prize",
      "winner_email_sent" => "Member was emailed", "winner_email_requested" => "Asked to email the member again",
      "winner_email_failed" => "The email to the member could not be sent",
      "fulfilment_request_failed" => "The email “please send the gift” could not be sent",
      "review_request_failed" => "The email “please check held prizes” could not be sent",
      "raffle_summary_failed" => "The email about the end of the raffle could not be sent",
      "fulfilment_requested" => "Email: please send the gift", "gift_sent" => "Marked as sent",
      "gift_text_seen_by_admin" => "Text of a gift looked at", "award_revoked" => "Prize taken back",
      "award_held" => "Prize held for a check", "review_requested" => "Email: please check held prizes",
      "award_approved" => "Approved after a check", "award_rejected" => "Rejected after a check",
      "credits_spent" => "Paid with credits", "credits_refunded" => "Credits given back",
      "claim_blocked" => "Refused: looks like a second account",
      "raffle_entered" => "Entered the raffle", "raffle_left" => "Left the raffle", "raffle_drawn" => "Winners drawn",
      "raffle_summary_sent" => "Email: how the raffle ended",
      "member_banned" => "Banned from all giveaways", "member_unbanned" => "Ban lifted",
      "user_removed" => "Account deleted", "user_merged" => "Accounts joined"
    }.freeze
    AWARD_SOURCES = { "pick" => "took it", "draw" => "won the draw", "grant" => "given directly" }.freeze
    AWARD_STYLES = {
      "held" => "c-indicator--warning", "pending" => "c-indicator--danger", "delivered" => "c-indicator--success",
      "revoked" => ""
    }.freeze
    SITE_REASONS = {
      "giveaway_cancelled" => "the giveaway was cancelled", "account_removed" => "the account was deleted",
      "not_approved" => "a moderator did not approve it"
    }.freeze
    # What two accounts have in common, see Giveaways::Signals::KINDS.
    SAME = {
      "device" => ["same device", "Same device: both accounts were used in one browser."],
      "email" => ["same mailbox", "Same mailbox: their addresses differ only in dots, capital letters or a “+tag”."],
      "ip" => ["same internet address",
               "Same internet address. This proves little: a family or a mobile network shares one."]
    }.freeze
    MARKS = {
      "new_account" => "new account", "no_activity" => "no posts, comments or reactions",
      "joined_after_publish" => "registered after the giveaway was published"
    }.freeze
    DUPLICATE_POLICIES = [
      ["Hold the prize until somebody checks it", "hold"],
      ["Give the prize, only mark it in the list", "log"],
      ["Refuse at once", "block"],
    ].freeze
    DUPLICATE_POLICY_HINT = "It looks like one person when two accounts used the same browser or have the same " \
                            "mailbox, and one of them already has a prize. Hold is the safest: a couple with " \
                            "one computer waits a little instead of being refused. Refused tries are in the " \
                            "log. The first account never notices anything.".freeze
    # For the settings, which are about both kinds.
    DUPLICATE_POLICY_IN_RAFFLES = "In a raffle, hold means that a win of such an account is checked first, and " \
                                  "refuse that only the account that entered first is in the draw.".freeze
    # The draw refuses nobody openly: it passes over a second account.
    RAFFLE_DUPLICATE_POLICIES = [
      ["Hold the win until somebody checks it", "hold"],
      ["Give the prize, only mark it in the list", "log"],
      ["One chance per person: only the account that entered first is in the draw", "block"],
    ].freeze
    RAFFLE_DUPLICATE_POLICY_HINT = "It looks like one person when two accounts used the same browser or have the " \
                                   "same mailbox. Both may enter, and that would give one person more chances to " \
                                   "win. Hold is the safest: when one of them wins, you compare the accounts and " \
                                   "decide. With one chance per person nobody has to check anything, but a couple " \
                                   "with one computer has one chance too. The log says who was left out.".freeze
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

    def giveaway_award_state(award)
      case award.status
      when "held" then "Being checked"
      when "pending" then "To send"
      when "revoked" then "Taken back"
      else award.item.manual? ? "Sent" : "Key given"
      end
    end

    def giveaway_award_badge(award)
      tag.span(giveaway_award_state(award), class: "c-indicator #{AWARD_STYLES[award.status]}")
    end

    # One sentence about what has happened to the prize so far.
    def giveaway_award_news(award)
      case award.status
      when "held"
        "Waiting for #{time_ago_in_words(award.created_at)}. The key is set aside, the member can't see it."
      when "pending" then "Waiting for #{time_ago_in_words(award.created_at)}. Somebody has to send it by hand."
      when "revoked" then giveaway_revoked_news(award)
      else award.item.manual? ? giveaway_sent_news(award) : giveaway_key_news(award)
      end
    end

    # "250 credits, given back"; nil for a free prize.
    #
    # @param returned [Set<Integer>] see Giveaways::Credits.returned_ids
    def giveaway_price(award, returned)
      return if award.paid_credits.zero?

      price = pluralize(award.paid_credits, "credit")
      returned.include?(award.id) ? "#{price}, given back" : price
    end

    def giveaway_revoke_reason(award)
      SITE_REASONS.fetch(award.revoke_reason, award.revoke_reason)
    end

    # Short words for the list: what about the member is worth a look.
    def giveaway_marks(award)
      matches = Array(award.signals["matches"])
      marks = Giveaways::Signals::STRONG.filter_map do |kind|
        same = matches.select { |match| match["by"].include?(kind) }
        next if same.empty?

        "#{SAME[kind].first} as #{same.any? { |match| match['award_id'] } ? 'another winner' : 'another participant'}"
      end
      if (count = award.signals["same_ip"])
        marks << "#{SAME['ip'].first} as #{pluralize(count, 'other participant')}"
      end
      marks + MARKS.slice(*award.signals.keys).values
    end

    # Whom an entrant of a raffle looks like, see Giveaways::Raffle::Marks. Accounts
    # deleted since are left out.
    #
    # @param others [Hash{Integer => Array<String>}, nil]
    # @return [Array<String>] "same device as @olenka"
    def giveaway_entry_marks(others, accounts)
      others.to_h.filter_map do |user_id, kinds|
        same = (Giveaways::Signals::KINDS & kinds).map { |kind| SAME[kind].first }.to_sentence
        "#{same} as @#{accounts[user_id].username}" if accounts[user_id]
      end
    end

    # Under the state of a raffle: what happened, or will, with the draw.
    #
    # @param left [Integer] prizes that can be won
    # @param can_win [Integer] entrants without a prize
    def giveaway_draw_news(giveaway, left:, can_win:)
      case giveaway.phase
      when :upcoming, :open
        news = "The site draws the winners on #{giveaway_time(giveaway.closes_at)} (Kyiv time)."
        news += " There is nothing to win now: add prizes before that." if left.zero?
        news
      when :drawing
        if ::Settings::Giveaways.enabled
          "Entries are closed. The site draws the winners within a few minutes."
        else
          "Entries are closed. The site draws the winners when giveaways are switched on again."
        end
      when :drawn
        news = "The winners were drawn on #{giveaway_time(giveaway.drawn_at)}."
        left.positive? ? "#{news} #{giveaway_left_prizes_news(left, can_win)}" : news
      end
    end

    # "line 3", "lines 2–40, 43"
    def giveaway_line_numbers(numbers)
      numbers = numbers.uniq.sort
      ranges = numbers.slice_when { |one, other| other != one + 1 }.map do |run|
        run.size > 2 ? "#{run.first}–#{run.last}" : run.join(", ")
      end
      "#{'line'.pluralize(numbers.size)} #{ranges.join(', ')}"
    end

    # For the filter of the log.
    def giveaway_event_choices
      GiveawayEvent::ACTIONS.map { |action| [EVENT_LABELS.fetch(action) { action.humanize }, action] }.sort
    end

    # "keys: 9, duplicates: 1". Titles have columns of their own.
    def giveaway_event_details(event)
      details = event.data.except("giveaway_title", "item_title", "unit_id").reject do |_, value|
        value.to_s.in?(["", "0"])
      end
      details.map do |name, value|
        value = "…#{value}" if name == "ending"
        value = SITE_REASONS.fetch(value, value) if name == "reason"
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

    private

    def giveaway_left_prizes_news(left, can_win)
      later = "To let more members in, set a later draw time in the settings."
      return "#{pluralize(left, 'prize')} left, but every entrant has had one. #{later}" if can_win.zero?

      "#{pluralize(left, 'prize')} left. You can draw again among the #{pluralize(can_win, 'entrant')} " \
        "who had no prize here. #{later}"
    end

    def giveaway_revoked_news(award)
      news = "Taken back on #{giveaway_time(award.revoked_at)}"
      news += " by @#{award.revoked_by.username}" if award.revoked_by
      reason = giveaway_revoke_reason(award)
      reason.present? ? "#{news}: #{reason}" : "#{news}."
    end

    def giveaway_sent_news(award)
      news = "Sent on #{giveaway_time(award.delivered_at)}"
      news += " by @#{award.fulfilled_by.username}" if award.fulfilled_by
      award.revealed_at ? "#{news}. The member opened the message." : "#{news}."
    end

    def giveaway_key_news(award)
      if award.revealed_at
        "The member opened the key on #{giveaway_time(award.revealed_at)}."
      elsif award.delivery_emailed_at
        "Emailed on #{giveaway_time(award.delivery_emailed_at)}, not opened on the site yet."
      else
        "Not emailed and not opened yet."
      end
    end
  end
end
