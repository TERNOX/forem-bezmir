module Giveaways
  module Awards
    # What Approve and Reject have in common.
    module HeldPrize
      module_function

      # Somebody else may have decided since the page was opened.
      def problem_with(award)
        return if award.held? && award.user

        by = " by #{Log.label(award.reviewed_by)}" if award.reviewed_by
        if award.held?
          "The member's account is deleted. The prize returns to the unused ones by itself in a few minutes."
        elsif award.revoked?
          "This prize was already taken back#{by}."
        else
          "This prize was already approved#{by}."
        end
      end

      # Without the word "ban": people who manage only their own giveaways don't see bans.
      def member_problem(user)
        return unless user.spam_or_suspended? || user.banished? || GiveawayBan.exists?(user_id: user.id)

        "This account can't take part in giveaways now, so it can't get the prize."
      end
    end
  end
end
