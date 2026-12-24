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

  it "looks like the other emails of the site: its logo and the colour of its buttons" do
    allow(Settings::UserExperience).to receive(:primary_brand_color_hex).and_return("#123456")
    html = Nokogiri::HTML(email.html_part.decoded)
    expect(html.at_css("a[href*='registerkey']")["style"]).to include("background:#123456", "color:white")
    expect(html.at_css("a[href='#{URL.url('/')}']")).to be_present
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

  it "says that a prize was given, not taken, when nobody picked it" do
    award.update!(source: "grant")
    expect(bodies).to all(include("gives you"))
  end

  describe "a prize sent by hand" do
    let(:item) { create(:giveaway_item, :manual, title: "Card", winner_prompt: "Your <b>Steam</b> name?") }
    let(:unit) { item.add_manual_units!(1, created_by: nil) && item.units.sole }
    let(:award) { create(:giveaway_award, unit: unit, status: "pending", winner_note: "gabe <3\nKyiv") }
    let(:creator) { award.giveaway.created_by }

    def text_of(mail)
      mail.text_part.decoded.gsub("\r\n", "\n")
    end

    it "tells the winner that somebody will send it and sees their address" do
      mail = described_class.for_winner(award)
      expect(mail).to have_attributes(to: [award.user.email], subject: "Your prize: Card")
      expect(text_of(mail)).to include("can see your email address", "Your <b>Steam</b> name?", "/giveaways/mine")
      expect(mail.html_part.decoded).to include("Your &lt;b&gt;Steam&lt;/b&gt; name?")
    end

    it "asks whoever sends it; an answer goes to the winner" do
      mail = described_class.fulfilment_needed(award.id)
      expect(mail).to have_attributes(to: [creator.email], reply_to: [award.user.email],
                                      subject: "Prize for @#{award.user.username}: Card")
      expect(text_of(mail)).to include("gabe <3\nKyiv", award.user.email, "/giveaways/awards/#{award.id}",
                                       award.giveaway.title)
      expect(mail.html_part.decoded).to include("gabe &lt;3")
      # Only the winner's own emails may have a link that signs them in.
      expect(mail.html_part.decoded).not_to include("magic")

      award.giveaway.update!(notify_email: "extra@example.com")
      expect(described_class.fulfilment_needed(award.id).to).to eq(["extra@example.com"])
    end

    it "brings what was written, and leaves no copy on the site" do
      award.update!(status: "delivered", admin_message: "GIFT-<1>\nEnjoy")
      mail = described_class.for_winner(award)
      expect(text_of(mail)).to include("GIFT-<1>\nEnjoy")
      expect(mail.html_part.decoded).to include("GIFT-&lt;1&gt;")
      expect { mail.deliver_now }.not_to change(EmailMessage, :count)

      allow(Settings::Giveaways).to receive(:key_in_email).and_return(false)
      hidden = text_of(described_class.gift_sent(award.id))
      expect(hidden).not_to include("GIFT")
      expect(hidden).to include("left you a message")

      award.update!(admin_message: nil)
      expect(text_of(described_class.gift_sent(award.id))).to include("sent it directly")
    end

    it "is about the present state only" do
      expect(described_class.gift_sent(award.id).message).to be_a(ActionMailer::Base::NullMail)
      award.update!(status: "revoked")
      %i[award_pending fulfilment_needed].each do |email|
        expect(described_class.public_send(email, award.id).message).to be_a(ActionMailer::Base::NullMail)
      end
    end

    it "is written in all languages" do
      %w[uk en fr pt].each do |locale|
        allow(Settings::UserExperience).to receive(:default_locale).and_return(locale)
        award.update!(status: "pending")
        mails = [described_class.award_pending(award.id), described_class.fulfilment_needed(award.id),
                 described_class.fulfilment_reminder("a@example.com", [award.id])]
        texts = mails.map { |mail| mail.subject + text_of(mail) }
        award.update!(status: "held")
        texts += [described_class.review_needed(award.giveaway_id),
                  described_class.fulfilment_reminder("a@example.com", [award.id])].map do |mail|
          mail.subject + text_of(mail)
        end
        award.update!(status: "delivered")
        texts << (described_class.gift_sent(award.id).subject + text_of(described_class.gift_sent(award.id)))
        expect(texts.join).not_to match(/translation missing/i)
      end
    end
  end
end
