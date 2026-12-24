require "rails_helper"

RSpec.describe Giveaways::UserRemoval do
  let(:member) { create(:user) }
  let(:giveaway) { create(:giveaway) }

  def award(status, slot, in_giveaway = giveaway)
    unit = create(:giveaway_unit, item: create(:giveaway_item, giveaway: in_giveaway))
    create(:giveaway_award, unit: unit, user: member, status: status, slot: slot)
  end

  it "returns what was only promised and keeps what was received, with the name" do
    promised = [award("held", 1), award("pending", 2), award("pending", 1, create(:giveaway))]
    received = award("delivered", 3)
    create(:giveaway_participation, giveaway: giveaway, user: member)
    label = "@#{member.username}"

    Users::Delete.call(member)

    expect(User.exists?(member.id)).to be(false)
    expect(promised.map { |one| [one.reload.status, one.unit.reload.status, one.unit.assigned_at] })
      .to all(eq(["revoked", "available", nil]))
    expect(received.reload).to have_attributes(status: "delivered", user_id: nil, recipient_label: label)
    expect(received.unit.reload).to be_assigned
    expect(GiveawayParticipation.count).to eq(0)
    expect(giveaway.events.pluck(:action, :user_label)).to eq(
      [["award_revoked", label], ["award_revoked", label], ["user_removed", label]],
    )
    expect(giveaway.events.last.data).to include("returned" => 2, "kept" => 1)
  end

  it "does nothing without giveaway data" do
    expect { Users::Delete.call(member) }.not_to change(GiveawayEvent, :count)
    expect(User.exists?(member.id)).to be(false)
  end

  it "returns a game taken while the account was being deleted" do
    late = nil
    allow(EdgeCache::BustUser).to receive(:call) { late = award("pending", 1) }
    Users::Delete.call(member)
    expect(late.reload).to have_attributes(status: "revoked", user_id: nil)
    expect(late.unit.reload).to be_available
    expect(giveaway.events.sole.data).to include("recipient" => late.recipient_label)
  end

  it "leaves a banished member no promised prizes" do
    promised = award("held", 1)
    received = award("delivered", 2)
    Moderator::BanishUser.call(admin: create(:user, :super_admin), user: member)
    expect(promised.reload).to be_revoked
    expect(received.reload).to have_attributes(status: "delivered", user_id: member.id)
  end

  it "does not stop the deletion when a giveaway fails, and goes on with the others" do
    broken = award("pending", 1)
    fine = award("pending", 1, create(:giveaway))
    allow(Honeybadger).to receive(:notify)
    allow(Giveaways::Log).to receive(:call).and_wrap_original do |original, *args, **options|
      raise "no log" if options[:giveaway].id == giveaway.id

      original.call(*args, **options)
    end

    Users::Delete.call(member)
    expect(User.exists?(member.id)).to be(false)
    expect(fine.reload).to be_revoked
    expect(broken.reload).to have_attributes(status: "pending", user_id: nil)
    expect(broken.unit.reload).to be_assigned
    expect(Honeybadger).to have_received(:notify).twice

    allow(Giveaways::Log).to receive(:call).and_call_original
    described_class.return_orphans
    expect(broken.reload).to be_revoked
    expect(broken.unit.reload).to be_available
  end
end
