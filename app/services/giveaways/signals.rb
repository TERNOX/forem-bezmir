module Giveaways
  # Does this member look like somebody who takes part in the giveaway with another
  # account? Compares devices, mailboxes and internet addresses with the other
  # participants, and says what to do about it by the giveaway's settings.
  #
  # What decides is a prize: another account that looks like the same person and
  # already HAS one here. An account that only looked at its cards is something for
  # the moderator to know. Whoever was first is left alone, and so are two accounts
  # a moderator has already checked and approved.
  #
  # Call it under the locks described in Giveaways, after #lock! when members act in
  # parallel. A draw holds the giveaway FOR UPDATE and needs no #lock!; it has no
  # request either, so it leaves the fingerprint out.
  class Signals
    # The same device or mailbox. An address alone proves little: families and
    # whole mobile networks share one.
    STRONG = %w[device email].freeze
    KINDS = [*STRONG, "ip"].freeze
    MAX_MATCHES = 10

    # One account that looks like the same person. award_id: its first prize here,
    # nil when it has none. user_id: nil when the account is deleted.
    Match = Struct.new(:user_id, :award_id, :by, keyword_init: true) do
      def strong?
        by.intersect?(STRONG)
      end

      # The ones that matter most come first.
      def rank
        [award_id ? 0 : 1, strong? ? 0 : 1, award_id || user_id]
      end
    end

    # @param fingerprint [Fingerprint, nil] of the request, if there is one
    def initialize(giveaway, user, fingerprint = nil)
      @giveaway = giveaway
      @user = user
      @own = {
        "device" => [fingerprint&.device_hash, *Sightings.of(user, "device")].compact.uniq,
        "email" => [Fingerprint.email_hash(user.email)].compact,
        # Addresses change hands, so only the ones of this giveaway's days.
        "ip" => [fingerprint&.ip_hash, *Sightings.of(user, "ip", since: giveaway.started_at)].compact.uniq
      }
    end

    # Two accounts of one person at the same moment: the second one waits here until
    # the first has its prize (or not), and then sees it. Unrelated members have
    # nothing in common to wait for. Until the end of the transaction.
    def lock!
      kinds = hold_on_ip? ? KINDS : STRONG
      keys = own.values_at(*kinds).flatten.map { |hash| lock_key(hash) }.uniq.sort
      return if keys.empty?

      # Always in the same order, or two requests would wait for each other.
      GiveawayAward.connection.execute(
        "SELECT pg_advisory_xact_lock(key) FROM unnest(ARRAY[#{keys.join(',')}]::bigint[]) AS key",
      )
    end

    # @return [Symbol] :give, :hold (a moderator checks first) or :refuse
    def verdict
      @verdict ||=
        if giveaway.duplicate_policy == "log" then :give
        elsif suspects(STRONG).any? then giveaway.duplicate_policy == "block" ? :refuse : :hold
        else
          hold_on_ip? && suspects(["ip"]).any? ? :hold : :give
        end
    end

    # What gives them away, strongest first. For whoever checks, never for the member.
    #
    # @return [Array<String>] of KINDS
    def grounds
      KINDS & accused.flat_map(&:by)
    end

    # "@first, @second", for the log.
    def accused_names
      giveaway.awards.where(id: accused.map(&:award_id)).order(:id).pluck(:recipient_label).uniq.join(", ")
    end

    # Accounts the verdict is about.
    def suspects(kinds)
      matches.select do |match|
        match.award_id && match.by.intersect?(kinds) && !first?(match) && !cleared.cover?(match)
      end
    end

    # For the columns of the award, see GiveawayUnit#give_to!.
    def evidence
      { signals: to_h, device_hash: own["device"].first, ip_hash: own["ip"].first }
    end

    # What is kept about it. Ids only: names and prizes are looked up when somebody
    # reads it (DuplicateReview), because they can change.
    def to_h
      # The ones it is held for come first: an approval clears only what is kept here.
      kept = matches.select { |match| match.strong? || match.award_id }
        .min_by(MAX_MATCHES) { |match| [accused.include?(match) ? 0 : 1, *match.rank] }
      {
        matches: kept.map(&:to_h).presence,
        same_ip: matches.count { |match| match.by.include?("ip") }.nonzero?,
        new_account: (true if user.created_at > ::Settings::Giveaways.new_account_days.days.ago),
        no_activity: (true if no_activity?),
        joined_after_publish: (true if giveaway.published_at && user.created_at >= giveaway.published_at)
      }.compact
    end

    def matches
      @matches ||= find_matches
    end

    private

    attr_reader :giveaway, :user, :own

    def accused
      @accused ||= suspects(hold_on_ip? ? KINDS : STRONG)
    end

    def find_matches
      kinds = Hash.new { |hash, user_id| hash[user_id] = Set.new }
      seen_like_this.each { |user_id, kind| kinds[user_id] << kind }
      same_mailbox.each { |user_id| kinds[user_id] << "email" }

      with_prize, deleted = prizes(kinds.keys).partition(&:user_id)
      with_prize.each { |award| kinds[award.user_id].merge(kinds_on(award)) }
      first_prizes = with_prize.group_by(&:user_id).transform_values { |awards| awards.map(&:id).min }

      kinds.map { |user_id, by| match(user_id, first_prizes[user_id], by) } +
        deleted.map { |award| match(nil, award.id, kinds_on(award)) }
    end

    def match(user_id, award_id, kinds)
      Match.new(user_id: user_id, award_id: award_id, by: KINDS & kinds.to_a)
    end

    # Other participants, with a prize or without.
    def others
      winners = giveaway.awards.current.where.not(user_id: nil)
      User.where(id: giveaway.participations.select(:user_id))
        .or(User.where(id: winners.select(:user_id))).where.not(id: user.id)
    end

    def seen_like_this
      seen = GiveawaySighting.where(user_id: others.select(:id))
      seen.where(kind: "device", value_hash: own["device"])
        .or(seen.where(kind: "ip", value_hash: own["ip"], last_seen_at: giveaway.started_at..))
        .distinct.pluck(:user_id, :kind)
    end

    def same_mailbox
      address = EmailNormalizer.call(user.email)
      return [] unless address

      others.pluck(:id, :email).filter_map { |id, email| id if EmailNormalizer.call(email) == address }
    end

    # Prizes of the accounts found so far, and prizes that were taken from the same
    # device, mailbox or address: the account may be deleted since, or have another
    # email now.
    def prizes(user_ids)
      awards = giveaway.awards.current.where("giveaway_awards.user_id IS DISTINCT FROM ?", user.id)
      awards.where(user_id: user_ids).or(awards.where(device_hash: own["device"]))
        .or(awards.where(email_hash: own["email"])).or(awards.where(ip_hash: own["ip"])).order(:id).to_a
    end

    def kinds_on(award)
      own.filter_map { |kind, hashes| kind if hashes.include?(award["#{kind}_hash"]) }
    end

    # The member had a prize before the other account did. One that is still being
    # checked doesn't count: nobody has said yet that it is theirs.
    def first?(match)
      own_first_prize && own_first_prize < match.award_id
    end

    def own_first_prize
      return @own_first_prize if defined?(@own_first_prize)

      @own_first_prize = giveaway.awards.where(user_id: user.id, status: %w[pending delivered]).minimum(:id)
    end

    def cleared
      @cleared ||= ClearedPairs.new(giveaway, user)
    end

    def hold_on_ip?
      giveaway.hold_on_ip_match? && giveaway.duplicate_policy != "log"
    end

    def no_activity?
      [user.articles_count, user.comments_count, user.reactions_count].all? { |count| count.to_i.zero? }
    end

    # Only for this giveaway: elsewhere the same people don't have to wait.
    def lock_key(hash)
      Digest::SHA256.digest("giveaway:#{giveaway.id}:#{hash}").unpack1("q>")
    end
  end
end
