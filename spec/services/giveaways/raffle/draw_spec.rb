require "rails_helper"

RSpec.describe Giveaways::Raffle::Draw do
  let(:giveaway) { create(:giveaway, :raffle) }
  let(:item) { create(:giveaway_item, giveaway: giveaway, title: "Hades") }
  let(:admin) { create(:user, :admin) }
  let(:drawn) { giveaway.events.where(action: "raffle_drawn").order(:id) }
  let(:winners) { giveaway.awards.current.pluck(:user_id) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def entrant(**attributes)
    user = create(:user, reputation_score: 10, created_at: 1.year.ago, **attributes)
    create(:giveaway_participation, giveaway: giveaway, user: user, entered_at: Time.current)
    user
  end

  # Accounts of one person: every next one shares a device only with the one before.
  def chain(*users)
    users.each_cons(2).with_index { |pair, number| share_device(*pair, name: "pc#{number}") }
  end

  def blocked
    giveaway.events.where(action: "claim_blocked").order(:user_id)
  end

  def reject(award)
    Giveaways::Awards::Reject.call(award: award, actor: admin)
  end

  def close(keys: 1)
    create_list(:giveaway_unit, keys, item: item)
    giveaway.publish || raise(giveaway.errors.full_messages.to_sentence)
    giveaway.update_columns(closes_at: 1.minute.ago)
  end

  def draw(**options)
    described_class.call(giveaway: Giveaway.find(giveaway.id), **options)
  end

  # Remembers a device for each of them.
  def share_device(*users, name: "pc")
    users.each { |user| Giveaways::Sightings.record(user, Giveaways::Fingerprint.new(device: name)) }
  end

  it "gives every prize to another entrant" do
    users = Array.new(5) { entrant }
    close(keys: 3)
    result = draw
    expect(result).to have_attributes(error: nil, left: 0)
    expect(result.awards.map(&:user)).to all(be_in(users))
    expect(winners.uniq.size).to eq(3)
    expect(giveaway.awards.pluck(:source, :status).uniq).to eq([%w[draw delivered]])
    expect(giveaway.units.assigned.count).to eq(3)
    expect(giveaway.reload.phase).to eq(:drawn)
    expect(drawn.sole.actor_id).to be_nil
    expect(drawn.sole.data)
      .to include("entrants" => 5, "eligible" => 5, "winners" => 3, "held" => 0, "left" => 0)
  end

  it "tells the winners, and whoever runs the raffle" do
    2.times { entrant }
    close(keys: 2)
    ids = draw.awards.map(&:id)
    expect(Giveaways::DeliverAwardWorker.jobs.map { |job| job["args"].first }).to match_array(ids)
    expect(Notifications::GiveawayAwardWorker.jobs.map { |job| job["args"].first(2) })
      .to match_array(ids.map { |id| [id, "won"] })
    expect(Giveaways::RaffleSummaryWorker.jobs.sole["args"]).to eq([giveaway.id])
  end

  it "takes the order of the draw from the given source of chance" do
    users = Array.new(6) { entrant }
    close(keys: 2)
    chosen = draw(random: Random.new(7)).awards.map(&:user_id)
    # Members come in the order of their participation.
    order = users.map(&:id).shuffle(random: Random.new(7))
    expect(chosen).to eq(order.first(2))
  end

  it "gives everybody the same chance" do
    users = Array.new(3) { entrant }
    close
    random = Random.new(1)
    counts = Hash.new(0)
    120.times do
      Giveaway.transaction do
        counts[draw(random: random).awards.sole.user_id] += 1
        raise ActiveRecord::Rollback
      end
    end
    expect(counts.keys).to match_array(users.map(&:id))
    expect(counts.values).to all(be_between(22, 60))
  end

  it "hands out the prizes in their order on the page" do
    last = create(:giveaway_item, giveaway: giveaway, title: "Second", position: 5)
    create(:giveaway_unit, item: last)
    item.update!(position: 1)
    2.times { entrant }
    close
    expect(draw.awards.map { |award| award.item.title }).to eq(%w[Hades Second])
  end

  it "leaves prizes that nobody can get, and ends all the same" do
    entrant
    close(keys: 3)
    expect(draw).to have_attributes(error: nil, left: 2, awards: have_attributes(size: 1))
    expect(giveaway.reload.phase).to eq(:drawn)
  end

  it "ends without entrants" do
    close
    expect(draw).to have_attributes(error: nil, left: 1, awards: [])
    expect(giveaway.reload.phase).to eq(:drawn)
    expect(drawn.sole.data).to include("entrants" => 0, "winners" => 0)
  end

  it "passes over everybody who may not take part" do
    lucky = entrant
    entrant.add_role(:suspended)
    entrant.add_role(:spam)
    entrant(confirmed_at: nil)
    entrant(reputation_score: 9)
    entrant(created_at: 1.minute.from_now)
    entrant.add_role(:admin)
    GiveawayBan.create!(user: entrant)
    giveaway.participations.find_by(user: entrant).update!(blocked_at: Time.current)
    giveaway.participations.find_by(user: entrant).update!(entered_at: nil)
    create(:giveaway_participation, giveaway: giveaway, user: giveaway.created_by, entered_at: Time.current)
    giveaway.created_by.update_columns(reputation_score: 50, created_at: 1.year.ago)
    giveaway.created_by.remove_role(:super_moderator)
    close(keys: 20)
    expect(draw.awards.map(&:user)).to eq([lucky])
  end

  it "gives a prize to send by hand, which then waits for somebody to send it" do
    item.update_columns(delivery: "manual")
    item.add_manual_units!(1, created_by: nil)
    winner = entrant
    giveaway.publish
    giveaway.update_columns(closes_at: 1.minute.ago)
    expect(draw.awards.sole).to have_attributes(user: winner, status: "pending")
  end

  describe "with two accounts of one person" do
    let!(:accounts) { Array.new(2) { entrant } }

    before { share_device(*accounts) }

    it "holds the only prize: two accounts had two chances" do
      close
      award = draw.awards.sole
      rival = accounts.detect { |user| user.id != award.user_id }
      expect(award).to have_attributes(status: "held", hold_reason: "device")
      expect(award.signals["matches"])
        .to eq([{ "user_id" => rival.id, "award_id" => nil, "by" => ["device"], "entrant" => true }])
      expect(drawn.sole.data).to include("winners" => 1, "held" => 1)
      expect(Giveaways::DuplicateReview.new(award).others.sole)
        .to have_attributes(user: rival, awards: [], rival: true, entry: be_present)
    end

    it "holds both prizes when both win" do
      close(keys: 2)
      expect(draw.awards.map(&:status)).to eq(%w[held held])
      expect(giveaway.events.where(action: "award_held").count).to eq(2)
    end

    it "holds a win for the mailbox too, but not for an account that is out of the raffle" do
      accounts.each { |user| GiveawaySighting.where(user: user).delete_all }
      accounts.first.update_columns(email: "olha.k@gmail.com")
      accounts.last.update_columns(email: "olhak+2@gmail.com")
      close
      Giveaway.transaction do
        expect(draw.awards.sole).to have_attributes(status: "held", hold_reason: "email")
        raise ActiveRecord::Rollback
      end
      giveaway.participations.find_by(user: accounts.first).update!(entered_at: nil)
      expect(draw.awards.sole).to have_attributes(status: "delivered", user: accounts.last)
    end

    it "doesn't hold a win because another entrant has the same address" do
      giveaway.update!(hold_on_ip_match: true)
      GiveawaySighting.delete_all
      close(keys: 2)
      accounts.each do |user|
        Giveaways::Sightings.record(user, Giveaways::Fingerprint.new(address: "198.51.100.23"))
      end
      expect(draw.awards.map(&:status)).to eq(%w[delivered held])
    end

    it "gives the prize to the other account after the first one was rejected" do
      close
      first = draw.awards.sole
      expect(reject(first)).to be_nil
      again = draw(actor: admin, expected_prizes: 1).awards.sole
      expect(again).to have_attributes(status: "delivered", user_id: (accounts.map(&:id) - [first.user_id]).sole)
    end

    it "doesn't hold the accounts for each other again once a moderator has approved one" do
      close
      expect(Giveaways::Awards::Approve.call(award: draw.awards.sole, actor: admin)).to be_nil
      create(:giveaway_unit, item: item)
      expect(draw(actor: admin).awards.sole).to be_delivered
      expect(winners).to match_array(accounts.map(&:id))
    end

    it "gives one person one chance when the giveaway refuses: to the account that entered first" do
      giveaway.update!(duplicate_policy: "block")
      third = entrant
      chain(accounts.last, third)
      stranger = entrant
      giveaway.participations.find_by(user: third).update!(entered_at: 1.day.ago)
      close(keys: 4)
      expect(draw).to have_attributes(left: 2, awards: have_attributes(size: 2))
      expect(winners).to contain_exactly(third.id, stranger.id)
      expect(blocked.pluck(:user_id)).to eq(accounts.map(&:id).sort)
      expect(blocked.map(&:data)).to all(include("same" => "device", "as" => "@#{third.username}"))
      expect(drawn.sole.data).to include("eligible" => 2, "second_accounts" => 2)
      expect(giveaway.awards.pluck(:status).uniq).to eq(["delivered"])

      # The next draw knows who has won, and doesn't log the same again.
      expect(draw(actor: admin).awards).to be_empty
      expect(blocked.count).to eq(2)
    end

    it "lets the next account of a person in when the first one may not take part" do
      giveaway.update!(duplicate_policy: "block")
      giveaway.participations.find_by(user: accounts.first).update!(entered_at: 1.day.ago)
      accounts.first.add_role(:suspended)
      close
      expect(draw.awards.sole.user).to eq(accounts.last)
      expect(blocked).to be_empty
    end

    it "remembers the account a prize was given to, also when it is deleted" do
      giveaway.update!(duplicate_policy: "block")
      close
      name = draw.awards.sole.recipient_label
      Users::Delete.call(User.find_by(username: name.delete_prefix("@")))
      create(:giveaway_unit, item: item)
      expect(draw(actor: admin).awards).to be_empty
      expect(blocked.sole.data).to include("as" => name)
    end

    it "treats accounts a moderator has told apart as two people, unless a third one joins them" do
      close
      Giveaways::Awards::Approve.call(award: draw.awards.sole, actor: admin)
      giveaway.update!(duplicate_policy: "block")
      create(:giveaway_unit, item: item)
      Giveaway.transaction do
        expect(draw(actor: admin).awards.size).to eq(1)
        raise ActiveRecord::Rollback
      end
      share_device(entrant)
      expect(draw(actor: admin).awards).to be_empty
      expect(blocked.count).to eq(2)
    end

    it "takes the next entrant instead when the giveaway refuses" do
      giveaway.update!(duplicate_policy: "block")
      stranger = entrant
      close(keys: 3)
      result = draw
      expect(result).to have_attributes(left: 1)
      expect(winners).to include(stranger.id)
      expect((winners & accounts.map(&:id)).size).to eq(1)
      expect(giveaway.events.where(action: "claim_blocked").sole.user_id)
        .to eq((accounts.map(&:id) - winners).sole)
    end

    it "only notes it when the giveaway says so" do
      giveaway.update!(duplicate_policy: "log")
      close(keys: 2)
      expect(draw.awards.map(&:status)).to eq(%w[delivered delivered])
      expect(giveaway.awards.order(:id).last.signals["matches"]).to be_present
    end
  end

  describe "when it may happen" do
    it "is not before the closing time, not in a pool, a draft, a cancelled one or while switched off" do
      entrant
      create(:giveaway_unit, item: item)
      expect(draw.error).to include("published raffle")
      giveaway.publish
      expect(draw.error).to include("can still enter")
      expect(draw(actor: admin).error).to include("can still enter")
      giveaway.update_columns(closes_at: 1.minute.ago)
      allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      expect(draw.error).to include("switched off")
      allow(Settings::Giveaways).to receive(:enabled).and_return(true)
      giveaway.update_columns(kind: "pool")
      expect(draw.error).to include("published raffle")
      giveaway.update_columns(kind: "raffle", status: "cancelled")
      expect(draw.error).to include("published raffle")
      expect([GiveawayAward.count, drawn.count, giveaway.reload.drawn_at]).to eq([0, 0, nil])
    end

    it "happens once by itself, also when prizes are left" do
      2.times { entrant }
      close
      draw
      create(:giveaway_unit, item: item)
      expect(draw.error).to include("already")
      expect(giveaway.awards.count).to eq(1)
      expect(drawn.count).to eq(1)
    end
  end

  describe "by hand" do
    it "gives the rest to entrants who had nothing, also not a prize that was taken back" do
      users = Array.new(3) { entrant }
      close
      first = draw.awards.sole
      ended = giveaway.reload.drawn_at
      Giveaways::Awards::Revoke.call(award: first, actor: admin, to_stock: true, known_handed_over: true)
      create(:giveaway_unit, item: item)
      Sidekiq::Job.clear_all

      result = draw(actor: admin, expected_prizes: 2)
      expect(result).to have_attributes(error: nil, left: 0, final: false)
      expect(result.awards.map(&:user_id)).to match_array(users.map(&:id) - [first.user_id])
      expect(giveaway.reload.drawn_at).to eq(ended)
      expect(drawn.last).to have_attributes(actor_id: admin.id, data: include("entrants" => 2, "winners" => 2))
      expect(Giveaways::RaffleSummaryWorker.jobs).to be_empty
    end

    it "does nothing when the number of prizes is not the one on the page, or none are left" do
      2.times { entrant }
      close
      draw
      expect(draw(actor: admin, expected_prizes: 1).error).to include("no prizes left")
      create_list(:giveaway_unit, 2, item: item)
      expect(draw(actor: admin, expected_prizes: 1).error).to include("number of prizes has changed")
      expect(giveaway.awards.count).to eq(1)
    end

    it "can be the first draw when the site is late" do
      entrant
      close
      expect(draw(actor: admin, expected_prizes: 1)).to have_attributes(error: nil, final: true)
      expect(giveaway.reload.phase).to eq(:drawn)
      expect(draw.error).to include("already")
    end
  end

  it "draws again for what is left when the closing time was moved to a later date" do
    first = entrant
    close(keys: 2)
    draw
    expect(giveaway.reload.update(closes_at: 1.hour.from_now)).to be(true)
    expect(giveaway.phase).to eq(:open)
    second = entrant
    Timecop.travel(2.hours.from_now) do
      expect(giveaway.reload.phase).to eq(:drawing)
      expect(draw).to have_attributes(left: 0, final: true)
      expect(giveaway.reload.phase).to eq(:drawn)
    end
    expect(winners).to eq([first.id, second.id])
  end

  it "gives nothing when it fails halfway" do
    3.times { entrant }
    close(keys: 3)
    calls = 0
    allow(Giveaways::Awards::Give).to receive(:call).and_wrap_original do |original, **options|
      raise "broken" if (calls += 1) == 3

      original.call(**options)
    end
    expect { draw }.to raise_error("broken")
    expect(GiveawayAward.count).to eq(0)
    expect(giveaway.units.assigned).to be_empty
    expect(giveaway.reload).to have_attributes(drawn_at: nil, phase: :drawing)
    expect(giveaway.events.count).to eq(0)
    expect(Giveaways::DeliverAwardWorker.jobs).to be_empty
  end

  it "tries again when a lock is taken" do
    entrant
    close
    allow(described_class).to receive(:new).and_wrap_original do |original, **options|
      original.call(**options).tap { |one| allow(one).to receive(:sleep) }
    end
    calls = 0
    allow(Giveaways::Awards::Give).to receive(:call).and_wrap_original do |original, **options|
      raise ActiveRecord::LockWaitTimeout if (calls += 1) == 1

      original.call(**options)
    end
    expect(draw.awards.size).to eq(1)
    expect(giveaway.awards.count).to eq(1)
  end

  it "asks as many questions for many second accounts as for a few" do
    giveaway.update!(duplicate_policy: "block")
    count = lambda do
      queries = 0
      ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, "sql.active_record") do
        Giveaway.transaction do
          draw
          raise ActiveRecord::Rollback
        end
      end
      queries
    end
    share_device(entrant, entrant, entrant)
    close
    count.call
    few = count.call
    share_device(*Array.new(12) { entrant })
    expect(count.call).to eq(few)
  end

  it "asks as many questions for many entrants as for a few" do
    count = lambda do
      queries = 0
      counter = lambda do |*, payload|
        queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:sql].include?("SAVEPOINT")
      end
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
        Giveaway.transaction do
          draw
          raise ActiveRecord::Rollback
        end
      end
      queries
    end
    3.times { entrant }
    close
    count.call
    few = count.call
    12.times { entrant }
    expect(count.call).to eq(few)
  end
end
