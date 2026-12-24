require "rails_helper"

RSpec.describe Notifications::GiveawayAwards::Send, type: :service do
  let(:mascot) { create(:user) }
  let(:award) { create(:giveaway_award, source: "grant", unit: create(:giveaway_unit, code: "SECRE-TCODE-00001")) }

  before { allow(User).to receive(:mascot_account).and_return(mascot) }

  it "tells the winner once, however often it is called" do
    2.times { described_class.call(award, "granted") }
    notification = Notification.sole
    expect(notification).to have_attributes(user_id: award.user_id, notifiable: award, action: "granted", read: false)
    expect(notification.json_data).to include(
      "giveaway" => { "title" => award.giveaway.title, "slug" => award.giveaway.slug, "kind" => "pool" },
      "item" => { "title" => award.item.title, "delivery" => "key" }, "has_message" => false
    )
    expect(notification.json_data["user"]).to include("username" => mascot.username)
  end

  it "works without a mascot" do
    allow(User).to receive(:mascot_account).and_return(nil)
    described_class.call(award, "granted")
    expect(Notification.sole.json_data).not_to have_key("user")
  end

  it "never holds the key or what was written to the winner" do
    award.update!(admin_message: "SECRET-MESSAGE")
    described_class.call(award, "sent")
    row = Notification.sole.attributes.to_s
    expect(row).to include("has_message")
    expect(row).not_to match(/SECRE|#{Regexp.escape(award.encrypted_admin_message)}|#{award.unit.code_digest}/)
  end

  it "keeps quiet about what is not true any more and about deleted accounts" do
    award.update_columns(status: "revoked")
    %w[granted sent].each { |action| described_class.call(award, action) }
    award.update_columns(user_id: nil)
    described_class.call(award, "revoked")
    expect(Notification.count).to eq(0)
  end

  it "says how many credits came back, only when they did" do
    Credit.add_to(award.user, 4)
    Giveaways::Credits.spend(award, 2)
    award.take_back!(reason: "test")
    described_class.call(award, "revoked")
    expect(Notification.sole.json_data).not_to have_key("credits_returned")
    Notification.delete_all
    Giveaways::Credits.refund([award], actor: nil)
    described_class.call(award, "revoked")
    expect(Notification.sole.json_data).to include("credits_returned" => 2)
  end

  it "refuses events it has no texts for" do
    expect { described_class.call(award, "eaten") }.to raise_error(KeyError)
  end
end
