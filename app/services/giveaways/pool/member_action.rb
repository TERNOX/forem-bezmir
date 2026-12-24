module Giveaways
  module Pool
    # Something a member does in a pool.
    class MemberAction < Giveaways::MemberAction
      private

      # Counted anew on every call.
      def allowance
        Allowance.new(giveaway, user, participation)
      end

      # Replaces the cards that are gone, free of charge.
      def refresh_offer
        offer = Offer.new(giveaway, participation)
        log("offer_drawn", cards: titles(offer.item_ids)) if offer.refresh!
      end

      def titles(item_ids)
        giveaway.items.where(id: item_ids).pluck(:title)
      end
    end
  end
end
