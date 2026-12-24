require "rails_helper"

# Cards are kept for a member for a few minutes, so nobody takes a game while they are
# still thinking.
RSpec.describe "Cards kept for a member of a giveaway pool" do # rubocop:disable RSpec/DescribeClass
  include ActiveSupport::Testing::TimeHelpers

  let(:giveaway) { create(:giveaway, base_rerolls: 2) }
  let(:first) { member }
  let(:second) { member }
  let(:third) { member }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    freeze_time
  end

  def member
    create(:user, reputation_score: 10, created_at: 1.year.ago)
  end

  def add_games(count, keys: 1)
    items = create_list(:giveaway_item, count, giveaway: giveaway)
    items.each { |item| create_list(:giveaway_unit, keys, item: item) }
    giveaway.publish
    items.map(&:id)
  end

  # The error, or nil.
  def offer(user)
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: user).error
  end

  def reroll(user)
    Giveaways::Pool::Reroll.call(giveaway: giveaway, user: user,
                                 rerolls_used: participation(user).rerolls_used).error
  end

  def claim(user, item_id)
    Giveaways::Pool::Claim.call(giveaway: giveaway, user: user, item_id: item_id).error
  end

  def participation(user)
    giveaway.participations.find_by(user: user)
  end

  def cards(user)
    participation(user).offer_item_ids
  end

  def held_until(user)
    participation(user).offer_held_until
  end

  def state(user)
    Giveaways::MemberState.call(Giveaway.find(giveaway.id), user)
  end

  def pool(user)
    state(user)[:pool]
  end

  describe "drawing" do
    it "doesn't give a game that is kept for somebody else, and says when it may be free" do
      games = add_games(3)
      expect(offer(first)).to be_nil
      expect(cards(first)).to match_array(games)
      expect(pool(first)).to include(holdSeconds: 180, holdOver: false, busySeconds: nil, noOtherGames: true)

      travel 1.minute
      expect(offer(second)).to be_nil
      expect(cards(second)).to eq([])
      expect(held_until(second)).to be_nil
      expect(state(second)).to include(phase: :open, eligible: true)
      expect(pool(second)).to include(started: true, offer: [], offerStale: false, holdSeconds: nil, holdOver: false,
                                      busySeconds: 125, noOtherGames: true)
    end

    it "shows the one or two games that are left and adds more when they are free" do
      add_games(4)
      offer(first)
      offer(second)
      left = cards(second)
      expect(left).to eq(giveaway.items.ids - cards(first))
      expect(pool(second)).to include(offerStale: false, busySeconds: 185)

      travel 1.minute
      claim(first, cards(first).first)
      expect(pool(second)).to include(offerStale: true, busySeconds: nil)
      offer(second)
      expect(cards(second).first(1)).to eq(left)
      expect(cards(second).size).to eq(3)
      expect(held_until(second)).to eq(3.minutes.from_now)
    end

    it "keeps a game with two keys for two members" do
      games = add_games(3, keys: 2)
      [first, second, third].each { |user| offer(user) }
      expect([cards(first), cards(second)]).to all(match_array(games))
      expect(cards(third)).to eq([])
      expect(claim(first, games.first)).to be_nil
      expect(claim(second, games.first)).to be_nil
    end

    it "lets go when the time is over, a few seconds later than the page says" do
      games = add_games(3)
      offer(first)
      offer(second)
      travel 3.minutes + 4.seconds
      expect(pool(first)).to include(holdSeconds: nil, holdOver: true, offerStale: false)
      expect(pool(second)).to include(offerStale: false, busySeconds: 1)
      offer(second)
      expect(cards(second)).to eq([])

      travel 1.second
      expect(pool(second)).to include(offerStale: true)
      offer(second)
      expect(cards(second)).to match_array(games)
    end

    it "asks the database as often for many holds as for one" do
      add_games(3, keys: 8)
      offer(first)
      offer(second)
      count = lambda do
        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
        ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { pool(first) }
        queries
      end
      count.call
      before = count.call
      Array.new(4) { member }.each { |user| offer(user) }
      expect(count.call).to eq(before)
    end
  end

  describe "the time to choose" do
    it "is not renewed by a reload or by asking again" do
      games = add_games(3)
      offer(first)
      ends = held_until(first)
      expect(ends).to eq(3.minutes.from_now)

      travel 1.minute
      offer(first)
      expect(pool(first)).to include(holdSeconds: 120)
      travel 5.minutes
      expect { offer(first) }.not_to change(GiveawayEvent, :count)
      expect([held_until(first), cards(first).sort]).to eq([ends, games])
      expect(pool(first)).to include(holdSeconds: nil, holdOver: true, offerStale: false)
    end

    it "starts anew with other cards" do
      add_games(8)
      offer(first)
      travel 1.minute
      reroll(first)
      expect(held_until(first)).to eq(3.minutes.from_now)

      travel 1.minute
      GiveawayItem.find(cards(first).first).update!(active: false)
      offer(first)
      expect(held_until(first)).to eq(3.minutes.from_now)
    end

    it "is as long as the giveaway says" do
      giveaway.update!(offer_hold_minutes: 10)
      add_games(3)
      offer(first)
      expect(pool(first)).to include(holdSeconds: 600)
    end

    it "is over for everybody when it is switched off" do
      games = add_games(3)
      offer(first)
      giveaway.update!(offer_hold_minutes: 0)
      offer(second)
      expect(cards(second)).to match_array(games)
      expect(pool(first)).to include(holdSeconds: nil, holdOver: false, busySeconds: nil)
    end
  end

  describe "rerolling" do
    it "never brings a game that is kept for somebody else, and costs nothing then" do
      add_games(6)
      offer(first)
      offer(second)
      before = participation(second).attributes
      expect(reroll(second)).to eq(:others_busy)
      expect(participation(second).attributes).to eq(before)
      expect(pool(second)).to include(noOtherGames: true, busySeconds: 185, rerollsLeft: 2)
    end

    it "still says when there are no other games at all" do
      add_games(3)
      offer(first)
      expect(reroll(first)).to eq(:no_other_games)
      expect(pool(first)).to include(noOtherGames: true, busySeconds: nil)
    end

    it "frees the old cards at once" do
      old = add_games(3)
      offer(first)
      offer(second)
      expect(cards(second)).to eq([])

      fresh = add_games(3)
      expect(reroll(first)).to be_nil
      expect(cards(first)).to match_array(fresh)
      expect(pool(second)).to include(offerStale: true, busySeconds: nil)
      offer(second)
      expect(cards(second)).to match_array(old)
    end

    it "frees only the cards that are replaced" do
      old = add_games(3)
      offer(first)
      offer(second)
      add_games(1)
      reroll(first)
      released = old - cards(first)
      expect(released.size).to eq(1)
      offer(second)
      expect(cards(second)).to eq(released)
    end
  end

  describe "taking a game" do
    it "works in the last second" do
      games = add_games(3)
      offer(first)
      travel 3.minutes + 4.seconds
      offer(second)
      expect(claim(first, games.first)).to be_nil
    end

    it "works after the time is over while nobody else has the game" do
      games = add_games(3)
      offer(first)
      travel 1.hour
      expect(claim(first, games.first)).to be_nil
    end

    it "is refused after the time is over when the game is kept for somebody else" do
      games = add_games(4)
      offer(first)
      lost = cards(first)
      travel 4.minutes
      GiveawayParticipation.create!(giveaway: giveaway, user: second, offer_drawn_at: Time.current,
                                    offer_item_ids: lost, offer_held_until: 3.minutes.from_now)
      expect(pool(first)).to include(offerStale: true, offer: all(include(available: false)))

      expect(claim(first, lost.first)).to eq(:on_hold)
      expect(cards(first)).to eq(games - lost)
      expect(held_until(first)).to eq(3.minutes.from_now)
      expect(participation(first).rerolls_used).to eq(0)
      expect(claim(second, lost.first)).to be_nil
    end

    it "is refused as sold out when there is no key left" do
      add_games(4)
      offer(first)
      gone = cards(first).first
      GiveawayUnit.where(giveaway_item_id: gone).update_all(status: "assigned")
      travel 4.minutes
      expect(claim(first, gone)).to eq(:sold_out)
      expect(cards(first)).not_to include(gone)
      expect(held_until(first)).to eq(3.minutes.from_now)
    end

    it "frees the other cards at once" do
      games = add_games(3)
      offer(first)
      offer(second)
      claim(first, games.first)
      expect(held_until(first)).to be_nil
      offer(second)
      expect(cards(second)).to match_array(games.last(2))
    end

    it "keeps the rest, with new time, for a member who may take one more" do
      giveaway.update!(base_awards: 2, extra_awards_delay_hours: 0)
      games = add_games(3)
      offer(first)
      travel 1.minute
      claim(first, games.first)
      expect(cards(first)).to match_array(games.last(2))
      expect(held_until(first)).to eq(3.minutes.from_now)
      offer(second)
      expect(cards(second)).to eq([])

      claim(first, games.second)
      offer(second)
      expect(cards(second)).to eq(games.last(1))
    end

    it "is up to an admin all the same" do
      games = add_games(3)
      offer(first)
      admin = create(:user, :super_admin)
      _, error = Giveaways::Awards::Grant.call(giveaway: giveaway, actor: admin, username: second.username,
                                               item_id: games.first)
      expect(error).to be_nil
      GiveawayItem.find(games.second).update!(active: false)
      expect(claim(first, games.first)).to eq(:sold_out)
      expect(cards(first)).to eq(games.last(1))
    end
  end

  describe "a member who can't take a game yet" do
    it "keeps nothing while they wait for the next one, and starts once when they can" do
      giveaway.update!(base_awards: 2)
      add_games(4)
      offer(first)
      claim(first, cards(first).first)
      shown = cards(first)
      expect(shown.size).to eq(3)
      expect(pool(first)).to include(holdSeconds: nil, holdOver: false, busySeconds: nil, offerStale: false)

      offer(second)
      expect(cards(second)).to match_array(shown)
      expect(pool(first)).to include(offerStale: false, offer: all(include(available: true)))

      travel 24.hours
      expect(pool(first)).to include(offerStale: true)
      expect { offer(first) }.not_to change(GiveawayEvent, :count)
      expect([cards(first), held_until(first)]).to eq([shown, 3.minutes.from_now])
      expect(pool(first)).to include(offerStale: false, holdSeconds: 180)
    end

    it "replaces the cards that others are choosing from when the time starts" do
      giveaway.update!(base_awards: 2)
      add_games(7)
      offer(first)
      claim(first, cards(first).first)
      travel 24.hours
      wanted = cards(first).first
      GiveawayParticipation.create!(giveaway: giveaway, user: second, offer_drawn_at: Time.current,
                                    offer_item_ids: [wanted], offer_held_until: 3.minutes.from_now)
      offer(first)
      expect(cards(first).size).to eq(3)
      expect(cards(first)).not_to include(wanted)
    end

    it "keeps nothing while the member has too few credits" do
      giveaway.update!(credit_award_cost: 3, extra_awards_delay_hours: 0)
      add_games(4)
      Credit.add_to(first, 2)
      offer(first)
      claim(first, cards(first).first)
      expect(cards(first).size).to eq(3)
      expect(held_until(first)).to be_nil
      expect(pool(first)).to include(offerStale: false)

      Credit.add_to(first, 1)
      expect(pool(first)).to include(offerStale: true)
      offer(first)
      expect(pool(first)).to include(offerStale: false, holdSeconds: 180)
    end
  end

  context "when the giveaway doesn't keep cards" do
    it "shows the same last keys to everybody, and the faster one gets them" do
      giveaway.update!(offer_hold_minutes: 0)
      games = add_games(3)
      [first, second].each { |user| offer(user) }
      expect([cards(first), cards(second)]).to all(match_array(games))
      expect([held_until(first), held_until(second)]).to eq([nil, nil])
      expect(pool(second)).to include(offerStale: false, holdSeconds: nil, holdOver: false, busySeconds: nil)
      expect(claim(first, games.first)).to be_nil
      expect(claim(second, games.first)).to eq(:sold_out)
      expect(cards(second)).to match_array(games.last(2))
    end
  end
end
