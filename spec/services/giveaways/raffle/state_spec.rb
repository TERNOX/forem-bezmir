require "rails_helper"

RSpec.describe Giveaways::Raffle::State do
  let(:giveaway) { create(:giveaway, :raffle, :published) }
  let(:member) { create(:user) }
  let(:drawn) { { closes_at: 2.hours.ago, drawn_at: 1.hour.ago } }

  def state(user = member)
    participation = user && giveaway.participations.find_by(user: user)
    described_class.call(Giveaway.find(giveaway.id), user, participation)
  end

  def enter(user = member, **attributes)
    create(:giveaway_participation, giveaway: giveaway, user: user, entered_at: Time.current, **attributes)
  end

  def award(user, **attributes)
    unit = create(:giveaway_unit, item: giveaway.items.sole)
    create(:giveaway_award, unit: unit, user: user, source: "draw", **attributes)
  end

  it "counts who takes part, without those who left or were blocked" do
    enter
    enter(create(:user), entered_at: nil)
    enter(create(:user), blocked_at: Time.current)
    expect(state).to include(entered: true, entrantsCount: 2 - 1, result: nil, winners: [], winnersMore: 0)
    expect(state(nil)).to include(entered: false, entrantsCount: 1, closesAt: giveaway.closes_at.iso8601)
  end

  it "says how it ended for the member" do
    giveaway.update_columns(drawn)
    expect(state[:result]).to be_nil
    enter
    expect(state[:result]).to eq(:lost)
    prize = award(member, status: "held")
    expect(state[:result]).to eq(:won)
    prize.update!(status: "revoked")
    expect(state[:result]).to eq(:taken_back)
    award(member, source: "grant")
    expect(state[:result]).to eq(:given)
  end

  it "forgets a prize that was taken back only because the raffle was cancelled, once it is open again" do
    enter
    giveaway.cancel
    prize = award(member, status: "revoked", revoke_reason: "giveaway_cancelled")
    expect(state[:result]).to eq(:taken_back)
    giveaway.publish
    expect(state[:result]).to be_nil
    prize.update!(revoke_reason: "Rules")
    expect(state[:result]).to eq(:taken_back)
  end

  it "doesn't say that a member lost while a new draw is ahead" do
    enter
    giveaway.update_columns(closes_at: 1.hour.from_now, drawn_at: 1.day.ago)
    expect(state[:result]).to be_nil
  end

  it "lists the winners in the order of the draw, without held prizes, when the giveaway shows them" do
    giveaway.update_columns(drawn)
    winners = create_list(:user, 3)
    winners.each { |user| award(user) }
    award(create(:user), status: "held")
    expect(state(nil)[:winners]).to eq(
      winners.map { |user| { username: user.username, path: user.path, title: giveaway.items.sole.title } },
    )
    stub_const("#{described_class}::WINNERS", 2)
    expect(state(nil)).to include(winners: have_attributes(size: 2), winnersMore: 1)
    giveaway.update_columns(show_winners: false)
    expect(state(nil)).to include(winners: [], winnersMore: 0)
  end
end
