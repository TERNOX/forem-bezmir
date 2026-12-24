require "rails_helper"

RSpec.describe Giveaways::Cancel do
  let(:admin) { create(:user, :admin) }
  let(:giveaway) { create(:giveaway, :published) }

  def award(status)
    unit = create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
    create(:giveaway_award, unit: unit, status: status)
  end

  it "takes back what was not handed over and leaves the rest, once" do
    promised = [award("pending"), award("held")]
    received = award("delivered")
    2.times { expect(described_class.call(giveaway: giveaway, actor: admin)).to be_nil }

    expect(giveaway.reload).to be_cancelled
    expect(promised.map(&:reload)).to all(have_attributes(status: "revoked", revoke_reason: "giveaway_cancelled",
                                                          revoked_by_id: admin.id))
    expect(promised.map { |one| one.unit.reload.status }.uniq).to eq(["available"])
    expect(received.reload).to be_delivered
    expect(giveaway.events.order(:id).pluck(:action)).to eq(%w[award_revoked award_revoked giveaway_cancelled])
  end

  it "gives back the credits for prizes that were not handed over, and only for them" do
    awards = %w[pending held delivered].map { |status| award(status) }
    awards.each do |one|
      Credit.add_to(one.user, 3)
      Giveaways::Credits.spend(one, 2)
    end
    2.times { described_class.call(giveaway: giveaway, actor: admin) }
    expect(awards.map { |one| one.user.reload.unspent_credits_count }).to eq([3, 3, 1])
    expect(giveaway.events.where(action: "credits_refunded").pluck(:giveaway_award_id))
      .to match_array(awards.first(2).map(&:id))
  end
end
