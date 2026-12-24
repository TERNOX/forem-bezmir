require "rails_helper"

# Where the visitor's address is used; the resolving rules are in spec/lib/client_ip_spec.rb.
RSpec.describe "Visitor address" do
  let(:edge) { "173.245.48.10" }
  let(:stranger) { "203.0.113.7" }
  let(:visitor) { "198.51.100.23" }

  describe "stored on sign-in" do
    let(:user) { create(:user, password: "password", password_confirmation: "password") }

    def sign_in_from(peer, headers)
      integration_session.remote_addr = peer
      post user_session_path, headers: headers, params: {
        user: { email: user.email, password: user.password }
      }
      user.reload.current_sign_in_ip.to_s
    end

    it "is the visitor named by Cloudflare" do
      expect(sign_in_from(edge, "HTTP_CF_CONNECTING_IP" => visitor)).to eq(visitor)
    end

    it "is the peer when the headers are forged" do
      headers = { "HTTP_CF_CONNECTING_IP" => visitor, "HTTP_FASTLY_CLIENT_IP" => visitor }
      expect(sign_in_from(stranger, headers)).to eq(stranger)
    end
  end

  describe "in the anonymous rate limit" do
    def limiter_addresses(peer, headers)
      addresses = []
      allow(RateLimitChecker).to receive(:new).and_wrap_original do |original, user|
        addresses << user.ip_address
        original.call(user)
      end
      integration_session.remote_addr = peer
      post feedback_messages_path, headers: headers, params: {
        feedback_message: { feedback_type: "abuse-reports", category: "spam", message: "x" }
      }
      addresses.uniq
    end

    before { allow(ReCaptcha::CheckEnabled).to receive(:call).and_return(false) }

    it "is the visitor named by Cloudflare, by /64 on IPv6" do
      expect(limiter_addresses(edge, "HTTP_CF_CONNECTING_IP" => "2001:db8:1:2:3:4:5:6"))
        .to eq(["2001:db8:1:2::/64"])
    end

    it "ignores a forged Fastly-Client-IP" do
      expect(limiter_addresses(edge, "HTTP_FASTLY_CLIENT_IP" => visitor)).to eq([edge])
    end
  end

  describe "in Rack::Attack", :throttle do
    before do
      # The test cache is a null store, which never counts.
      Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
      allow(Search::Username).to receive(:search_documents).and_return({})
    end

    # The signed-out search limit is 4 requests a second.
    def statuses(peer, headers_list)
      integration_session.remote_addr = peer
      Timecop.freeze { headers_list.map { |headers| get("/search/usernames", headers: headers) } }
    end

    it "counts visitors behind one edge apart" do
      headers = (1..5).map { |i| { "HTTP_CF_CONNECTING_IP" => "198.51.100.#{i}" } }
      expect(statuses(edge, headers)).not_to include(429)
    end

    it "counts one visitor together" do
      expect(statuses(edge, [{ "HTTP_CF_CONNECTING_IP" => visitor }] * 5).last).to eq(429)
    end

    it "counts addresses of one IPv6 network together" do
      headers = (1..5).map { |i| { "HTTP_CF_CONNECTING_IP" => "2001:db8:1:2::#{i}" } }
      expect(statuses(edge, headers).last).to eq(429)
    end

    it "counts a direct client together whatever it forges" do
      headers = (1..5).map do |i|
        { "HTTP_CF_CONNECTING_IP" => "198.51.100.#{i}", "HTTP_FASTLY_CLIENT_IP" => "198.51.100.#{i}" }
      end
      expect(statuses(stranger, headers).last).to eq(429)
    end
  end
end
