require "rails_helper"

# Requests at the same moment, on separate database connections. These examples
# commit, so they delete what they create.
RSpec.describe "Simultaneous requests in a giveaway pool" do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false

  let!(:creator) { create(:user) }
  let!(:giveaway) { create(:giveaway, created_by: creator) }
  let!(:members) { create_list(:user, members_count, reputation_score: 10, created_at: 1.year.ago) }
  let(:members_count) { 2 }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  after do
    ids = Giveaway.where(created_by_id: creator.id).ids
    GiveawayEvent.where(giveaway_id: ids).delete_all
    [GiveawayAward, GiveawayParticipation, GiveawayUnit, GiveawayItem].each do |model|
      model.where(giveaway_id: ids).delete_all
    end
    Giveaway.where(id: ids).delete_all
    User.where(id: [creator.id, *members.map(&:id)]).find_each(&:destroy!)
  end

  def add_game(keys)
    item = create(:giveaway_item, giveaway: giveaway)
    create_list(:giveaway_unit, keys, item: item)
    item
  end

  def offer(user)
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: user)
  end

  def claim(user, item)
    Giveaways::Pool::Claim.call(giveaway: giveaway, user: user, item_id: item.id)
  end

  # Runs all jobs at once and returns their results.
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

  it "gives the last key to one of two members" do
    item = add_game(1)
    add_game(1)
    giveaway.publish
    members.each { |member| offer(member) }

    results = together(*members.map { |member| -> { claim(member, item) } })
    expect(results.map(&:error)).to contain_exactly(nil, :sold_out)
    expect(GiveawayAward.where(giveaway: giveaway).pluck(:giveaway_unit_id)).to eq(item.units.ids)
    loser = giveaway.participations.where.not(offer_item_ids: []).sole
    expect(loser.offer_item_ids).to eq(giveaway.items.ids - [item.id])
  end

  it "gives the last key to the one who waited when the faster request fails" do
    item = add_game(1)
    giveaway.publish
    offer(members.first)

    taken = Queue.new
    failing = lambda do
      GiveawayUnit.transaction do
        item.units.lock.sole.update!(status: "assigned")
        taken << true
        sleep 0.3
        raise ActiveRecord::Rollback
      end
    end
    waiting = lambda do
      taken.pop
      claim(members.first, item)
    end
    expect(together(failing, waiting).last.award).to be_present
  end

  context "with ten members" do
    let(:members_count) { 10 }

    it "gives three keys to three of them" do
      item = add_game(3)
      giveaway.publish
      members.each { |member| offer(member) }

      results = together(*members.map { |member| -> { claim(member, item) } })
      expect(results.map(&:error).tally).to eq({ nil => 3, :sold_out => 7 })
      awards = GiveawayAward.where(giveaway: giveaway)
      expect(awards.pluck(:giveaway_unit_id)).to match_array(item.units.ids)
      expect(awards.distinct.count(:user_id)).to eq(3)
      expect(item.units.assigned.count).to eq(3)
    end
  end

  it "gives one member one game, however the requests come" do
    items = Array.new(3) { add_game(5) }
    giveaway.publish
    member = members.first
    offer(member)

    results = together(*(items + items).map { |item| -> { claim(member, item) } })
    award = GiveawayAward.where(giveaway: giveaway).sole
    expect(results.filter_map(&:award).uniq).to eq([award])
    expect(results.map(&:error).tally).to eq({ nil => 2, :limit_reached => 4 })
    expect(giveaway.units.assigned.ids).to eq([award.giveaway_unit_id])
  end

  it "draws one offer and spends one reroll for parallel requests" do
    8.times { add_game(1) }
    giveaway.update!(base_rerolls: 2)
    giveaway.publish
    member = members.first

    expect(together(*Array.new(5) { -> { offer(member) } }).map(&:error)).to eq([nil] * 5)
    participation = giveaway.participations.sole
    expect(participation.seen_item_ids).to eq(participation.offer_item_ids)

    reroll = -> { Giveaways::Pool::Reroll.call(giveaway: giveaway, user: member, rerolls_used: 0).error }
    expect(together(*Array.new(5) { reroll })).to eq([nil] * 5)
    expect(participation.reload).to have_attributes(rerolls_used: 1, seen_item_ids: have_attributes(size: 6))
  end

  it "either joins two prizes or gives a key, never loses one" do
    keep = create(:giveaway_item, giveaway: giveaway, title: "Celeste")
    extra = create(:giveaway_item, giveaway: giveaway, title: "CELESTE")
    [keep, extra].each { |item| create(:giveaway_unit, item: item) }
    giveaway.publish
    members.each { |member| offer(member) }

    join = lambda do
      Giveaways::JoinItems.call(giveaway: Giveaway.find(giveaway.id), keep_id: keep.id, extra_id: extra.id,
                                actor: creator)
    end
    results = together(join, *members.map { |member| -> { claim(member, extra) } })
    expect(results.first).to eq(keep)
    awards = GiveawayAward.where(giveaway: giveaway).includes(:unit)
    expect(awards.map(&:giveaway_item_id).uniq - [keep.id]).to eq([])
    expect(awards.map { |award| award.unit.giveaway_item_id }.uniq - [keep.id]).to eq([])
    expect(giveaway.units.assigned.ids).to match_array(awards.map(&:giveaway_unit_id))
    expect(giveaway.units.count).to eq(2)
  end
end
