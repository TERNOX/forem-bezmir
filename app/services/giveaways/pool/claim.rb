module Giveaways
  module Pool
    # The member takes one of the offered games.
    class Claim < MemberAction
      def initialize(item_id:, **options)
        super(**options)
        @item_id = item_id
      end

      # The email goes out once the award is saved for good. A repeated claim
      # brings the same award; the worker sends only one email.
      def call
        super.tap { |result| DeliverAwardWorker.queue(result.award) if result.award }
      end

      private

      attr_reader :item_id

      def perform
        # A double click or a retry after a lost answer. Checked first: the
        # member's own pick may have been the last game of the giveaway.
        award = own_awards.find_by(giveaway_item_id: item_id)
        return Result.new(award: award) if award
        return sold_out if offered? && eligibility.reason == :exhausted
        return refuse_ineligible unless eligibility.eligible?

        # An extra game for credits will be allowed here, when the limit is reached.
        current = allowance
        return refuse(:limit_reached) if current.limit_reached?
        return refuse(:not_offered) unless offered?
        return refuse(:extra_not_open_yet) if current.awards_used.positive? && current.extra_opens_at

        unit = take_unit
        return sold_out unless unit

        award = give(unit)
        allowance.limit_reached? ? Offer.new(giveaway, participation).clear! : refresh_offer
        Result.new(award: award)
      end

      def own_awards
        giveaway.awards.current.where(user_id: user.id)
      end

      def offered?
        participation.present? && participation.offer_item_ids.include?(item_id)
      end

      # Somebody was faster, or the prize was switched off: other cards instead.
      def sold_out
        refresh_offer
        refuse(:sold_out)
      end

      # A free unit nobody else is taking right now. If all of them are being
      # taken, waits: "sold out" is final only when those requests succeed.
      def take_unit
        # Locked, so that the prize is not switched off or renamed in between.
        item = giveaway.items.active.lock("FOR SHARE").find_by(id: item_id)
        return unless item

        free = item.units.available.order(:id)
        free.lock("FOR UPDATE SKIP LOCKED").first || free.lock.first
      end

      def give(unit)
        now = Time.current
        status = award_status(unit.item)
        unit.update!(status: "assigned", assigned_at: now)
        award = giveaway.awards.create!(
          item: unit.item, unit: unit, user: user, recipient_label: Log.label(user), slot: free_slot,
          source: "pick", status: status, delivered_at: (now if status == "delivered")
        )
        log("award_created", item: unit.item, award: award, status: status, slot: award.slot)
        award
      end

      # Duplicate-account signals will be checked here: "held", or a refusal.
      def award_status(item)
        item.manual? ? "pending" : "delivered"
      end

      # Not simply "how many + 1": an earlier one may have been taken back.
      def free_slot
        (GiveawayAward::SLOTS.to_a - own_awards.pluck(:slot)).first
      end
    end
  end
end
