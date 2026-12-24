# Fork-only: emails about giveaway prizes. Sent by workers that make sure of
# "once" (Giveaways::DeliverAwardWorker), with ids only: a key must not get into
# the job queue.
class GiveawayMailer < ApplicationMailer
  # The site keeps a copy of every email in ahoy_messages and rewrites links to
  # count clicks. A key must be in neither. Without all three there is no copy.
  before_action { self.ahoy_options = ahoy_options.merge(message: false, click: false, utm_params: false) }
  # Workers have no request to take the language from.
  around_action { |_, block| I18n.with_locale(Settings::UserExperience.default_locale, &block) }

  def award_delivered(award_id)
    @award = GiveawayAward.delivered.find_by(id: award_id)
    @user = @award&.user
    return if @user&.email.blank?

    @unit = @award.unit
    @code = readable_code if Settings::Giveaways.key_in_email
    @activation_url = @unit.activation_url if @code
    mail(to: @user.email, subject: t("mailers.giveaway_mailer.award_delivered.subject", game: @award.item.title))
  end

  private

  # Without the key the email still leads to "My games".
  def readable_code
    @unit.code
  rescue Giveaways::Cipher::UnreadableError => e
    Honeybadger.notify(e, context: { giveaway_award_id: @award.id })
    nil
  end
end
