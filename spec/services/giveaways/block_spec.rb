require "rails_helper"

RSpec.describe Giveaways::Block do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, reputation_score: 50, created_at: 1.year.ago) }
  let(:giveaway) { create(:giveaway, :published) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def offer
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: member)
  end

  it "keeps out also somebody who has not been here yet, until it is taken away" do
    2.times { described_class.add(giveaway: giveaway, user: member, actor: admin, reason: "Second account") }
    expect(giveaway.participations.sole).to have_attributes(user_id: member.id, blocked_by_id: admin.id,
                                                            blocked_reason: "Second account")
    expect(offer).to have_attributes(error: :not_eligible, reason: :blocked)

    2.times { described_class.remove(giveaway: giveaway, user: member, actor: admin) }
    expect(offer.error).to be_nil
    expect(giveaway.events.where(user: member).order(:id).pluck(:action).first(2))
      .to eq(%w[member_blocked member_unblocked])
  end
end
