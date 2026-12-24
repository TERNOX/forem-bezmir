require "rails_helper"

# One person with several accounts, from the first card to the prize.
RSpec.describe "Second accounts in a giveaway pool" do # rubocop:disable RSpec/DescribeClass
  # Without holds: whoever has a prize keeps cards for a second one, and there would be
  # none left for the others.
  let(:giveaway) { create(:giveaway, base_awards: 2, extra_awards_delay_hours: 0, offer_hold_minutes: 0) }
  let(:first) { member("first") }
  let(:second) { member("second") }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    6.times { create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)) }
    giveaway.publish
  end

  def member(name, **attributes)
    create(:user, username: name, reputation_score: 10, created_at: 1.year.ago, comments_count: 5, **attributes)
  end

  # What the controller does for every request.
  def visit(user, device: nil, address: nil)
    fingerprint = Giveaways::Fingerprint.new(device: device, address: address)
    Giveaways::Sightings.record(user, fingerprint)
    fingerprint
  end

  def open_cards(user, **from)
    visit(user, **from)
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: user)
  end

  def take(user, **from)
    open_cards(user, **from)
    card = giveaway.participations.find_by(user: user).offer_item_ids.first
    Giveaways::Pool::Claim.call(giveaway: giveaway, user: user, item_id: card, fingerprint: visit(user, **from))
  end

  def by(award)
    award.signals["matches"]&.map { |match| [match["user_id"], match["by"]] }
  end

  it "holds the prize of the second account on one device: reserved, counted, nothing sent" do
    before = take(first, device: "pc").award
    Sidekiq::Job.clear_all
    award = take(second, device: "pc").award

    expect(award).to have_attributes(status: "held", delivered_at: nil, hold_reason: "device")
    expect(award.signals["matches"]).to eq([{ "user_id" => first.id, "award_id" => before.id, "by" => ["device"] }])
    expect(before.reload).to be_delivered
    expect(Giveaways::DeliverAwardWorker.jobs).to be_empty
    expect(Giveaways::RevealAward.call(award, second).error).to eq(:not_ready)
    expect([award.unit.reload.status, Giveaways::Pool::Allowance.new(giveaway, second, nil).awards_used])
      .to eq(["assigned", 1])
  end

  it "logs a held prize without hashes" do
    take(first, device: "pc")
    award = take(second, device: "pc").award
    event = giveaway.events.find_by(action: "award_held")
    expect(event).to have_attributes(giveaway_award_id: award.id, data: include("same" => "device"))
    expect(giveaway.events.map { |one| one.attributes.to_json }.join).not_to match(/\h{64}/)
  end

  it "holds a second account with the same mailbox" do
    first.update_columns(email: "olha.k@gmail.com")
    second.update_columns(email: "olhak+2@googlemail.com")
    take(first)
    expect(take(second).award).to have_attributes(status: "held", hold_reason: "email")
  end

  it "shows the account it is held for, also when there are more than it keeps" do
    stub_const("Giveaways::Signals::MAX_MATCHES", 1)
    third = member("third")
    [first, second].each { |user| take(user, device: user.username, address: "198.51.100.23") }
    giveaway.update!(hold_on_ip_match: true, base_awards: 3)

    seen = Array.new(2) do
      award = take(third, device: "tablet", address: "198.51.100.23").award
      expect(award).to be_held
      Giveaways::Awards::Approve.call(award: award, actor: giveaway.created_by)
      by(award).sole.first
    end
    expect(seen).to eq([first.id, second.id])
    expect(take(third, device: "tablet", address: "198.51.100.23").award).to be_delivered
  end

  it "does not hold for an address alone, unless told to" do
    take(first, device: "pc", address: "198.51.100.23")
    award = take(second, device: "phone", address: "198.51.100.23").award
    expect(award).to be_delivered
    expect(award.signals).to include("same_ip" => 1)
    expect(by(award)).to eq([[first.id, ["ip"]]])

    giveaway.update!(hold_on_ip_match: true)
    held = take(member("third"), address: "198.51.100.23").award
    expect(held).to have_attributes(status: "held", hold_reason: "ip")
  end

  it "gives the prize and only marks it when the giveaway says so" do
    giveaway.update!(duplicate_policy: "log", hold_on_ip_match: true)
    take(first, device: "pc", address: "198.51.100.23")
    award = take(second, device: "pc", address: "198.51.100.23").award
    expect(award).to have_attributes(status: "delivered", hold_reason: nil)
    expect(by(award)).to eq([[first.id, %w[device ip]]])
    expect(GiveawayAward.marked).to eq([award])
  end

  it "refuses when the giveaway says so, logged once, but never for an address alone" do
    giveaway.update!(duplicate_policy: "block", hold_on_ip_match: true)
    take(first, device: "pc", address: "198.51.100.23")
    2.times { expect(take(second, device: "pc")).to have_attributes(error: :duplicate_suspected, award: nil) }
    expect(giveaway.events.where(action: "claim_blocked").sole).to have_attributes(
      user_id: second.id, data: include("same" => "device", "as" => "@first"),
    )
    expect(giveaway.units.assigned.count).to eq(1)

    expect(take(member("third"), address: "198.51.100.23").award).to be_held
  end

  it "does not mind an account that only looked at its cards" do
    open_cards(first, device: "pc")
    award = take(second, device: "pc").award
    expect(award).to be_delivered
    expect(award.signals["matches"]).to eq([{ "user_id" => first.id, "award_id" => nil, "by" => ["device"] }])
    # Now it is the other one that comes second.
    expect(take(first, device: "pc").award).to be_held
  end

  it "remembers devices of earlier visits, also when the cookie is gone now" do
    take(first, device: "pc")
    open_cards(second, device: "pc")
    expect(take(second, device: "new cookie").award).to be_held
    expect(take(member("third")).award).to be_delivered
  end

  it "forgets addresses from before this giveaway" do
    Timecop.freeze(10.days.ago) { visit(second, address: "198.51.100.23") }
    take(first, address: "198.51.100.23")
    expect(take(second, address: "203.0.113.5").award.signals).to eq({})
  end

  it "never holds the first account, whatever the second one does" do
    take(first, device: "pc")
    take(second, device: "pc")
    award = take(first, device: "pc").award
    expect(award).to have_attributes(status: "delivered", slot: 2)
  end

  it "holds the second account again until somebody decides, and a third one because of a held prize" do
    before = take(first, device: "pc").award
    take(second, device: "pc")
    before.take_back!(reason: "test")
    third = member("third")
    expect(take(third, device: "pc").award).to be_held
    # Its own prize is only a claim so far: the third account's one counts.
    expect(take(second, device: "pc").award).to be_held
  end

  it "does not ask twice about two people a moderator has approved, in both directions" do
    before = take(first, device: "pc").award
    award = take(second, device: "pc").award
    Giveaways::Awards::Approve.call(award: award, actor: create(:user, :admin))
    expect(take(second, device: "pc").award).to have_attributes(status: "delivered", slot: 2)

    before.take_back!(reason: "test")
    expect(take(first, device: "pc").award).to be_delivered
    # Somebody new on that device is another question.
    expect(take(member("third"), device: "pc").award).to be_held
  end

  it "holds an approved member for somebody else" do
    take(first, device: "pc")
    take(member("third"), device: "phone")
    award = take(second, device: "pc").award
    Giveaways::Awards::Approve.call(award: award, actor: create(:user, :admin))
    held = take(second, device: "phone").award
    expect(held).to be_held
    expect(held.hold_reason).to eq("device")
  end

  context "when the first account is deleted" do
    def delete(user)
      Users::Delete.call(user)
    end

    it "still recognises the device, the mailbox and the address" do
      first.update_columns(email: "olha.k@gmail.com")
      kept = take(first, device: "pc", address: "198.51.100.23").award
      delete(first)

      award = take(second, device: "pc").award
      expect(award).to be_held
      expect(award.signals["matches"]).to eq([{ "user_id" => nil, "award_id" => kept.id, "by" => ["device"] }])
      expect(take(member("third", email: "olhak@gmail.com")).award).to be_held
      giveaway.update!(hold_on_ip_match: true)
      expect(take(member("fourth"), address: "198.51.100.23").award).to be_held
      expect(take(member("fifth"), device: "other", address: "203.0.113.5").award).to be_delivered
    end

    it "keeps an approval that was about it" do
      2.times { take(first, device: "pc") }
      award = take(second, device: "pc").award
      delete(first)
      Giveaways::Awards::Approve.call(award: award, actor: create(:user, :admin))
      expect(take(second, device: "pc").award).to be_delivered
    end

    it "does not count a prize that went back" do
      take(first, device: "pc").award.update!(status: "pending", delivered_at: nil)
      delete(first)
      expect(take(second, device: "pc").award).to be_delivered
    end
  end

  it "recognises the mailbox of a prize after the account got another address" do
    first.update_columns(email: "olha@example.com")
    take(first)
    first.update_columns(email: "new@example.com")
    second.update_columns(email: "olha+1@example.com")
    expect(take(second).award).to be_held
  end

  it "compares within one giveaway only" do
    take(first, device: "pc")
    other = create(:giveaway, :published)
    open = -> { Giveaways::Pool::EnsureOffer.call(giveaway: other, user: second) }
    open.call
    result = Giveaways::Pool::Claim.call(giveaway: other, user: second, item_id: other.items.sole.id,
                                         fingerprint: visit(second, device: "pc"))
    expect(result.award).to be_delivered
  end

  it "marks new and silent accounts without holding them" do
    giveaway.update!(require_account_before_start: false)
    silent = member("silent", created_at: 1.day.ago, comments_count: 0)
    late = member("late", created_at: 1.minute.from_now)
    expect(take(silent).award).to have_attributes(status: "delivered",
                                                  signals: { "new_account" => true, "no_activity" => true })
    expect(take(late).award.signals).to eq("new_account" => true, "joined_after_publish" => true)
    allow(Settings::Giveaways).to receive(:new_account_days).and_return(0)
    expect(take(member("newer", created_at: 1.hour.ago)).award.signals).to eq({})
  end
end
