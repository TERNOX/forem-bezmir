require "rails_helper"

RSpec.describe Giveaways::Sightings do
  let(:member) { create(:user) }
  let(:fingerprint) { Giveaways::Fingerprint.new(device: "phone", address: "198.51.100.23") }

  it "remembers a device and an address once, with the last time" do
    Timecop.freeze(2.days.ago) { described_class.record(member, fingerprint) }
    now = Time.current.floor(6)
    Timecop.freeze(now) { described_class.record(member, fingerprint) }

    expect(GiveawaySighting.pluck(:kind, :value_hash)).to contain_exactly(["device", fingerprint.device_hash],
                                                                          ["ip", fingerprint.ip_hash])
    expect(GiveawaySighting.pluck(:last_seen_at)).to eq([now, now])
    expect(GiveawaySighting.pluck(:first_seen_at)).to all(be < 1.day.ago)
  end

  it "does nothing without a fingerprint and never fails" do
    described_class.record(member, Giveaways::Fingerprint.new)
    expect(GiveawaySighting.count).to eq(0)

    allow(Honeybadger).to receive(:notify)
    described_class.record(build(:user, id: 0), fingerprint)
    expect(Honeybadger).to have_received(:notify) { |message| expect(message.to_s).not_to match(/\h{64}/) }
    expect(GiveawaySighting.count).to eq(0)
  end

  it "returns the latest ones first, also only recent ones" do
    old, recent = %w[one two].map { |device| Giveaways::Fingerprint.new(device: device) }
    Timecop.freeze(5.days.ago) { described_class.record(member, old) }
    described_class.record(member, recent)
    expect(described_class.of(member, "device")).to eq([recent.device_hash, old.device_hash])
    expect(described_class.of(member, "device", since: 1.day.ago)).to eq([recent.device_hash])
    expect(described_class.of(member, "ip")).to eq([])
  end
end
