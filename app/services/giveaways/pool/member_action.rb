module Giveaways
  module Pool
    # Something a member does in a pool.
    class MemberAction < Giveaways::MemberAction
      private

      # A member without a participation has no cards yet; EnsureOffer creates it and
      # comes here again.
      def lock_participation
        super
        lock_cards if participation && giveaway.holds_offers?
      end

      # One change of cards in this giveaway at a time, see Giveaways. Until the end of
      # the transaction.
      def lock_cards
        key = Digest::SHA256.digest("giveaway:#{giveaway.id}:cards").unpack1("q>")
        GiveawayParticipation.connection.execute("SELECT pg_advisory_xact_lock(#{key})")
      end

      # Counted anew on every call.
      def allowance
        Allowance.new(giveaway, user, participation)
      end

      # Counted anew on every call too.
      def current_offer
        Offer.new(giveaway, participation, allowance)
      end

      # Replaces the cards that are gone, free of charge.
      def refresh_offer
        offer = current_offer
        log("offer_drawn", cards: titles(offer.item_ids)) if offer.refresh!
      end

      def titles(item_ids)
        giveaway.items.where(id: item_ids).pluck(:title)
      end
    end
  end
end
