module Giveaways
  # Shows the winner their key, or what came with a gift sent by hand, and
  # remembers that they have seen it: after that the key can't be given to anybody
  # else.
  class RevealAward
    # error: :not_ready or :unreadable, nil when there is a code.
    Result = Struct.new(:code, :activation_url, :error, keyword_init: true)

    def self.call(...)
      new(...).call
    end

    def initialize(award, user)
      @award = award
      @user = user
    end

    # @raise [ActiveRecord::RecordNotFound] when the award is not (or no longer) theirs
    def call
      Giveaway.uncached do
        Giveaway.transaction do
          Giveaways.lock_users(user)
          giveaway = Giveaway.lock("FOR KEY SHARE").find(award.giveaway_id)
          # Read again: it could have been taken back while we waited.
          reveal(giveaway, giveaway.awards.lock.find_by!(id: award.id, user_id: user.id))
        end
      end
    rescue Cipher::UnreadableError => e
      Honeybadger.notify(e, context: { giveaway_award_id: award.id })
      Result.new(error: :unreadable)
    end

    private

    attr_reader :award, :user

    def reveal(giveaway, award)
      text = award.secret_text if award.delivered?
      return Result.new(error: :not_ready) unless text

      if award.revealed_at.nil?
        award.update!(revealed_at: Time.current)
        Log.call("key_revealed", giveaway: giveaway, user: user, actor: user, award: award, item: award.item)
      end
      Result.new(code: text, activation_url: award.unit.activation_url)
    end
  end
end
