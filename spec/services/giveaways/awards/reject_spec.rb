require "rails_helper"

RSpec.describe Giveaways::Awards::Reject do
  let(:moderator) { create(:user) }
  let(:award) { create(:giveaway_award, status: "held") }
  let(:giveaway) { award.giveaway }
  let(:member) { award.user }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def reject(**options)
    described_class.call(award: award, actor: moderator, **options)
  end

  it "returns the prize, keeps the member out of this giveaway and tells them" do
    expect(reject).to be_nil
    expect(award.reload).to have_attributes(status: "revoked", revoke_reason: "not_approved",
                                            reviewed_by_id: moderator.id, revoked_by_id: moderator.id)
    expect(award.unit.reload).to be_available
    expect(giveaway.participations.sole).to have_attributes(user_id: member.id, blocked?: true)
    expect(GiveawayBan.count).to eq(0)
    expect(giveaway.events.pluck(:action)).to eq(%w[award_rejected member_blocked])
    expect(Notifications::GiveawayAwardWorker.jobs.pluck("args")).to eq([[award.id, "rejected"]])
    expect(Giveaways::DeliverAwardWorker.jobs).to be_empty
  end

  it "gives back the credits it cost, once" do
    Credit.add_to(member, 3)
    Giveaways::Credits.spend(award, 3)
    2.times { reject }
    expect(member.reload).to have_attributes(unspent_credits_count: 3, spent_credits_count: 0)
    expect(giveaway.events.where(action: "credits_refunded").count).to eq(1)
  end

  it "is done once" do
    reject
    expect(reject).to eq("This prize was already taken back by @#{moderator.username}.")
    expect(giveaway.events.count).to eq(2)
  end

  it "keeps what the moderator wrote, and bans from everything when asked, also a second time" do
    expect(reject(reason: " One account each, please. ", ban: true)).to be_nil
    expect(award.reload.revoke_reason).to eq("One account each, please.")
    expect(GiveawayBan.sole).to have_attributes(user_id: member.id, created_by_id: moderator.id)
    expect(GiveawayEvent.where(action: "member_banned").sole).to have_attributes(giveaway_id: nil, user_id: member.id)

    another = create(:giveaway_award, status: "held", user: member)
    expect(described_class.call(award: another, actor: moderator, ban: true)).to be_nil
    expect(another.reload).to be_revoked
    expect(GiveawayBan.count).to eq(1)
  end

  it "does not touch a prize that was already approved" do
    award.update!(status: "delivered", reviewed_by: moderator)
    expect(reject(ban: true)).to eq("This prize was already approved by @#{moderator.username}.")
    expect(award.reload).to be_delivered
    expect([GiveawayBan.count, GiveawayParticipation.count]).to eq([0, 0])
  end
end
