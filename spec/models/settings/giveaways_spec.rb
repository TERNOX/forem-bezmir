require "rails_helper"

RSpec.describe Settings::Giveaways do
  after do
    RequestStore.store.delete(:subforem_id)
    RequestStore.store.delete(:default_subforem_id)
  end

  it "is dark by default and open to moderators, not to trusted members" do
    expect(described_class.enabled).to be(false)
    expect(described_class.allowed_creator_roles).to eq(%w[super_moderator tag_moderator])
    expect(described_class.default_tiers).to eq(Giveaways::Tiers::PRESETS["standard"])
    expect(described_class.key_in_email).to be(true)
  end

  it "writes and reads global rows even inside a subforem request" do
    subforem = create(:subforem)
    RequestStore.store[:subforem_id] = subforem.id
    RequestStore.store[:default_subforem_id] = subforem.id

    described_class.enabled = true
    described_class.set_creator_roles(%w[trusted])

    expect(described_class.where(var: %w[enabled creator_roles]).pluck(:subforem_id)).to eq([nil, nil])
    expect(RequestStore.store[:subforem_id]).to eq(subforem.id)

    RequestStore.store.delete(:subforem_id)
    RequestStore.store.delete(:default_subforem_id)
    described_class.clear_cache
    expect(described_class.enabled).to be(true)
    expect(described_class.creator_roles).to eq(%w[trusted])
  end

  it "keeps an empty list of creator roles empty" do
    described_class.creator_roles = []
    described_class.clear_cache
    expect(described_class.allowed_creator_roles).to eq([])
  end

  it "refuses unknown roles, and ignores them if stored anyway" do
    expect { described_class.creator_roles = %w[trusted warned] }.to raise_error(ActiveRecord::RecordInvalid, /warned/)

    described_class.new(var: "creator_roles", value: %w[trusted warned]).save!(validate: false)
    described_class.clear_cache
    expect(described_class.allowed_creator_roles).to eq(%w[trusted])
  end

  it "keeps tiers as plain rows and refuses broken ones" do
    described_class.default_tiers = Giveaways::Tiers.normalize([{ min_reputation: "30", rerolls: "2", awards: "1" }])
    described_class.clear_cache
    expect(described_class.default_tiers).to eq([{ "min_reputation" => 30, "rerolls" => 2, "awards" => 1 }])
    expect { described_class.default_tiers = [{ "min_reputation" => 30 }] }.to raise_error(ActiveRecord::RecordInvalid)
  end

  it "validates the other values" do
    expect { described_class.fulfilment_email = "nope" }.to raise_error(ActiveRecord::RecordInvalid)
    expect { described_class.fulfilment_email = "" }.not_to raise_error
    expect { described_class.default_duplicate_policy = "nope" }.to raise_error(ActiveRecord::RecordInvalid)
    expect { described_class.default_min_reputation = -1 }.to raise_error(ActiveRecord::RecordInvalid)
    expect { described_class.fingerprint_retention_days = 0 }.to raise_error(ActiveRecord::RecordInvalid)
  end
end
