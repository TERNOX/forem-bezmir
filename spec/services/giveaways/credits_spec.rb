require "rails_helper"

RSpec.describe Giveaways::Credits do
  let(:member) { create(:user) }
  let(:admin) { create(:user) }
  let(:award) { create(:giveaway_award, user: member) }

  # total, spent, unspent
  def counters(user = member)
    user.reload.slice(:credits_count, :spent_credits_count, :unspent_credits_count).values
  end

  def spend(cost, one = award)
    described_class.spend(one, cost)
  end

  before do
    award
    Credit.add_to(member, 5)
  end

  describe ".spend" do
    it "marks as many credits as the game costs, the oldest first, and logs it" do
      first = member.credits.order(:id).first(3)
      spend(3)
      expect(member.credits.spent).to match_array(first)
      expect(member.credits.spent).to all(have_attributes(purchase: award, spent_at: be_present))
      expect(counters).to eq([5, 3, 2])
      expect(award.reload.paid_credits).to eq(3)
      expect(GiveawayEvent.sole).to have_attributes(action: "credits_spent", user_id: member.id, actor_id: member.id,
                                                    giveaway_award_id: award.id, data: include("credits" => 3))
    end

    it "refuses when there are too few, whatever the counter says" do
      member.update_columns(unspent_credits_count: 100)
      create(:credit, organization: create(:organization))
      expect { Giveaway.transaction(requires_new: true) { spend(6) } }.to raise_error(described_class::NotEnough)
      expect(Credit.spent).to be_empty
      expect(award.reload.paid_credits).to eq(0)
    end

    it "repairs the counters, also of an account that is not valid any more" do
      member.update_columns(unspent_credits_count: 100, credits_count: 0, username: "")
      spend(5)
      expect(counters).to eq([5, 5, 0])
      expect(described_class.balance(member)).to eq(0)
    end
  end

  describe ".refund" do
    it "gives everything back once and remembers the price" do
      spend(3)
      2.times { described_class.refund([award], actor: admin) }
      expect(member.credits.unspent.where(purchase_id: nil, purchase_type: nil, spent_at: nil).count).to eq(5)
      expect(counters).to eq([5, 0, 5])
      expect(award.reload.paid_credits).to eq(3)
      refunds = GiveawayEvent.where(action: "credits_refunded")
      expect(refunds.sole).to have_attributes(user_id: member.id, actor_id: admin.id, data: include("credits" => 3))
    end

    it "gives everybody their own, and nothing for free prizes and deleted accounts" do
      other = create(:user)
      Credit.add_to(other, 4)
      paid = create(:giveaway_award, user: other)
      free = create(:giveaway_award, user: other)
      gone = create(:giveaway_award)
      spend(2)
      spend(4, paid)
      gone.update_columns(user_id: nil, paid_credits: 7)

      described_class.refund([paid, free, award, gone.reload], actor: admin)
      expect([counters, counters(other)]).to eq([[5, 0, 5], [4, 0, 4]])
      expect(GiveawayEvent.where(action: "credits_refunded").pluck(:giveaway_award_id))
        .to contain_exactly(award.id, paid.id)
    end

    it "does not touch what the member paid for something else" do
      create(:credit, user: member, spent: true, purchase: create(:giveaway_award, user: member))
      spend(1)
      described_class.refund([award], actor: admin)
      expect(counters).to eq([6, 1, 5])
    end
  end

  it "knows which prizes were taken back with their price" do
    kept = create(:giveaway_award, user: member)
    [award, kept].each do |one|
      spend(1, one)
      one.take_back!(reason: "test")
    end
    described_class.refund([award], actor: admin)
    expect(described_class.returned_ids([award, kept, create(:giveaway_award)])).to eq(Set[award.id])
  end
end
