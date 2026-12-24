require "rails_helper"

RSpec.describe Giveaways::Awards::Revoke do
  let(:admin) { create(:user, :admin) }
  let(:award) { create(:giveaway_award) }

  def revoke(to_stock: true, known: false, reason: nil, **options)
    described_class.call(award: award, actor: admin, to_stock: to_stock, known_handed_over: known, reason: reason,
                         **options)
  end

  it "puts an unseen key back and logs who did it and why" do
    expect(revoke(reason: " Two accounts ")).to be_nil
    expect(award.reload).to have_attributes(status: "revoked", revoked_by_id: admin.id, revoke_reason: "Two accounts")
    expect(award.unit.reload).to have_attributes(status: "available", assigned_at: nil)
    expect(GiveawayEvent.sole).to have_attributes(action: "award_revoked", actor_id: admin.id, user_id: award.user_id,
                                                  data: include("reason" => "Two accounts"))
  end

  it "can put the key aside for good" do
    revoke(to_stock: false)
    expect(award.unit.reload).to have_attributes(status: "void",
                                                 void_reason: "taken back from #{award.recipient_label}")
  end

  it "doesn't return a key the winner has seen or got by email since the page was opened" do
    [{ revealed_at: Time.current }, { revealed_at: nil, delivery_emailed_at: Time.current }].each do |change|
      GiveawayAward.where(id: award.id).update_all(change)
      expect(revoke).to include("since you opened this page")
      expect(award.reload).to be_delivered
      expect(award.unit.reload).to be_assigned
    end
    expect(revoke(known: true)).to be_nil
    expect(award.unit.reload).to be_available
  end

  it "treats a gift that was sent as handed over, and one that waits as not" do
    award.item.update_columns(delivery: "manual")
    award.update!(delivery_emailed_at: Time.current)
    expect(award).to be_handed_over
    award.update!(status: "pending")
    expect(award).not_to be_handed_over
    expect(revoke).to be_nil
  end

  it "does nothing the second time" do
    revoke
    award.unit.reload.give_to!(create(:user), source: "pick")
    expect(revoke(to_stock: false, known: true)).to include("already taken back by @#{admin.username}")
    expect(award.unit.reload).to be_assigned
    expect(GiveawayEvent.where(action: "award_revoked").count).to eq(1)
  end

  context "when the member paid for it" do
    let(:member) { award.user }

    before do
      Credit.add_to(member, 4)
      Giveaways::Credits.spend(award, 3)
    end

    it "gives the credits back, once" do
      expect(revoke).to be_nil
      expect(revoke).to include("already taken back")
      expect(Giveaways::Credits.balance(member)).to eq(4)
      expect(GiveawayEvent.where(action: "credits_refunded").sole.actor_id).to eq(admin.id)
    end

    it "keeps them when asked to, and writes that down" do
      expect(revoke(refund: false)).to be_nil
      expect(Giveaways::Credits.balance(member)).to eq(1)
      expect(GiveawayEvent.pluck(:action)).to match_array(%w[credits_spent award_revoked])
      expect(GiveawayEvent.find_by(action: "award_revoked").data).to include("credits" => "kept")
    end

    it "gives nothing back when the prize could not be taken back" do
      award.update!(revealed_at: Time.current)
      expect(revoke).to include("since you opened this page")
      expect(Giveaways::Credits.balance(member)).to eq(1)
    end
  end

  it "lets the member take another game" do
    giveaway = award.giveaway
    revoke
    allowance = Giveaways::Pool::Allowance.new(giveaway, award.user, GiveawayParticipation.new)
    expect(allowance).not_to be_limit_reached
  end
end
