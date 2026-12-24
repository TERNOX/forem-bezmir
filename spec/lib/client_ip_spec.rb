require "rails_helper"

RSpec.describe ClientIp do
  let(:edge) { "173.245.48.10" }
  let(:stranger) { "203.0.113.7" }
  let(:visitor) { "198.51.100.23" }

  # As in production: our own proxy is the socket peer and X-Forwarded-For names who reached it.
  def env_for(peer, headers = {})
    { "REMOTE_ADDR" => "10.0.0.2", "HTTP_X_FORWARDED_FOR" => peer }.merge(headers)
  end

  def resolve(peer, headers = {})
    described_class.from_env(env_for(peer, headers))
  end

  describe ".from_env" do
    it "believes CF-Connecting-IP from a Cloudflare edge" do
      expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(visitor)
      expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => "2001:db8::1")).to eq("2001:db8::1")
      expect(resolve("2606:4700::1", "HTTP_CF_CONNECTING_IP" => visitor)).to eq(visitor)
    end

    it "ignores a forged CF-Connecting-IP from anyone else" do
      expect(resolve(stranger, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(stranger)
      expect(resolve("2001:db8::1", "HTTP_CF_CONNECTING_IP" => visitor)).to eq("2001:db8::1")
    end

    it "tells the edges of a range from its neighbours", :aggregate_failures do
      %w[104.16.0.0 104.27.255.255 172.71.255.255].each do |peer|
        expect(resolve(peer, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(visitor)
      end
      %w[104.15.255.255 104.28.0.0 172.72.0.0].each do |peer|
        expect(resolve(peer, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(peer)
      end
    end

    it "does not believe a Worker, which can write CF-Connecting-IP itself" do
      headers = { "HTTP_CF_CONNECTING_IP" => visitor, "HTTP_CF_WORKER" => "example.com" }
      expect(resolve(edge, headers)).to eq(edge)
    end

    it "falls back to the peer when the header is not one bare address", :aggregate_failures do
      [nil, "", " ", "unknown", "1.2.3", "1.2.3.4/8", "[2001:db8::1]", "fe80::1%eth0", "1.2.3.4:80",
       "1.2.3.4, 5.6.7.8", "1.2.3.4\n5.6.7.8", "\xFF\xFE", "1" * 10_000].each do |value|
        expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => value)).to eq(edge)
      end
    end

    it "gives every address one spelling", :aggregate_failures do
      expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => "2001:DB8:0:0:0:0:0:1")).to eq("2001:db8::1")
      expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => "::ffff:198.51.100.23")).to eq(visitor)
      expect(resolve("::ffff:173.245.48.10", "HTTP_CF_CONNECTING_IP" => visitor)).to eq(visitor)
      expect(resolve("::ffff:203.0.113.7", "HTTP_CF_CONNECTING_IP" => visitor)).to eq(stranger)
    end

    it "takes the last public X-Forwarded-For hop as the peer, not one the visitor put first" do
      forged = "#{edge}, #{stranger}, 10.0.0.3"
      expect(resolve(forged, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(stranger)
    end

    it "never believes the other address headers", :aggregate_failures do
      %w[HTTP_FASTLY_CLIENT_IP HTTP_CLIENT_IP HTTP_TRUE_CLIENT_IP HTTP_X_REAL_IP].each do |header|
        expect(resolve(stranger, header => visitor)).to eq(stranger)
        expect(resolve(edge, header => visitor)).to eq(edge)
        expect(resolve("10.0.0.3", header => visitor)).to eq("10.0.0.3")
      end
      expect(resolve(stranger, "HTTP_FORWARDED" => "for=#{visitor}")).to eq(stranger)
    end

    it "resolves once per request" do
      env = env_for(edge, "HTTP_CF_CONNECTING_IP" => visitor)
      described_class.from_env(env)

      expect(described_class.from_env(env.merge("HTTP_CF_CONNECTING_IP" => "1.1.1.1"))).to eq(visitor)
    end

    it "never raises", :aggregate_failures do
      expect(described_class.from_env({})).to eq("")
      allow(ActionDispatch::RemoteIp::GetIp).to receive(:new).and_raise("boom")
      expect(resolve(edge, "HTTP_CF_CONNECTING_IP" => visitor)).to eq("10.0.0.2")
    end
  end

  describe ".bucket" do
    it "keeps IPv4 and cuts IPv6 to its /64", :aggregate_failures do
      expect(described_class.bucket(visitor)).to eq(visitor)
      expect(described_class.bucket("2001:db8:1:2:3:4:5:6")).to eq("2001:db8:1:2::/64")
      expect(described_class.bucket("2001:db8:1:2:ffff::1")).to eq("2001:db8:1:2::/64")
      expect(described_class.bucket("::ffff:198.51.100.23")).to eq(visitor)
      expect(described_class.bucket("garbage")).to eq("garbage")
      expect(described_class.bucket(nil)).to eq("")
    end
  end
end
