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
      data: include("from" => "@#{removed.username}", "moved" => true)
    )
  end

  it "does not give a member two shares when both accounts have a prize" do
    own = award(keep)
    received = award(removed)
    promised = award(removed, "held", slot: 2)

    merge
    expect(giveaway.awards.where(user: keep)).to eq([own])
    expect(received.reload).to have_attributes(
      status: "delivered", user_id: nil, recipient_label: "@#{removed.username} (merged into @#{keep.username})",
    )
    expect(promised.reload).to be_revoked
    expect(promised.unit.reload).to be_available
  end

  it "moves the credits with the prizes they paid for, so that they can still come back" do
    paid = award(removed)
    [removed, keep].each { |user| Credit.add_to(user, 5) }
    Giveaways::Credits.spend(paid, 3)

    merge
    expect(keep.reload).to have_attributes(credits_count: 8, spent_credits_count: 3, unspent_credits_count: 5)
    expect(Credit.where(user_id: nil)).to be_empty
    Giveaways::Awards::Revoke.call(award: paid.reload, actor: admin, to_stock: true, known_handed_over: false)
    expect(keep.reload).to have_attributes(credits_count: 8, spent_credits_count: 0, unspent_credits_count: 8)
  end

  it "leaves no credits behind for a prize that did not move" do
    award(keep)
    paid = award(removed, "held")
    Credit.add_to(removed, 3)
    Giveaways::Credits.spend(paid, 3)

    merge
    expect(paid.reload).to have_attributes(status: "revoked", user_id: nil, paid_credits: 3)
    expect(Credit.count).to eq(0)
    expect(keep.reload.credits_count).to eq(0)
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

  it "keeps a ban, and the devices and addresses both were seen with" do
    now = Time.current.floor(6)
    see = lambda do |user, hash, first, last|
      GiveawaySighting.create!(user: user, kind: "device", value_hash: hash, first_seen_at: first, last_seen_at: last)
    end
    see.call(removed, "shared", now - 5.days, now - 3.days)
    see.call(keep, "shared", now - 4.days, now - 1.day)
    see.call(removed, "own", now - 2.days, now - 2.days)
    GiveawayBan.create!(user: removed, reason: "Many accounts")

    merge
    expect(GiveawayBan.sole).to have_attributes(user_id: keep.id, reason: "Many accounts")
    expect(GiveawaySighting.order(:value_hash).pluck(:user_id, :value_hash, :first_seen_at, :last_seen_at)).to eq(
      [[keep.id, "own", now - 2.days, now - 2.days], [keep.id, "shared", now - 5.days, now - 1.day]],
    )
  end

  it "keeps the ban of the account that stays when both are banned" do
    [keep, removed].each { |user| GiveawayBan.create!(user: user, reason: user.username) }
    merge
    expect(GiveawayBan.sole).to have_attributes(user_id: keep.id, reason: keep.username)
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
