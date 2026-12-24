# Fork-only: emails about giveaway prizes. Sent by workers that make sure of
# "once" (Giveaways::EmailClaim), with ids only: a key must not get into the job
# queue. Every email that may hold a key or a gift belongs here.
class GiveawayMailer < ApplicationMailer
  helper GiveawaysHelper

  # In a list that can be long; the rest is on the site.
  LISTED = 20

  # The site keeps a copy of every email in ahoy_messages and rewrites links to
  # count clicks. A key must be in neither. Without all three there is no copy.
  before_action { self.ahoy_options = ahoy_options.merge(message: false, click: false, utm_params: false) }
  # Workers have no request to take the language from.
  around_action { |_, block| I18n.with_locale(Settings::UserExperience.default_locale, &block) }

  # The email that fits the award now. Each action checks the status again and
  # sends nothing when it has changed.
  def self.for_winner(award)
    return award_pending(award.id) if award.pending?

    award.item.manual? ? gift_sent(award.id) : award_delivered(award.id)
  end

  def award_delivered(award_id)
    return unless find_for_winner(GiveawayAward.delivered, award_id)

    @code = readable_secret
    @activation_url = @award.unit.activation_url if @code
    mail_to_winner("award_delivered")
  end

  # A gift was won, and somebody has to send it by hand.
  def award_pending(award_id)
    mail_to_winner("award_pending") if find_for_winner(GiveawayAward.pending, award_id)
  end

  def gift_sent(award_id)
    return unless find_for_winner(GiveawayAward.delivered, award_id)

    @text = readable_secret
    mail_to_winner("gift_sent")
  end

  # To whoever sends the gift. An answer goes to the winner, together with the
  # quoted email, so its text is for both.
  def fulfilment_needed(award_id)
    @award = GiveawayAward.pending.find_by(id: award_id)
    # Not @user: for that one the layout adds a link to sign in.
    @winner = @award&.user
    to = @award&.giveaway&.notification_email
    return unless @winner && to

    @changed = @award.notices_count.positive?
    subject = t("mailers.giveaway_mailer.fulfilment_needed.#{@changed ? 'subject_changed' : 'subject'}",
                name: @winner.username, game: @award.item.title)
    mail({ to: to, subject: subject, reply_to: @winner.email.presence }.compact)
  end

  # Prizes that are held until somebody checks whether the member is another
  # participant with a second account. Says who, not why: that is on the site.
  def review_needed(giveaway_id)
    @giveaway = Giveaway.find_by(id: giveaway_id)
    to = @giveaway&.notification_email
    held = GiveawayAward.held.where(giveaway_id: giveaway_id).where.not(user_id: nil)
    @count = held.count
    return unless to && @count.positive?

    @awards = held.includes(:user, :item).order(:created_at).limit(LISTED).to_a
    mail(to: to, subject: t("mailers.giveaway_mailer.review_needed.subject", count: @count))
  end

  # What has been waiting for days: gifts to send and held prizes to check. Sent
  # directly, never through the queue.
  def fulfilment_reminder(address, award_ids)
    awards = GiveawayAward.undelivered.where(id: award_ids).where.not(user_id: nil)
      .includes(:user, :item).order(:created_at).to_a
    return if awards.empty?

    @held, @awards = awards.partition(&:held?)
    subject = "subject"
    subject = @awards.any? ? "subject_both" : "subject_held" if @held.any?
    mail(to: address, subject: t("mailers.giveaway_mailer.fulfilment_reminder.#{subject}", count: awards.size))
  end

  private

  def find_for_winner(awards, award_id)
    @award = awards.find_by(id: award_id)
    @user = @award&.user
    @user&.email.present?
  end

  def mail_to_winner(name)
    @got = @award.source == "grant" ? "granted" : "taken"
    mail(to: @user.email, subject: t("mailers.giveaway_mailer.#{name}.subject", game: @award.item.title))
  end

  # Without the key the email still leads to "My games".
  def readable_secret
    @award.secret_text if Settings::Giveaways.key_in_email
  rescue Giveaways::Cipher::UnreadableError => e
    Honeybadger.notify(e, context: { giveaway_award_id: @award.id })
    nil
  end
end
