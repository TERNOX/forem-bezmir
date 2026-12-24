require "rails_helper"

RSpec.describe Giveaways::Cipher do
  let(:code) { "QWERT-ASDFG-ZXCVB" }

  it "encrypts differently every time and decrypts" do
    first = described_class.encrypt(code)
    expect(first).to start_with("v1:")
    expect(first).not_to include(code, Base64.strict_encode64(code))
    expect(described_class.encrypt(code)).not_to eq(first)
    expect(described_class.decrypt(first)).to eq(code)
    expect(described_class.decrypt(described_class.encrypt("Код: ї"))).to eq("Код: ї")
  end

  it "raises its own error, without the value, for damaged data" do
    [nil, "", "v1:nonsense", "#{described_class.encrypt(code)}x"].each do |stored|
      expect { described_class.decrypt(stored) }.to raise_error(described_class::UnreadableError) do |error|
        expect(error.message).not_to include(code)
      end
    end
  end

  it "digests the same key to the same keyed value whatever the case and spacing" do
    digest = described_class.digest(code)
    expect(described_class.digest(" qwert-asdfg-\u200Bzxcvb\u00A0")).to eq(digest)
    expect(described_class.digest("QWERT-ASDFG-ZXCVA")).not_to eq(digest)
    expect(digest).not_to eq(OpenSSL::Digest::SHA256.hexdigest(code))
  end

  it "does not depend on the app-wide key generator settings" do
    allow(Rails.application).to receive(:key_generator).and_raise("must not be used")
    described_class.instance_variable_set(:@secrets, nil)
    described_class.instance_variable_set(:@encryptor, nil)
    expect(described_class.decrypt(described_class.encrypt(code))).to eq(code)
  end
end
