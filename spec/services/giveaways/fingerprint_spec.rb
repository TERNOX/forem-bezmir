require "rails_helper"

RSpec.describe Giveaways::Fingerprint do
  let(:device) { "0b6f2f4e-7f0a-4c8e-9d43-3f4f1f0b9a11" }

  it "is stable, different for every kind and value, and needs the site's secret" do
    one = described_class.new(device: device, address: "198.51.100.23")
    same = described_class.new(device: device, address: "198.51.100.23")
    expect([one.device_hash, one.ip_hash]).to eq([same.device_hash, same.ip_hash])
    expect(one.device_hash).to match(/\A\h{64}\z/)
    expect(described_class.new(address: device).ip_hash).not_to eq(one.device_hash)
    expect(one.ip_hash).not_to eq(Digest::SHA256.hexdigest("ip:198.51.100.23"))

    allow(Giveaways::Cipher).to receive(:secret).with("giveaways-fingerprint-v1").and_return("another secret")
    expect(described_class.new(address: "198.51.100.23").ip_hash).not_to eq(one.ip_hash)
  end

  it "does not show the hashes when it is printed" do
    fingerprint = described_class.new(device: device, address: "198.51.100.23")
    expect(fingerprint.inspect).not_to match(/\h{64}/)
  end

  it "is empty without a device and an address" do
    expect(described_class.new).to have_attributes(device_hash: nil, ip_hash: nil)
    expect(described_class.email_hash("")).to be_nil
    expect(described_class.email_hash("A.b+c@gmail.com")).to eq(described_class.email_hash("ab@gmail.com"))
  end

  describe ".of a request" do
    def request(cookies: {}, **env)
      ActionDispatch::TestRequest.create(Rails.application.env_config.merge(env)).tap do |made|
        made.cookie_jar.update(cookies)
      end
    end

    it "counts IPv6 by its network, that is one subscriber" do
      one, neighbour, other = %w[2001:db8:1:2::1 2001:db8:1:2:ffff::9 2001:db8:1:3::1].map do |address|
        described_class.of(request("REMOTE_ADDR" => address)).ip_hash
      end
      expect(one).to eq(neighbour)
      expect(one).not_to eq(other)
    end

    it "knows a device only when the browser sends its number back" do
      first = request
      described_class.mark_device(first)
      number = first.cookie_jar.signed[:giveaway_device]
      expect(number).to match(described_class::DEVICE_FORMAT)

      later = request
      later.cookie_jar.signed[:giveaway_device] = number
      expect(described_class.of(later).device_hash).to eq(described_class.new(device: number).device_hash)
      described_class.mark_device(later)
      expect(later.cookie_jar.signed[:giveaway_device]).to eq(number)
    end

    it "ignores a number that was made up" do
      [device, "x", "=--1"].each do |value|
        expect(described_class.of(request(cookies: { "giveaway_device" => value })).device_hash).to be_nil
      end
    end
  end
end
