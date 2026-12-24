require "rails_helper"

RSpec.describe "Entering and leaving a raffle" do # rubocop:disable RSpec/DescribeClass
  let(:giveaway) { create(:giveaway, :raffle, :published) }
  let(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }
  let(:participation) { giveaway.participations.find_by(user: member) }
  let(:actions) { giveaway.events.order(:id).pluck(:action) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def enter(user = member, device: nil)
    fingerprint = Giveaways::Fingerprint.new(device: device)
    Giveaways::Sightings.record(user, fingerprint)
    Giveaways::Raffle::Enter.call(giveaway: giveaway, user: user, fingerprint: fingerprint)
  end

  def leave
    Giveaways::Raffle::Leave.call(giveaway: giveaway, user: member)
  end

  it "lets a winner enter again when the raffle was cancelled and published anew" do
    unit = create(:giveaway_unit, item: create(:giveaway_item, :manual, giveaway: giveaway))
    award = create(:giveaway_award, unit: unit, user: member, source: "draw", status: "pending")
    Giveaways::Cancel.call(giveaway: giveaway, actor: giveaway.created_by)
    Giveaways::Publish.call(giveaway: giveaway, actor: giveaway.created_by)
    giveaway.reload
    expect(enter.error).to be_nil
    expect(giveaway.entrants_without_prize.pluck(:user_id)).to eq([member.id])

    # Taken back for another reason, or without one.
    ["Rules", nil].each do |reason|
      award.reload.update!(revoke_reason: reason)
      leave
      expect(enter.error).to eq(:already_won)
      participation.update!(entered_at: Time.current)
      expect(giveaway.entrants_without_prize).to be_empty
    end
  end

  it "enters once, however often it is repeated" do
    expect(enter.error).to be_nil
    entered_at = participation.entered_at
    expect(entered_at).to be_present
    expect(enter.error).to be_nil
    expect(participation.reload.entered_at).to eq(entered_at)
    expect(giveaway.participations.entrants.pluck(:user_id)).to eq([member.id])
    expect(actions).to eq(%w[raffle_entered])
  end

  it "leaves and comes back, and keeps the participation" do
    enter
    2.times { expect(leave.error).to be_nil }
    expect(participation.entered_at).to be_nil
    expect(giveaway.participations.entrants).to be_empty
    enter
    expect(participation.reload.entered_at).to be_present
    expect(giveaway.participations.count).to eq(1)
    expect(actions).to eq(%w[raffle_entered raffle_left raffle_entered])
  end

  it "has nothing to leave for somebody who never entered" do
    expect(leave.error).to be_nil
    expect(giveaway.participations).to be_empty
    expect(actions).to be_empty
  end

  it "refuses with the same reasons as everywhere" do
    member.update_columns(reputation_score: 1)
    expect(enter).to have_attributes(error: :not_eligible, reason: :low_reputation)
    member.update_columns(reputation_score: 10)
    giveaway.update_columns(closes_at: 1.minute.ago)
    expect(enter).to have_attributes(error: :not_eligible, reason: :closed)
    expect(giveaway.participations).to be_empty
  end

  it "lets a member leave who couldn't enter any more, but nobody after the closing time" do
    enter
    member.update_columns(reputation_score: 1)
    expect(leave.error).to be_nil
    expect(participation.entered_at).to be_nil

    member.update_columns(reputation_score: 10)
    enter
    giveaway.update_columns(closes_at: 1.minute.ago)
    expect(leave).to have_attributes(error: :not_eligible, reason: :closed)
    expect(participation.reload.entered_at).to be_present
  end

  it "keeps a blocked member out, also after leaving" do
    enter
    leave
    participation.update!(blocked_at: Time.current)
    expect(enter.reason).to eq(:blocked)
    expect(participation.reload.entered_at).to be_nil
  end

  it "doesn't enter somebody who had a prize here, also when it was taken back" do
    award = create(:giveaway_award, unit: giveaway.units.sole, user: member)
    expect(enter.error).to eq(:already_won)
    award.update!(status: "revoked")
    expect(enter.error).to eq(:already_won)
    expect(giveaway.participations).to be_empty
  end

  it "notes what looks like a second account, and lets it in" do
    other = create(:user, reputation_score: 10, created_at: 1.year.ago)
    enter(other, device: "pc")
    expect(enter(member, device: "pc").error).to be_nil
    expect(participation.flags["matches"]).to match([include("user_id" => other.id, "by" => ["device"])])
  end
end
