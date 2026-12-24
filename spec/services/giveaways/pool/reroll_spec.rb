require "rails_helper"

RSpec.describe Giveaways::Pool::Reroll do
  let(:giveaway) { create(:giveaway, tiers: [{ min_reputation: 50, rerolls: 3, awards: 1 }]) }
  let(:member) { create(:user, reputation_score: 50, created_at: 1.year.ago) }
  let(:games_count) { 7 }
  let(:participation) { giveaway.participations.find_by(user: member) }
  let(:spent) { participation.reload.rerolls_used }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    games_count.times { create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)) }
    giveaway.publish
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: member)
  end

  def cards
    participation.reload.offer_item_ids
  end

  def reroll(seen = participation.reload.rerolls_used)
    described_class.call(giveaway: giveaway, user: member, rerolls_used: seen).error
  end

  it "brings three other games, unseen ones first, and charges for it" do
    first = cards
    expect(reroll).to be_nil
    second = cards
    expect(second.size).to eq(3)
    expect(second & first).to be_empty

    expect(reroll).to be_nil
    expect(cards & second).to be_empty
    expect(cards).to include(*(giveaway.items.ids - first - second))
    expect(spent).to eq(2)
    expect(GiveawayEvent.where(action: "rerolled").pluck(:data).pluck("number")).to eq([1, 2])
  end

  it "does nothing when the page is out of date: a double click costs one reroll" do
    expect(reroll(0)).to be_nil
    after_first = cards
    expect(reroll(0)).to be_nil
    expect(reroll(nil)).to be_nil
    expect(cards).to eq(after_first)
    expect(spent).to eq(1)
  end

  it "stops at the daily cap and goes on after midnight in Kyiv" do
    # 20:30 UTC is 22:30 in Kyiv, midnight is at 22:00 UTC.
    Timecop.freeze(Time.utc(2027, 1, 10, 20, 30)) do
      expect([reroll, reroll, reroll]).to eq([nil, nil, :no_rerolls])
    end
    Timecop.freeze(Time.utc(2027, 1, 10, 21, 59)) { expect(reroll).to eq(:no_rerolls) }
    Timecop.freeze(Time.utc(2027, 1, 10, 22, 0)) { expect([reroll, reroll]).to eq([nil, :no_rerolls]) }
    Timecop.freeze(Time.utc(2027, 1, 12, 12, 0)) { expect(reroll).to eq(:no_rerolls) }
    expect(spent).to eq(3)
  end

  it "starts the whole budget anew every day when the giveaway says so" do
    giveaway.update!(reroll_reset: "daily", reroll_daily_cap: 1)
    Timecop.freeze(Time.utc(2027, 1, 10, 12)) { expect(Array.new(4) { reroll }).to eq([nil, nil, nil, :no_rerolls]) }
    Timecop.freeze(Time.utc(2027, 1, 11, 12)) { expect(reroll).to be_nil }
  end

  it "follows the reputation of the moment" do
    member.update_columns(reputation_score: 49)
    expect(reroll).to eq(:no_rerolls)
    member.update_columns(reputation_score: 50)
    expect(reroll).to be_nil
  end

  it "is refused without an offer" do
    participation.update!(offer_item_ids: [])
    expect(reroll).to eq(:no_offer)
    participation.destroy!
    expect(described_class.call(giveaway: giveaway, user: member, rerolls_used: 0).error).to eq(:no_offer)
  end

  context "when there are no other games" do
    let(:games_count) { 3 }

    it "keeps the cards and charges nothing" do
      before = cards
      expect(reroll).to eq(:no_other_games)
      expect(cards).to eq(before)
      expect(spent).to eq(0)
    end
  end

  context "when only one other game is left" do
    let(:games_count) { 4 }

    it "brings it and keeps two of the current cards" do
      first = cards
      expect(reroll).to be_nil
      expect(cards.uniq.size).to eq(3)
      expect(cards - first).to eq(giveaway.items.ids - first)
    end

    it "doesn't keep a card that can't be taken any more" do
      gone = cards.first
      GiveawayUnit.where(giveaway_item_id: gone).update_all(status: "void")
      expect(reroll).to be_nil
      expect(cards).to match_array(giveaway.items.ids - [gone])
    end
  end

  it "is refused when the giveaway closes after the offer" do
    giveaway.update_columns(closes_at: 1.second.ago)
    expect(described_class.call(giveaway: giveaway, user: member, rerolls_used: 0))
      .to have_attributes(error: :not_eligible, reason: :closed)
    expect(spent).to eq(0)
  end
end
