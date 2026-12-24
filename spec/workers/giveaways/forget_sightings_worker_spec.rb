require "rails_helper"

RSpec.describe Giveaways::ForgetSightingsWorker do
  let(:hashes) { { ip_hash: "a", device_hash: "b", email_hash: "c" } }

  it "forgets what was not seen for longer than the settings say, also while giveaways are off" do
    allow(Settings::Giveaways).to receive_messages(fingerprint_retention_days: 30, enabled: false)
    member = create(:user)
    old, recent = [31, 29].map do |days|
      GiveawaySighting.create!(user: member, kind: "ip", value_hash: days.to_s, first_seen_at: 1.year.ago,
                               last_seen_at: days.days.ago)
    end
    old_award = create(:giveaway_award, created_at: 31.days.ago, **hashes)
    recent_award = create(:giveaway_award, created_at: 29.days.ago, **hashes)

    described_class.new.perform
    expect(GiveawaySighting.all).to eq([recent])
    expect(GiveawaySighting.exists?(old.id)).to be(false)
    expect(old_award.reload).to have_attributes(ip_hash: nil, device_hash: nil, email_hash: nil, status: "delivered")
    expect(recent_award.reload).to have_attributes(hashes)
  end

  it "is in the schedule once a day" do
    entry = YAML.load_file(Rails.root.join("config/schedule.yml"))["giveaways_cleanup"]
    expect(entry).to include("class" => described_class.name, "cron" => "15 4 * * *")
  end
end
