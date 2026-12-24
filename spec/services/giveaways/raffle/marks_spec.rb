require "rails_helper"

RSpec.describe Giveaways::Raffle::Marks do
  let(:giveaway) { create(:giveaway, :raffle) }

  def participation(flags = {})
    create(:giveaway_participation, giveaway: giveaway, entered_at: Time.current, flags: flags)
  end

  it "marks both accounts of a pair, whoever came first" do
    first = participation.user_id
    second = participation({ "matches" => [{ "user_id" => first, "by" => ["device"] }] }).user_id
    third = participation({ "matches" => [{ "user_id" => first, "by" => ["email"] },
                                          { "user_id" => second, "by" => %w[device ip] },
                                          { "user_id" => nil, "by" => ["ip"] }] }).user_id
    participation({ "same_ip" => 2 })
    expect(described_class.pairs(giveaway)).to eq(
      first => { second => ["device"], third => ["email"] },
      second => { first => ["device"], third => %w[device ip] },
      third => { first => ["email"], second => %w[device ip] },
    )
  end

  it "forgets accounts that were deleted since" do
    first = participation.user
    participation({ "matches" => [{ "user_id" => first.id, "by" => ["device"] }] })
    first.destroy!
    expect(described_class.pairs(giveaway)).to eq({})
  end

  it "survives accounts joined into one" do
    joined = participation
    joined.update!(flags: { "matches" => [{ "user_id" => joined.user_id, "by" => ["device"] }] })
    expect(described_class.pairs(giveaway)).to eq({})
  end
end
