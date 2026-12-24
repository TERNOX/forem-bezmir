require "rails_helper"

RSpec.describe GiveawayMailer do
  let(:code) { "SECRE-TCODE-00001" }
  let(:item) { create(:giveaway_item, title: "Baldur's Gate & Co") }
  let(:unit) { create(:giveaway_unit, item: item, code: code) }
  let(:award) { create(:giveaway_award, unit: unit) }
  let(:email) { described_class.award_delivered(award.id) }
  let(:bodies) { [email.html_part.body.to_s, email.text_part.body.to_s] }

  before do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
  end

  it "brings the key, the page that activates it and the way to My games" do
    expect(email.to).to eq([award.user.email])
    expect(email.subject).to eq("Your key: Baldur's Gate & Co")
    expect(bodies).to all(include(code, "https://store.steampowered.com/account/registerkey?key=#{code}",
                                  "/giveaways/mine"))
    expect(bodies.last).to include("“Baldur's Gate & Co”")
  end

  it "has no activation page for other stores" do
    item.update!(platform: "gog")
    expect(bodies).to all(include(code))
    expect(bodies.join).not_to include("steampowered")
  end

  it "only leads to My games when keys must not be in emails, or the key can't be read" do
    allow(Settings::Giveaways).to receive(:key_in_email).and_return(false)
    expect(bodies.join).not_to include(code, "registerkey")
    expect(bodies).to all(include("/giveaways/mine"))
  end

  it "survives a key that can't be read" do
    unit.update_columns(encrypted_code: "v1:damaged")
    expect(bodies).to all(include("/giveaways/mine"))
  end

  it "is written in the language of the site" do
    allow(Settings::UserExperience).to receive(:default_locale).and_return("uk")
    expect(email.subject).to eq("Ваш ключ: Baldur's Gate & Co")
    expect(I18n.locale).to eq(:en)
  end

  it "leaves no copy of the key on the site and no counted links" do
    # The site does keep copies of its other emails.
    expect { VerificationMailer.with(user_id: award.user.id).account_ownership_verification_email.deliver_now }
      .to change(EmailMessage, :count).by(1)

    expect { email.deliver_now }
      .to change { ActionMailer::Base.deliveries.size }.by(1)
      .and not_change(EmailMessage, :count)
    expect(ActionMailer::Base.deliveries.last.to_s).to include(code)
    expect(EmailMessage.where("content LIKE ?", "%#{code}%")).to be_empty
    expect(ActionMailer::Base.deliveries.last.to_s).not_to match(%r{ahoy/|ahoy_click})
  end

  it "sends nothing about a prize that was taken back or has no owner" do
    award.update!(status: "revoked")
    expect { described_class.award_delivered(award.id).deliver_now }.not_to change(ActionMailer::Base.deliveries, :size)
    award.update!(status: "delivered", user: nil)
    expect { described_class.award_delivered(award.id).deliver_now }.not_to change(ActionMailer::Base.deliveries, :size)
  end
end
