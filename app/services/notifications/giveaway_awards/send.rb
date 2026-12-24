module Notifications
  module GiveawayAwards
    # One notification for every event of a prize. It never holds the key or what the
    # organizer wrote to the winner, only that there is something on "My games".
    class Send
      def self.call(...)
        new(...).call
      end

      # @param award [GiveawayAward]
      # @param action [String] one of ACTIONS
      def initialize(award, action)
        @award = award
        @action = action
      end

      def call
        # The account may be deleted by now.
        return if award.user_id.nil? || ACTIONS.fetch(action).exclude?(award.status)

        # A retried job finds the one it has already made.
        Notification.find_or_create_by!(user_id: award.user_id, notifiable: award, action: action) do |notification|
          notification.json_data = json_data
        end
      end

      private

      attr_reader :award, :action

      def json_data
        mascot = User.mascot_account
        {
          user: (Notifications.user_data(mascot) if mascot),
          giveaway: { title: award.giveaway.title, slug: award.giveaway.slug, kind: award.giveaway.kind },
          item: { title: award.item.title, delivery: award.item.delivery },
          status: award.status,
          has_message: award.encrypted_admin_message.present?,
          revoke_reason: award.revoke_reason,
          credits_returned: (award.paid_credits if Giveaways::Credits.returned_ids([award]).any?)
        }.compact
      end
    end
  end
end
