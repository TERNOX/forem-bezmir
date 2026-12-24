require "rails_helper"

RSpec.describe Giveaways::Pool::Claim do
  let(:giveaway) { create(:giveaway, tiers: [{ min_reputation: 50, rerolls: 1, awards: 2 }]) }
  let(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }
  let(:participation) { giveaway.participations.find_by(user: member) }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    5.times { create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)) }
    giveaway.publish
    offer
  end

  def offer
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: member)
  end

  def cards
    participation.reload.offer_item_ids
  end

  def claim(item_id = cards.first)
    described_class.call(giveaway: giveaway, user: member, item_id: item_id)
  end

  it "gives one key, clears the cards and logs it without the key" do
    item_id = cards.second
    result = claim(item_id)
    award = GiveawayAward.sole

    expect(result).to have_attributes(error: nil, award: award)
    expect(award).to have_attributes(user_id: member.id, giveaway_item_id: item_id, slot: 1, source: "pick",
                                     status: "delivered", recipient_label: "@#{member.username}")
    expect(award.delivered_at).to be_present
    expect(award.unit).to have_attributes(status: "assigned", giveaway_item_id: item_id)
    expect(giveaway.units.assigned.count).to eq(1)
    expect(cards).to eq([])
    event = giveaway.events.last
    expect(event).to have_attributes(action: "award_created", giveaway_award_id: award.id, user_id: member.id)
    expect(giveaway.events.map(&:attributes).to_s).not_to include(award.unit.code)
  end

  it "queues the email with the key, after the award is saved and with its id only" do
    outside = GiveawayAward.connection.open_transactions
    allow(Giveaways::DeliverAwardWorker).to receive(:perform_async).and_wrap_original do |original, id|
      expect(GiveawayAward.connection.open_transactions).to eq(outside)
      original.call(id)
    end
    award = claim.award
    expect(Giveaways::DeliverAwardWorker.jobs.pluck("args")).to eq([[award.id]])
  end

  it "gives the game even when the queue is down" do
    allow(Giveaways::DeliverAwardWorker).to receive(:perform_async).and_raise(Redis::CannotConnectError)
    expect(claim).to have_attributes(error: nil, award: GiveawayAward.sole)
  end

  it "leaves a prize sent by hand waiting" do
    GiveawayItem.where(id: cards).update_all(delivery: "manual")
    expect(claim.award).to have_attributes(status: "pending", delivered_at: nil)
  end

  it "answers a repeated request with the same award, whatever has changed since" do
    item_id = cards.first
    award = claim(item_id).award
    expect(claim(item_id)).to have_attributes(error: nil, award: award)

    giveaway.units.available.update_all(status: "void")
    expect(claim(item_id).award).to eq(award)
    giveaway.cancel
    expect(claim(item_id).award).to eq(award)
    expect(GiveawayAward.count).to eq(1)
  end

  it "refuses anything that is not on the member's screen" do
    not_shown = (giveaway.items.ids - cards).first
    foreign = create(:giveaway_unit).giveaway_item_id
    [not_shown, foreign, 0, nil, 10**30].each { |id| expect(claim(id).error).to eq(:not_offered) }
    participation.destroy!
    expect(described_class.call(giveaway: giveaway, user: member, item_id: not_shown).error).to eq(:not_offered)
    expect(GiveawayAward.count).to eq(0)
  end

  it "stops at one game" do
    _, second = cards
    claim
    expect(claim(second).error).to eq(:limit_reached)
    participation.update!(offer_item_ids: [second])
    expect(claim(second).error).to eq(:limit_reached)
    expect(GiveawayAward.count).to eq(1)
  end

  context "with enough reputation for two games" do
    before { member.update_columns(reputation_score: 50) }

    it "opens the second one a day after the start and keeps the other cards" do
      first, second, third = cards
      claim(first)
      expect(cards.last(2)).to eq([second, third])
      expect(cards.first).not_to be_in([first, second, third])

      expect(claim(second).error).to eq(:extra_not_open_yet)
      Timecop.freeze(giveaway.reload.published_at + 24.hours) do
        expect(claim(second).award.slot).to eq(2)
        expect(cards).to eq([])
        expect(claim(third).error).to eq(:limit_reached)
      end
    end

    it "fills the first free slot after an award was taken back" do
      giveaway.update!(extra_awards_delay_hours: 0)
      first = claim.award
      claim
      first.take_back!(reason: "test")
      offer
      expect(claim.award.slot).to eq(1)
      expect(member_slots).to eq([1, 2])
    end

    def member_slots
      giveaway.awards.current.where(user: member).pluck(:slot).sort
    end
  end

  context "when extra games cost credits" do
    before do
      giveaway.update!(credit_award_cost: 3, credit_awards_max: 1, extra_awards_delay_hours: 0)
      Credit.add_to(member, 5)
    end

    def buy(item_id = cards.first, cost: 3)
      described_class.call(giveaway: giveaway, user: member, item_id: item_id, pay: true, expected_cost: cost)
    end

    def balance
      Giveaways::Credits.balance(member)
    end

    it "sells one after the free one, and not more than allowed" do
      expect(claim.award.paid_credits).to eq(0)
      expect(cards.size).to eq(3)

      bought = buy.award
      expect(bought).to have_attributes(paid_credits: 3, slot: 2, status: "delivered")
      expect(member.credits.spent.pluck(:purchase_type, :purchase_id).uniq).to eq([["GiveawayAward", bought.id]])
      expect(member.reload.unspent_credits_count).to eq(2)
      expect(cards).to eq([])

      Credit.add_to(member, 5)
      participation.update!(offer_item_ids: [(giveaway.items.ids - giveaway.awards.pluck(:giveaway_item_id)).first])
      expect(buy.error).to eq(:limit_reached)
      expect(balance).to eq(7)
    end

    it "never charges without being told to" do
      claim
      expect(claim(cards.first)).to have_attributes(error: :limit_reached, award: nil)
      expect([giveaway.awards.count, balance]).to eq([1, 5])
    end

    it "gives a free game for free, also to a member who agreed to pay" do
      expect(buy.award.paid_credits).to eq(0)
      expect(balance).to eq(5)
    end

    it "charges once for a repeated request" do
      claim
      item_id = cards.first
      award = buy(item_id).award
      expect(buy(item_id)).to have_attributes(error: nil, award: award)
      expect(claim(item_id).award).to eq(award)
      expect(balance).to eq(2)
    end

    it "refuses another price than the member saw" do
      claim
      [2, 4, nil].each { |cost| expect(buy(cost: cost).error).to eq(:price_changed) }
      giveaway.update!(credit_award_cost: 4)
      expect(buy(cost: 3).error).to eq(:price_changed)
      expect(balance).to eq(5)
      expect(buy(cost: 4).award.paid_credits).to eq(4)
    end

    it "does nothing when there are too few credits, and keeps the cards" do
      claim
      giveaway.update!(credit_award_cost: 6)
      before = cards
      expect { expect(buy(cost: 6).error).to eq(:not_enough_credits) }.not_to change(GiveawayEvent, :count)
      expect(giveaway.units.assigned.count).to eq(1)
      expect([giveaway.awards.count, balance, cards]).to eq([1, 5, before])
      Credit.add_to(member, 1)
      expect(buy(before.first, cost: 6).award).to be_present
    end

    it "does not charge for a game that is gone or was never offered" do
      claim
      gone, second = cards
      GiveawayUnit.where(giveaway_item_id: gone).update_all(status: "void")
      expect(buy(gone).error).to eq(:sold_out)
      expect(buy(giveaway.awards.sole.giveaway_item_id - 1_000_000).error).to eq(:not_offered)
      giveaway.update!(extra_awards_delay_hours: 24)
      expect(buy(second).error).to eq(:extra_not_open_yet)
      member.update_columns(reputation_score: 0)
      expect(buy(second).error).to eq(:not_eligible)
      expect(balance).to eq(5)
    end

    it "does not charge when something breaks on the way" do
      claim
      allow(Giveaways::Log).to receive(:call).and_call_original
      allow(Giveaways::Log).to receive(:call).with("credits_spent", any_args).and_raise("no log")
      expect { buy }.to raise_error("no log")
      expect([giveaway.awards.count, balance, member.reload.unspent_credits_count]).to eq([1, 5, 5])
    end

    it "is over when the price is removed" do
      claim
      giveaway.update!(credit_award_cost: nil)
      expect(buy.error).to eq(:limit_reached)
      giveaway.update!(credit_award_cost: 3, credit_awards_max: 0)
      expect(buy.error).to eq(:limit_reached)
      expect(balance).to eq(5)
    end

    it "leaves the free game of a higher reputation to be taken later" do
      claim
      buy
      member.update_columns(reputation_score: 50)
      offer
      expect(claim.award.paid_credits).to eq(0)
      expect(giveaway.awards.count).to eq(3)
      expect(balance).to eq(2)
    end

    it "counts a game given by an admin as a free one" do
      admin = create(:user, :super_admin)
      Giveaways::Awards::Grant.call(giveaway: giveaway, actor: admin, username: member.username,
                                    item_id: (giveaway.items.ids - cards).first)
      expect(claim.error).to eq(:limit_reached)
      expect(buy.award.paid_credits).to eq(3)
    end

    it "sells nothing beyond the places a member has" do
      item = create(:giveaway_item, giveaway: giveaway)
      GiveawayAward::SLOTS.each do |slot|
        create(:giveaway_award, unit: create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)),
                                user: member, slot: slot, source: "grant")
      end
      participation.update!(offer_item_ids: [create(:giveaway_unit, item: item).giveaway_item_id])
      expect(buy.error).to eq(:limit_reached)
    end
  end

  it "brings other cards for free when somebody was faster" do
    first, second, third = cards
    GiveawayUnit.where(giveaway_item_id: first).update_all(status: "assigned")
    expect(claim(first).error).to eq(:sold_out)
    expect(cards.last(2)).to eq([second, third])
    expect(cards.first).not_to be_in([first, second, third])
    expect(participation.reload.rerolls_used).to eq(0)
  end

  it "treats a prize that was switched off, joined away or deleted as sold out" do
    first, second, third = cards
    GiveawayItem.find(first).update!(active: false)
    expect(claim(first).error).to eq(:sold_out)
    GiveawayItem.find(second).destroy!
    expect(claim(second).error).to eq(:sold_out)
    expect(cards).to include(third)
    expect(cards & [first, second]).to be_empty
  end

  it "says sold out, not closed, when it was the last game of all" do
    giveaway.units.update_all(status: "assigned")
    expect(claim.error).to eq(:sold_out)
    expect(cards).to eq([])
  end

  it "is refused when the giveaway closes or the member loses the right after the offer" do
    member.update_columns(reputation_score: 9)
    expect(claim).to have_attributes(error: :not_eligible, reason: :low_reputation)
    giveaway.update_columns(closes_at: 1.second.ago)
    expect(claim).to have_attributes(error: :not_eligible, reason: :closed)
    expect(giveaway.units.available.count).to eq(5)
  end

  it "undoes everything when a step fails" do
    before = cards
    allow(Giveaways::Log).to receive(:call).and_raise("no log")
    expect { claim }.to raise_error("no log")
    expect(GiveawayAward.count).to eq(0)
    expect(giveaway.units.available.count).to eq(5)
    expect(cards).to eq(before)
  end

  it "looks again when the database refuses a second award" do
    item_id = cards.first
    calls = 0
    allow(Giveaways::Pool::Allowance).to receive(:new).and_wrap_original do |original, *args|
      raise ActiveRecord::RecordNotUnique if (calls += 1) == 1

      original.call(*args)
    end
    expect(claim(item_id).award).to be_present
    expect(GiveawayAward.count).to eq(1)
  end
end
