# Fork-only: the member's side of giveaways.
module GiveawaysHelper
  # "31 December, 20:00" by Kyiv time, like every hour in giveaways.
  def giveaway_date(time)
    time = time.in_time_zone(Giveaways::TIME_ZONE)
    # In uk the form for a date ("грудня") is only in month_names_with_day.
    month = I18n.t("date.month_names_with_day", default: :"date.month_names")[time.month]
    l(time, format: t("views.giveaways.show.date_format").gsub("%B", month))
  end

  def giveaway_meta_description(giveaway)
    strip_tags(giveaway.description_html.to_s).squish.truncate(200).presence ||
      t("views.giveaways.show.meta_description_#{giveaway.kind}", title: giveaway.title)
  end

  # The banner, or the site's own picture, with a full address.
  def giveaway_social_image(giveaway)
    url = giveaway.banner_image.url
    return Settings::General.main_social_image.to_s if url.blank?

    url.start_with?("http") ? url : app_url(url)
  end

  # Under the title: when, how many are left, for whom. For a raffle nothing that
  # becomes wrong when the winners are drawn while the page is open.
  #
  # @param phase [Symbol] Giveaway#phase
  # @param stock [Giveaways::Stock::Counts] of the whole giveaway
  def giveaway_facts(giveaway, phase:, stock:)
    facts = if giveaway.raffle?
              giveaway_raffle_facts(giveaway, phase, stock)
            else
              [giveaway_time_fact(giveaway, phase), giveaway_stock_fact(giveaway, phase, stock)]
            end
    # Only while somebody can still meet it.
    if phase.in?(%i[draft upcoming open]) && giveaway.min_reputation.positive?
      facts << t("views.giveaways.show.from_reputation", count: giveaway.min_reputation)
    end
    facts.compact
  end

  # Prizes of the public list: the ones that are, or were, really there.
  def giveaway_listed_items(giveaway, stock)
    return [] unless giveaway.prizes_listed?

    giveaway.items.includes(:game).select do |item|
      counts = stock[item.id]
      (item.active? && counts.available.positive?) || counts.assigned.positive?
    end
  end

  # The words of the prizes on the page of a raffle: "3 copies", "sent by hand".
  def giveaway_prize_details(item, counts)
    copies = (item.active? ? counts.available : 0) + counts.assigned
    [(t("views.giveaways.show.copies", count: copies) if copies > 1), item.note.presence,
     (t("views.giveaways.app.manual_prize") if item.manual?)].compact
  end

  # Under "you got a prize" and "your prize was sent": where it is.
  def giveaway_notification_hint(action, data)
    if data["status"] == "held"
      t("views.giveaways.notification.held")
    elsif action == "sent"
      data["has_message"] ? t("views.giveaways.notification.message") : t("views.giveaways.notification.separately")
    elsif data.dig("item", "delivery") == "manual"
      t("views.giveaways.notification.by_hand")
    else
      t("views.giveaways.notification.key")
    end
  end

  # In emails, in the colour of the site like the buttons of its other emails.
  def giveaway_email_button(text, url)
    style = "font-weight:bold;color:white;background:#{Settings::UserExperience.primary_brand_color_hex};" \
            "padding:12px 15px;border-radius:8px;text-decoration:none"
    tag.p(link_to(text, url, style: style), style: "padding:8px 0")
  end

  private

  def giveaway_raffle_facts(giveaway, phase, stock)
    return [t("views.giveaways.show.cancelled")] if giveaway.cancelled?

    prizes = stock.available + stock.assigned
    [(t("views.giveaways.show.opens", date: giveaway_date(giveaway.opens_at)) if phase == :upcoming),
     (t("views.giveaways.show.draw", date: giveaway_date(giveaway.closes_at)) if giveaway.closes_at),
     (t("views.giveaways.show.prizes", count: prizes) if prizes.positive?)]
  end

  def giveaway_time_fact(giveaway, phase)
    case phase
    when :upcoming then t("views.giveaways.show.opens", date: giveaway_date(giveaway.opens_at))
    when :closed then t("views.giveaways.show.closed", date: giveaway_date(giveaway.closes_at))
    when :cancelled then t("views.giveaways.show.cancelled")
    else t("views.giveaways.show.until", date: giveaway_date(giveaway.closes_at)) if giveaway.closes_at
    end
  end

  def giveaway_stock_fact(giveaway, phase, stock)
    return if giveaway.pool_visibility == "hidden" || giveaway.cancelled?

    left = stock.available
    total = left + stock.assigned
    return if total.zero?
    return t("views.giveaways.app.games", count: total) if phase == :upcoming

    left.zero? ? t("views.giveaways.show.none_left") : t("views.giveaways.show.left", left: left, count: total)
  end
end
