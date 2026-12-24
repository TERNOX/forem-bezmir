module Giveaways
  # The public list: what is open now, raffles whose winners are about to be drawn,
  # what opens soon and what ended last. The stock and the pictures are loaded for all
  # cards at once.
  class List
    FINISHED_LIMIT = 12
    PICTURES = 4

    # stock: Stock::Counts; pictures: addresses for the card of a giveaway without a banner
    Card = Struct.new(:giveaway, :phase, :stock, :pictures, keyword_init: true)

    # @param giveaways [ActiveRecord::Relation] the ones the visitor may see
    def initialize(giveaways = Giveaway.all)
      @giveaways = giveaways.with_page.ever_published
      @now = Time.current
    end

    # What closes first comes first, then the newest.
    def open
      @open ||= cards(by_phase[:open].to_a.sort_by do |one|
        [one.closes_at || (@now + 100.years), -one.started_at.to_i]
      end)
    end

    # Normally for a few minutes, so all of them.
    def drawing
      @drawing ||= cards(awaiting_draw.sort_by(&:closes_at))
    end

    def upcoming
      @upcoming ||= cards(by_phase[:upcoming].to_a.sort_by(&:opens_at))
    end

    # The latest ones, whether their time was up, the games ran out or they were cancelled.
    def finished
      @finished ||= cards((ended + sold_out).sort_by { |one| finished_at(one) }.reverse.first(FINISHED_LIMIT))
    end

    def empty?
      [open, drawing, upcoming, finished].all?(&:empty?)
    end

    private

    attr_reader :giveaways, :now

    def running
      @running ||= giveaways.published.where("closes_at IS NULL OR closes_at > ?", now).to_a
    end

    def ended
      @ended ||= giveaways.cancelled.or(giveaways.where(closes_at: ..now)).where.not(id: awaiting_draw.map(&:id))
        .order(Arel.sql("COALESCE(cancelled_at, closes_at) DESC")).limit(FINISHED_LIMIT).to_a
    end

    def awaiting_draw
      @awaiting_draw ||= giveaways.awaiting_draw.to_a
    end

    def by_phase
      @by_phase ||= running.group_by { |giveaway| phase(giveaway) }
    end

    def sold_out
      by_phase[:exhausted].to_a
    end

    def finished_at(giveaway)
      return giveaway.cancelled_at || giveaway.closes_at unless phase(giveaway) == :exhausted

      last_awards[giveaway.id] || giveaway.started_at
    end

    def last_awards
      @last_awards ||= GiveawayAward.current.where(giveaway_id: sold_out.map(&:id)).group(:giveaway_id)
        .maximum(:created_at)
    end

    def phase(giveaway)
      giveaway.phase(now, in_stock: stock[giveaway.id].available.positive?)
    end

    def stock
      @stock ||= Stock.by_giveaway(shown.map(&:id))
    end

    def shown
      running + awaiting_draw + ended
    end

    def cards(giveaways)
      giveaways.map do |giveaway|
        Card.new(giveaway: giveaway, phase: phase(giveaway), stock: stock[giveaway.id],
                 pictures: pictures[giveaway.id].to_a)
      end
    end

    # Pictures give away what is inside, so only where the games are listed anyway.
    def pictures
      @pictures ||= begin
        listed = shown.select { |one| one.prizes_listed? && !one.banner_image? }
        given_or_free = GiveawayUnit.where(giveaway_id: listed.map(&:id), status: %w[available assigned])
        GiveawayItem.active.where(id: given_or_free.select(:giveaway_item_id)).includes(:game).order(:position, :id)
          .group_by(&:giveaway_id).transform_values { |items| items.filter_map(&:image_url).uniq.first(PICTURES) }
      end
    end
  end
end
