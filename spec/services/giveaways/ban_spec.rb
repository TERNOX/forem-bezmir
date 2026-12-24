require "rails_helper"

RSpec.describe Giveaways::Ban do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, reputation_score: 100, created_at: 1.year.ago) }
  let(:giveaway) { create(:giveaway, :published) }

  def reason
    Giveaways::Eligibility.user_reason(giveaway, member, nil)
  end

  it "keeps a member out of every giveaway until it is lifted, and logs both without a giveaway" do
    expect(reason).to be_nil
    expect(described_class.add(user: member, actor: admin, reason: " Three accounts ")).to be_nil
    expect(described_class.add(user: member, actor: admin)).to eq("@#{member.username} is already banned.")
    ban = GiveawayBan.sole
    expect(ban).to have_attributes(user_id: member.id, created_by_id: admin.id, reason: "Three accounts")
    expect(reason).to eq(:banned)

    2.times { described_class.lift(ban: ban, actor: admin) }
    expect(reason).to be_nil
    expect(GiveawayEvent.pluck(:action, :giveaway_id, :user_label)).to eq(
      [["member_banned", nil, "@#{member.username}"], ["member_unbanned", nil, "@#{member.username}"]],
    )
  end

  it "goes with the account, and stays when the admin's account goes" do
    described_class.add(user: member, actor: admin)
    Users::Delete.call(admin)
    expect(GiveawayBan.sole.created_by_id).to be_nil
    Users::Delete.call(member)
    expect(GiveawayBan.count).to eq(0)
  end
end
