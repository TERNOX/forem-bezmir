require "rails_helper"

# Credits are spent, given back, added and removed at the same moment, on separate
# database connections. These examples commit, so they delete what they create.
RSpec.describe "Simultaneous changes of a member's credits" do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false

  let!(:creator) { create(:user) }
  let!(:admins) { create_list(:user, 2) }
  let!(:members) { create_list(:user, 2, reputation_score: 10, created_at: 1.year.ago) }
  let(:member) { members.first }
  let(:giveaways) { [] }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  after do
    ids = giveaways.map(&:id)
    users = [creator, *admins, *members].map(&:id)
    GiveawayEvent.where(giveaway_id: ids).delete_all
    [GiveawayAward, GiveawayParticipation, GiveawayUnit, GiveawayItem].each do |model|
      model.where(giveaway_id: ids).delete_all
    end
    Giveaway.where(id: ids).delete_all
    Credit.where(user_id: users).delete_all
    User.where(id: users).find_each(&:destroy!)
  end

  # A pool where everybody has had the free game, with cards on the screen.
  def pool(cost: 3, manual: false)
    giveaway = create(:giveaway, created_by: creator, credit_award_cost: cost, extra_awards_delay_hours: 0,
                                 notify_email: "sender@example.com")
    giveaways << giveaway
    create_list(:giveaway_item, 3, giveaway: giveaway).each { |item| create_list(:giveaway_unit, 3, item: item) }
    giveaway.publish || raise(giveaway.errors.full_messages.to_sentence)
    members.each do |user|
      create(:giveaway_award, unit: giveaway.items.first.units.available.first, user: user, source: "grant")
      Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: user)
    end
    giveaway.items.update_all(delivery: "manual") if manual
    giveaway
  end

  def buy(giveaway, user = member, card: 0)
    item_id = giveaway.participations.find_by(user_id: user.id).offer_item_ids[card]
    lambda do
      Giveaways::Pool::Claim.call(giveaway: giveaway, user: user, item_id: item_id, pay: true,
                                  expected_cost: giveaway.credit_award_cost)
    end
  end

  def together(*jobs)
    gate = Queue.new
    threads = jobs.map do |job|
      Thread.new do
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection { job.call }
      end
    end
    jobs.size.times { gate << true }
    threads.map(&:value)
  end

  def bought(giveaway, user = member)
    giveaway.awards.current.where(user_id: user.id).where.not(paid_credits: 0)
  end

  # The counters are always the truth about the rows, and every spent credit belongs
  # to a prize that cost it.
  def expect_balance(unspent, spent: 0, user: member)
    user.reload
    rows = Credit.where(user_id: user.id)
    expect([rows.unspent.count, rows.spent.count]).to eq([unspent, spent])
    expect(user).to have_attributes(unspent_credits_count: unspent, spent_credits_count: spent,
                                    credits_count: unspent + spent)
    paid = GiveawayAward.current.where(user_id: user.id).where.not(paid_credits: 0).pluck(:id, :paid_credits)
    expect(rows.spent.group(:purchase_id).count).to eq(paid.to_h)
  end

  it "sells one game in one of two giveaways when the credits are enough for one" do
    Credit.add_to(member, 5)
    first = pool
    second = pool
    results = together(buy(first), buy(second))
    expect(results.map(&:error)).to contain_exactly(nil, :not_enough_credits)
    expect(bought(first).count + bought(second).count).to eq(1)
    expect([first, second].sum { |giveaway| giveaway.units.assigned.count }).to eq(5)
    expect_balance(2, spent: 3)
  end

  it "sells both when the credits are enough for both" do
    Credit.add_to(member, 6)
    expect(together(buy(pool), buy(pool))).to all(have_attributes(error: nil, award: be_present))
    expect_balance(0, spent: 6)
  end

  it "charges once, however often the button is pressed" do
    Credit.add_to(member, 30)
    giveaway = pool
    results = together(*[0, 0, 0, 0, 1].map { |card| buy(giveaway, card: card) })
    award = bought(giveaway).sole
    expect(results.filter_map(&:award).uniq).to eq([award])
    expect(results.filter_map(&:error).uniq - [:limit_reached]).to eq([])
    expect_balance(27, spent: 3)
  end

  it "either sells a gift or cancels, and never keeps the credits for nothing" do
    Credit.add_to(member, 3)
    3.times do
      giveaway = pool(manual: true)
      result, = together(buy(giveaway), -> { Giveaways::Cancel.call(giveaway: giveaway, actor: admins.first) })
      expect(result.error).to be_nil.or eq(:not_eligible)
      expect(giveaway.reload).to be_cancelled
      expect(bought(giveaway)).to be_empty
      expect_balance(3)
    end
  end

  it "gives the credits back once when two admins take the prize back" do
    Credit.add_to(member, 5)
    award = buy(pool).call.award
    jobs = admins.map do |admin|
      lambda do
        Giveaways::Awards::Revoke.call(award: GiveawayAward.find(award.id), actor: admin, to_stock: true,
                                       known_handed_over: true)
      end
    end
    expect(together(*jobs).compact.sole).to include("already taken back")
    expect(GiveawayEvent.where(action: "credits_refunded", giveaway_award_id: award.id).count).to eq(1)
    expect_balance(5)
  end

  it "keeps the counters right while a badge and an admin add and remove credits" do
    Credit.add_to(member, 10)
    first = pool
    second = pool
    refunded = buy(first).call.award
    users = Array.new(3) { User.find(member.id) }
    together(
      buy(second),
      -> { Credit.add_to(users[0], 5) },
      -> { Credit.add_to(users[1], 7) },
      -> { Credit.remove_from(users[2], 2) },
      lambda do
        Giveaways::Awards::Revoke.call(award: refunded, actor: admins.first, to_stock: true, known_handed_over: true)
      end,
    )
    expect_balance(17, spent: 3)
  end

  # A lock on the credits alone would find too few of them after waiting.
  it "waits for another purchase and then finds the credits that are left" do
    Credit.add_to(member, 6)
    taken = Queue.new
    other = create(:giveaway_award, unit: pool.items.last.units.first, user: member, slot: 5)
    purchase = buy(pool)
    slow = lambda do
      Giveaway.transaction do
        Giveaways::Credits.spend(GiveawayAward.find(other.id), 3)
        taken << true
        sleep 0.4
      end
    end
    waiting = lambda do
      taken.pop
      purchase.call
    end
    expect(together(slow, waiting).last).to have_attributes(error: nil, award: be_present)
    expect_balance(0, spent: 6)
  end

  it "does not lock up when two giveaways of the same members are cancelled at once" do
    members.each { |user| Credit.add_to(user, 6) }
    both = Array.new(2) { pool(manual: true) }
    # Bought in the opposite order.
    [[both[0], members], [both[1], members.reverse]].each do |giveaway, users|
      users.each { |user| expect(buy(giveaway, user).call.award).to be_pending }
    end
    jobs = both.zip(admins).map { |one, admin| -> { Giveaways::Cancel.call(giveaway: one, actor: admin) } }
    expect(together(*jobs)).to eq([nil, nil])
    members.each { |user| expect_balance(6, user: user) }
  end

  it "does not get in the way when the account is deleted meanwhile" do
    Credit.add_to(member, 3)
    giveaway = pool
    result, = together(
      lambda do
        buy(giveaway).call
      rescue ActiveRecord::RecordNotFound
        :gone
      end,
      -> { Users::Delete.call(User.find(member.id)) },
    )
    expect(result).to eq(:gone).or have_attributes(class: Giveaways::MemberAction::Result)
    expect(User.exists?(member.id)).to be(false)
    expect(Credit.where(user_id: member.id)).to be_empty
    expect(Credit.where(purchase_id: giveaway.awards.ids, purchase_type: "GiveawayAward")).to be_empty
  end
end
