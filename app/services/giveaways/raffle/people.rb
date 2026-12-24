module Giveaways
  module Raffle
    # Which entrants of a raffle are one person, for a giveaway that gives a person one
    # chance. Accounts are one person when they were seen on the same device or have the
    # same mailbox, also through a third one: when A looks like B and B like C, all three
    # are. Pairs a moderator has found to be different people don't count.
    #
    # Compares everybody at once, in a few queries for thousands of entrants. Call it
    # under the giveaway FOR UPDATE, like the whole draw.
    class People
      # An account that doesn't take part in the draw. same: what gives it away
      # (Signals::STRONG), as: "@name" of the account that takes part, or has a prize.
      Second = Struct.new(:user, :same, :as, keyword_init: true)

      def initialize(giveaway)
        @giveaway = giveaway
      end

      # @param members [Array<User>] entrants who may win
      # @return [Array(Array<User>, Array<Second>)] who takes part in the draw, in the
      #   given order, and who doesn't, because the same person entered earlier with
      #   another account or has had a prize here
      def split(members)
        load_marks
        connect
        chosen = choose(members)
        names = members.to_h { |member| [member.id, Log.label(member)] }.merge(@winners)
        first, second = members.partition { |member| chosen[root(member.id)] == member.id }
        seconds = second.map do |member|
          Second.new(user: member, same: Signals::STRONG & @same[member.id].to_a, as: names[chosen[root(member.id)]])
        end
        [first, seconds]
      end

      private

      attr_reader :giveaway

      # An account is its id, a prize of a deleted account the label on it.
      #
      # @marks: [kind, hash] => the accounts that have it in common
      # @winners: account => the label on its prize
      def load_marks
        @marks = Hash.new { |hash, mark| hash[mark] = Set.new }
        awards = giveaway.awards.counted
        entrants = giveaway.participations.entrants
        accounts = User.where(id: entrants.select(:user_id)).or(User.where(id: awards.select(:user_id)))

        accounts.pluck(:id, :email).each { |id, email| mark("email", Fingerprint.email_hash(email), id) }
        GiveawaySighting.where(kind: "device", user_id: accounts.select(:id)).pluck(:user_id, :value_hash)
          .each { |id, hash| mark("device", hash, id) }
        @winners = load_winners(awards)
      end

      def load_winners(awards)
        awards = awards.order(:id).select(:user_id, :recipient_label, :device_hash, :email_hash, :status).to_a
        # A prize taken back from an account that is blocked says nothing about the
        # others: a moderator has found which one of them is wrong (Awards::Reject).
        out = giveaway.participations.where.not(blocked_at: nil).pluck(:user_id).to_set << nil
        awards.reject! { |award| award.revoked? && out.include?(award.user_id) }
        awards.to_h do |award|
          account = award.user_id || award.recipient_label
          mark("device", award.device_hash, account)
          mark("email", award.email_hash, account)
          [account, award.recipient_label]
        end
      end

      def mark(kind, hash, account)
        @marks[[kind, hash]] << account if hash && account
      end

      # Union-find: @parent leads every account to one that stands for the person.
      def connect
        @parent = {}
        @same = Hash.new { |hash, account| hash[account] = Set.new }
        cleared = ClearedPairs.new(giveaway)
        @marks.each do |(kind, _), accounts|
          next if accounts.size < 2

          pairs(accounts.to_a, cleared).each do |one, other|
            @parent[root(one)] = root(other)
            [one, other].each { |account| @same[account] << kind }
          end
        end
      end

      # Enough pairs to connect everybody who is not cleared of everybody else.
      def pairs(accounts, cleared)
        # Somebody no moderator has looked at connects all the others.
        middle = accounts.detect { |account| cleared.accounts.exclude?(account) }
        return accounts.without(middle).map { |account| [account, middle] } if middle

        accounts.combination(2).reject { |one, other| cleared.cover?(one, other) }
      end

      def root(account)
        account = @parent[account] while @parent[account] && @parent[account] != account
        account
      end

      # @return [Hash] person (#root) => the account that takes part, or has a prize
      def choose(members)
        chosen = @winners.keys.index_by { |account| root(account) }
        may_win = members.to_set(&:id)
        giveaway.participations.entrants.order(:entered_at, :id).pluck(:user_id).each do |id|
          chosen[root(id)] ||= id if may_win.include?(id)
        end
        chosen
      end
    end
  end
end
