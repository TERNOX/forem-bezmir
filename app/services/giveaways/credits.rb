module Giveaways
  # Extra games of a pool for credits: takes the price from the member and gives it
  # back. One credit is one row of `credits`, so a price of 250 marks 250 rows with
  # the award they paid for.
  #
  # Call everything here under the locks described in Giveaways, as the last step.
  # Credits::Buy is not used: it checks the balance and spends without a lock.
  module Credits
    # The member has fewer credits than the price. Raised, so that everything done
    # before it in the transaction is undone.
    NotEnough = Class.new(StandardError)

    module_function

    # What the member can spend. The rows themselves, like on /credits: they decide.
    def balance(user)
      Credit.unspent.where(user_id: user.id).count
    end

    # @raise [NotEnough]
    def spend(award, cost)
      lock_owners([award.user_id])
      now = Time.current
      oldest = Credit.unspent.where(user_id: award.user_id).order(:id).limit(cost)
      spent = Credit.where(id: oldest.select(:id)).update_all(
        spent: true, spent_at: now, updated_at: now, purchase_type: award.class.name, purchase_id: award.id,
      )
      raise NotEnough if spent < cost

      recount([award.user_id])
      award.update!(paid_credits: cost)
      log("credits_spent", award, cost, actor: award.user)
    end

    # Gives back what these prizes cost. Safe to repeat: a credit that was given back
    # no longer belongs to the prize. The price stays on the award for the lists.
    #
    # @param awards [Array<GiveawayAward>]
    def refund(awards, actor:)
      paid = awards.select { |award| award.paid_credits.positive? && award.user_id }
      return if paid.empty?

      user_ids = paid.map(&:user_id).uniq
      lock_owners(user_ids)
      # One by one: each statement stays short, however many prizes there are.
      amounts = paid.index_with do |award|
        of([award.id]).where(user_id: award.user_id).update_all(
          spent: false, spent_at: nil, purchase_type: nil, purchase_id: nil, updated_at: Time.current,
        )
      end
      recount(user_ids)
      amounts.each { |award, amount| log("credits_refunded", award, amount, actor: actor) if amount.positive? }
    end

    # Two accounts become one: the credits go with the prizes they paid for, or taking
    # such a prize back would return nothing.
    def move(award_ids, from:, to:)
      credits = of(award_ids).where(user_id: from.id)
      return if credits.none?

      lock_owners([from.id, to.id])
      credits.update_all(user_id: to.id, updated_at: Time.current)
      recount([from.id, to.id])
    end

    # Which of these prizes were taken back together with their price.
    #
    # @return [Set<Integer>] ids of awards
    def returned_ids(awards)
      ids = awards.filter_map { |award| award.id if award.revoked? && award.paid_credits.positive? }
      return Set.new if ids.empty?

      GiveawayEvent.where(action: "credits_refunded", giveaway_award_id: ids).pluck(:giveaway_award_id).to_set
    end

    def of(award_ids)
      Credit.where(purchase_type: GiveawayAward.name, purchase_id: award_ids)
    end

    # Always by id, so that two refunds don't wait for each other. Locking the credits
    # instead would not do: whoever waited for a row that got spent meanwhile simply
    # doesn't get it, and has "not enough" with a full purse.
    def lock_owners(user_ids)
      User.lock("FOR NO KEY UPDATE").where(id: user_ids).order(:id).ids
    end

    # The three counters on users, for everybody at once: there is no index on the
    # owner of a credit. Without validations, an old account may not pass them.
    def recount(user_ids)
      counts = User.where(id: user_ids).left_joins(:credits).group(:id).select(
        "users.id, COUNT(credits.id) AS total, COUNT(credits.id) FILTER (WHERE credits.spent) AS spent, " \
        "COUNT(credits.id) FILTER (WHERE NOT credits.spent) AS unspent",
      )
      User.connection.execute(<<~SQL.squish)
        UPDATE users SET credits_count = own.total, spent_credits_count = own.spent, unspent_credits_count = own.unspent
        FROM (#{counts.to_sql}) AS own WHERE users.id = own.id
      SQL
    end

    def log(action, award, amount, actor:)
      Log.call(action, giveaway: award.giveaway, user: award.user, actor: actor, award: award, item: award.item,
                       credits: amount)
    end
  end
end
