require "rails_helper"

RSpec.describe Giveaways::UserMerge do
  let(:keep) { create(:user) }
  let(:removed) { create(:user) }
  let(:admin) { create(:user, :super_admin) }
  let(:giveaway) { create(:giveaway) }

  def award(user, status = "delivered", slot: 1)
    unit = create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
    create(:giveaway_award, unit: unit, user: user, status: status, slot: slot)
  end

  def merge
    Moderator::MergeUser.call(admin: admin, keep_user: keep, delete_user_id: removed.id)
    expect(User.exists?(removed.id)).to be(false)
  end

  it "moves awards, the participation and created giveaways" do
    awards = [award(removed), award(removed, "pending", slot: 2), award(removed, "revoked")]
    participation = create(:giveaway_participation, giveaway: giveaway, user: removed, rerolls_used: 2)
    award(keep, "revoked")
    created = create(:giveaway, created_by: removed)

    merge
    expect(awards.each(&:reload).map(&:status)).to eq(%w[delivered pending revoked])
    expect(awards.map { |one| [one.user_id, one.recipient_label] }.uniq).to eq([[keep.id, "@#{keep.username}"]])
    expect(participation.reload).to have_attributes(user_id: keep.id, rerolls_used: 2)
    expect(created.reload.created_by_id).to eq(keep.id)
    expect(GiveawayEvent.sole).to have_attributes(
      action: "user_merged", user_id: keep.id, actor_id: admin.id,
      data: include("from" => "@#{removed.username}", "moved" => true),
    )
  end

  it "does not give a member two shares when both accounts have a prize" do
    own = award(keep)
    received = award(removed)
    promised = award(removed, "held", slot: 2)

    merge
    expect(giveaway.awards.where(user: keep)).to eq([own])
    expect(received.reload).to have_attributes(
      status: "delivered", user_id: nil, recipient_label: "@#{removed.username} (merged into @#{keep.username})"
    )
    expect(promised.reload).to be_revoked
    expect(promised.unit.reload).to be_available
  end

  it "keeps a block and a raffle entry of the removed account" do
    to = create(:giveaway_participation, giveaway: giveaway, user: keep, rerolls_used: 1)
    create(:giveaway_participation, giveaway: giveaway, user: removed, entered_at: 1.day.ago,
                                    blocked_at: 1.day.ago, blocked_reason: "second account")
    merge
    expect(giveaway.participations.sole).to eq(to)
    expect(to.reload).to have_attributes(blocked_reason: "second account", rerolls_used: 1)
    expect([to.blocked_at, to.entered_at]).to all(be_present)
  end

  it "merges accounts without giveaway data, and despite a failure here" do
    allow(Honeybadger).to receive(:notify)
    received = award(removed)
    allow(Giveaways::Log).to receive(:call).and_raise("no log")
    merge
    expect(received.reload).to have_attributes(user_id: nil, recipient_label: "@#{removed.username}")
    expect(Honeybadger).to have_received(:notify).at_least(:once)
  end
end
