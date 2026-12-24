require "rails_helper"

# Requests at the same moment, on separate database connections. These examples
# commit, so they delete what they create.
RSpec.describe "Simultaneous changes around the draw of a raffle" do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false

  let!(:creator) { create(:user) }
  let!(:giveaway) { create(:giveaway, :raffle, created_by: creator) }
  let!(:members) { create_list(:user, 4, reputation_score: 10, created_at: 1.year.ago) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  after do
    GiveawayEvent.where(giveaway_id: giveaway.id).or(GiveawayEvent.where(user_id: members.map(&:id))).delete_all
    [GiveawayAward, GiveawayParticipation, GiveawayUnit, GiveawayItem].each do |model|
      model.where(giveaway_id: giveaway.id).delete_all
    end
    Giveaway.where(id: giveaway.id).delete_all
    User.where(id: [creator.id, *members.map(&:id)]).find_each(&:destroy!)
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

  def prepare(keys:, entrants: members)
    create_list(:giveaway_unit, keys, item: create(:giveaway_item, giveaway: giveaway))
    giveaway.publish
    entrants.each { |user| enter(user) }
  end

  def enter(user)
    Giveaways::Raffle::Enter.call(giveaway: Giveaway.find(giveaway.id), user: user)
  end

  def leave(user)
    Giveaways::Raffle::Leave.call(giveaway: Giveaway.find(giveaway.id), user: user)
  end

  def draw(**options)
    Giveaways::Raffle::Draw.call(giveaway: Giveaway.find(giveaway.id), **options)
  end

  def close
    giveaway.update_columns(closes_at: 1.second.ago)
  end

  # What must be true after every race.
  def expect_consistent
    awards = giveaway.awards.current
    expect(awards.pluck(:user_id).uniq.size).to eq(awards.count)
    expect(giveaway.units.assigned.ids).to match_array(awards.pluck(:giveaway_unit_id))
  end

  it "draws once, whoever asks" do
    prepare(keys: 2)
    close
    results = together(*([-> { draw }] * 4))
    expect(results.map { |result| result.error.nil? }.tally).to eq({ true => 1, false => 3 })
    expect(giveaway.events.where(action: "raffle_drawn").count).to eq(1)
    expect(giveaway.awards.count).to eq(2)
    expect_consistent
  end

  it "draws the rest once when two people press the button" do
    prepare(keys: 1)
    close
    draw
    create(:giveaway_unit, item: giveaway.items.sole)
    results = together(*([-> { draw(actor: creator, expected_prizes: 1) }] * 2))
    expect(results.map(&:error)).to contain_exactly(nil, include("no prizes left"))
    expect(giveaway.awards.count).to eq(2)
    expect_consistent
  end

  it "lets nobody in or out once the draw has begun" do
    prepare(keys: 4, entrants: members.first(2))
    close_and_draw = lambda do
      close
      draw
    end
    result, entered, left = together(close_and_draw, -> { enter(members[2]) }, -> { leave(members[0]) })
    expected = [members[1].id]
    expected << members[2].id if entered.error.nil?
    expected << members[0].id if left.error
    expect(result.awards.map(&:user_id)).to match_array(expected)
    expect([entered, left].filter_map(&:reason).uniq - [:closed]).to be_empty
    expect_consistent
  end

  it "either draws or cancels" do
    prepare(keys: 2)
    close
    result, error = together(-> { draw },
                             -> { Giveaways::Cancel.call(giveaway: Giveaway.find(giveaway.id), actor: creator) })
    expect(error).to be_nil
    expect(giveaway.reload).to be_cancelled
    # Keys that were given stay given.
    expect(giveaway.awards.delivered.count).to eq(result.error ? 0 : 2)
    expect_consistent
  end

  it "doesn't lock up with accounts that are deleted meanwhile" do
    prepare(keys: 4)
    close
    # As Users::Delete does it: first the prizes, then the account.
    delete = lambda do |user|
      Giveaways::UserRemoval.call(user)
      User.find(user.id).destroy!
      nil
    end
    result, = together(-> { draw }, -> { delete.call(members[0]) }, -> { delete.call(members[1]) })
    expect(result.error).to be_nil
    expect(User.where(id: members.first(2).map(&:id))).to be_empty
    expect(giveaway.awards.where(user_id: members.last(2).map(&:id)).count).to eq(2)
    expect(giveaway.participations.pluck(:user_id)).to match_array(members.last(2).map(&:id))
    expect(giveaway.units.assigned.count).to eq(giveaway.awards.current.count)
  end

  it "gives one person one chance, whoever enters or is deleted during the draw" do
    giveaway.update!(duplicate_policy: "block")
    members.each { |user| Giveaways::Sightings.record(user, Giveaways::Fingerprint.new(device: "pc")) }
    prepare(keys: 4, entrants: members.first(3))
    delete = lambda do
      Giveaways::UserRemoval.call(members[2])
      User.find(members[2].id).destroy!
    end
    close_and_draw = lambda do
      close
      draw
    end
    result, = together(close_and_draw, -> { enter(members[3]) }, delete)
    expect(result.awards.map(&:user_id)).to eq([members[0].id])
    passed = giveaway.events.where(action: "claim_blocked").pluck(:user_id)
    expect(passed).to include(members[1].id)
    expect(passed.compact.uniq.size).to eq(passed.compact.size)
    expect_consistent
  end

  it "draws for the rest while a held win is decided" do
    prepare(keys: 1, entrants: members.first(2))
    members.first(2).each { |user| Giveaways::Sightings.record(user, Giveaways::Fingerprint.new(device: "pc")) }
    close
    held = draw.awards.sole
    expect(held).to be_held
    result, error = together(-> { draw(actor: creator) },
                             -> { Giveaways::Awards::Reject.call(award: held, actor: creator) })
    expect(error).to be_nil
    # Either too early for the prize that came back, or the other account wins it.
    expect(result.error || result.awards.map { |award| [award.user_id == held.user_id, award.status] })
      .to eq("There are no prizes left to draw.").or eq([[false, "delivered"]])
    expect_consistent
  end

  it "starts anew when a winner's account is locked for longer" do
    prepare(keys: 1, entrants: members.first(1))
    close
    locked = Queue.new
    deleting = lambda do
      User.transaction do
        User.lock.find(members.first.id)
        locked << true
        sleep 0.2
      end
    end
    drawing = lambda do
      locked.pop
      draw
    end
    expect(together(deleting, drawing).last.awards.map(&:user_id)).to eq([members.first.id])
    expect(giveaway.events.where(action: "raffle_drawn").count).to eq(1)
  end
end
