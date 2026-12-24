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
      t("views.giveaways.show.meta_description", title: giveaway.title)
  end

  # The banner, or the site's own picture, with a full address.
  def giveaway_social_image(giveaway)
    url = giveaway.banner_image.url
    return Settings::General.main_social_image.to_s if url.blank?

    url.start_with?("http") ? url : app_url(url)
  end

  # The first line under the title: when, how many are left, for whom.
  def giveaway_facts(giveaway, stock)
    [giveaway_time_fact(giveaway), giveaway_stock_fact(giveaway, stock),
     (t("views.giveaways.show.from_reputation", count: giveaway.min_reputation) if giveaway.min_reputation.positive?)]
      .compact
  end

  # Prizes of the public list: the ones that are, or were, really there.
  def giveaway_listed_items(giveaway, stock)
    return [] unless giveaway.pool_visibility == "titles"

    giveaway.items.includes(:game).select do |item|
      counts = stock[item.id]
      (item.active? && counts.available.positive?) || counts.assigned.positive?
    end
  end

  private

  def giveaway_time_fact(giveaway)
    case giveaway.phase
    when :upcoming then t("views.giveaways.show.opens", date: giveaway_date(giveaway.opens_at))
    when :closed then t("views.giveaways.show.closed", date: giveaway_date(giveaway.closes_at))
    when :cancelled then t("views.giveaways.show.cancelled")
    else t("views.giveaways.show.until", date: giveaway_date(giveaway.closes_at)) if giveaway.closes_at
    end
  end

  def giveaway_stock_fact(giveaway, stock)
    return if giveaway.pool_visibility == "hidden" || giveaway.cancelled?

    left = stock.values.sum(&:available)
    total = left + stock.values.sum(&:assigned)
    return if total.zero?

    left.zero? ? t("views.giveaways.show.none_left") : t("views.giveaways.show.left", left: left, count: total)
  end
end
