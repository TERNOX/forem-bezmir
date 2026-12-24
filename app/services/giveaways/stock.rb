module Giveaways
  # How many prizes are left, given or put aside, counted in one query.
  module Stock
    # available: can be given now; paused: free, but the prize is switched off.
    Counts = Struct.new(:available, :paused, :assigned, :void, keyword_init: true) do
      def total
        available + paused + assigned + void
      end

      def +(other)
        self.class.new(**to_h.merge(other.to_h) { |_name, one, another| one + another })
      end
    end

    NONE = Counts.new(available: 0, paused: 0, assigned: 0, void: 0).freeze

    module_function

    # @return [Hash] giveaway id => Counts, zeros for the ones without prizes
    def by_giveaway(ids)
      count(GiveawayUnit.where(giveaway_id: ids), :giveaway_id)
    end

    # @return [Hash] item id => Counts
    def by_item(giveaway)
      count(giveaway.units, :giveaway_item_id)
    end

    def count(units, key)
      stock = Hash.new { |hash, id| hash[id] = NONE.dup }
      units.joins(:item).group("giveaway_units.#{key}", "giveaway_units.status", "giveaway_items.active").count
        .each do |(id, status, active), number|
          name = status == "available" && !active ? :paused : status.to_sym
          stock[id][name] += number
        end
      stock
    end
  end
end
