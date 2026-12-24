module Giveaways
  module Awards
    # Gives a prize to a member without a pick or a draw. It counts towards the
    # number of games the member may take. Admins give to anybody, other creators only
    # to members who took part.
    class Grant
      def self.call(...)
        new(...).call
      end

      def initialize(giveaway:, actor:, username:, item_id:)
        @giveaway = giveaway
        @actor = actor
        @username = username.to_s.strip.delete_prefix("@").downcase
        @item_id = item_id
      end

      # @return [Array(GiveawayAward, nil), Array(nil, String)] the award, or why there is none
      def call
        member = User.find_by(username: username)
        return [nil, "There is no member “#{username}”."] unless member

        award, error = Giveaways.exclusively(giveaway, member, actor) do |current|
          @giveaway = current
          @member = User.find_by(id: member.id)
          give
        end
        if award
          DeliverAwardWorker.queue(award)
          Notifications::GiveawayAwardWorker.queue(award, "granted")
        end
        [award, error]
      end

      private

      attr_reader :giveaway, :actor, :username, :item_id, :member

      def give
        item = giveaway.items.lock("FOR SHARE").find_by(id: item_id)
        error = giveaway_problem || member_problem || item_problem(item)
        return [nil, error] if error

        unit = item.units.available.order(:id).lock.first
        return [nil, "There is no “#{item.title}” left."] unless unit

        award = unit.give_to!(member, source: "grant")
        Log.call("award_created", giveaway: giveaway, user: member, actor: actor, award: award, item: item,
                                  status: award.status, slot: award.slot)
        [award, nil]
      end

      # Members see their prizes from the moment the giveaway is published.
      def giveaway_problem
        if giveaway.cancelled?
          "This giveaway is cancelled, so nobody gets prizes from it. Publish it again first."
        elsif giveaway.published_at.nil?
          "Publish the giveaway first."
        end
      end

      def member_problem
        if member.nil?
          "This account has just been deleted."
        elsif member.id == giveaway.created_by_id
          "Whoever created the giveaway can't get prizes from it."
        elsif member.spam_or_suspended? || member.banished?
          "This account is suspended."
        elsif GiveawayBan.exists?(user_id: member.id)
          HeldPrize.member_problem(member)
        elsif giveaway.participations.where.not(blocked_at: nil).exists?(user_id: member.id)
          "This member is blocked in this giveaway. Unblock them first."
        elsif !Access.full?(actor) && !took_part?
          # Otherwise any creator could have the site write to any member.
          "#{Log.label(member)} hasn't taken part in this giveaway. You can give prizes only to members who " \
            "#{giveaway.raffle? ? 'entered the raffle' : 'opened their games'}; admins can give them to anybody."
        elsif own_awards.free_slot.nil?
          "This member already has #{GiveawayAward::SLOTS.max} prizes from this giveaway."
        end
      end

      def item_problem(item)
        if item.nil?
          "Choose a prize."
        elsif own_awards.current.exists?(giveaway_item_id: item.id)
          "This member already has “#{item.title}”."
        elsif item.manual? && !Access.full?(actor)
          # It would show the address of any member who never asked for the prize.
          "Only admins can give away prizes sent by hand, because that shows the member's email address."
        end
      end

      def took_part?
        participations = giveaway.participations.where(user_id: member.id)
        participations.where.not(offer_drawn_at: nil).or(participations.where.not(entered_at: nil)).exists?
      end

      def own_awards
        giveaway.awards.where(user_id: member.id)
      end
    end
  end
end
