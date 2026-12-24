require "rails_helper"

RSpec.describe Giveaways::Eligibility do
  let(:giveaway) { create(:giveaway, :published, min_reputation: 10) }
  let(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def reason(user = member, participation: nil)
    described_class.call(Giveaway.find(giveaway.id), user && User.find(user.id), participation).reason
  end

  it "lets in a member at the minimum reputation" do
    expect(reason).to be_nil
  end

  it "names what is wrong with the giveaway before looking at the member" do
    member.update_columns(reputation_score: 0)
    {
      { status: "draft" } => :draft,
      { status: "cancelled" } => :cancelled,
      { status: "published", opens_at: 1.hour.from_now } => :upcoming,
      { opens_at: 2.hours.ago, closes_at: 1.hour.ago } => :closed,
      { closes_at: Time.current } => :closed,
      { closes_at: 1.hour.from_now } => :low_reputation
    }.each do |attributes, expected|
      giveaway.update_columns(attributes)
      expect(reason).to eq(expected), attributes.inspect
    end

    giveaway.units.update_all(status: "assigned")
    expect(reason).to eq(:exhausted)
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    expect(reason).to eq(:disabled)
  end

  it "calls a raffle past its draw time closed, drawn or not" do
    raffle = create(:giveaway, :raffle, :published)
    raffle.update_columns(closes_at: 1.minute.ago)
    expect(described_class.call(raffle, member, nil).reason).to eq(:closed)
    raffle.drawn_at = Time.current
    expect(described_class.call(raffle, member, nil).reason).to eq(:closed)
  end

  it "asks a visitor to sign in" do
    expect(reason(nil)).to eq(:sign_in)
  end

  it "gives the first reason that applies to the member" do
    participation = create(:giveaway_participation, giveaway: giveaway, user: member, blocked_at: Time.current)
    giveaway.update_columns(created_by_id: member.id, account_cutoff_at: 2.years.ago)
    member.add_role(:admin)
    member.add_role(:suspended)
    member.update_columns(confirmed_at: nil, reputation_score: 9)

    expect(reason(participation: participation)).to eq(:unconfirmed)
    member.update_columns(confirmed_at: 1.year.ago)
    expect(reason(participation: participation)).to eq(:restricted)
    member.remove_role(:suspended)
    expect(reason(participation: participation)).to eq(:blocked)
    participation.blocked_at = nil
    expect(reason(participation: participation)).to eq(:own_giveaway)
    giveaway.update_columns(created_by_id: nil)
    expect(reason(participation: participation)).to eq(:staff)
    member.remove_role(:admin)
    expect(reason(participation: participation)).to eq(:low_reputation)
    member.update_columns(reputation_score: 10)
    expect(reason(participation: participation)).to eq(:account_too_new)
    giveaway.update_columns(require_account_before_start: false)
    expect(reason(participation: participation)).to be_nil
  end

  it "selects members by the same rules, with the same number of queries for any number" do
    enter = ->(user) { create(:giveaway_participation, giveaway: giveaway, user: user, entered_at: Time.current) }
    enter.call(member)
    %i[suspended admin].each do |role|
      enter.call(create(:user, reputation_score: 10).tap { |user| user.add_role(role) })
    end
    enter.call(create(:user, reputation_score: 1))
    enter.call(create(:user, reputation_score: 10).tap { |user| GiveawayBan.create!(user: user) })
    enter.call(create(:user, reputation_score: 10)).update!(blocked_at: Time.current)
    User.where.not(id: member.id).update_all(created_at: 1.year.ago)

    all = giveaway.participations
    one_by_one = all.includes(:user).filter_map { |one| one.user if reason(one.user, participation: one).nil? }
    expect(described_class.select_members(giveaway, all)).to eq(one_by_one).and eq([member])

    queries = lambda do
      count = 0
      counter = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
        described_class.select_members(giveaway, all.reload)
      end
      count
    end
    few = queries.call
    5.times { enter.call(create(:user, reputation_score: 10, created_at: 1.year.ago)) }
    expect(queries.call).to eq(few)
  end

  it "puts a ban from all giveaways before a block in this one" do
    participation = create(:giveaway_participation, giveaway: giveaway, user: member, blocked_at: Time.current)
    ban = GiveawayBan.create!(user: member)
    expect(reason(participation: participation)).to eq(:banned)
    ban.destroy!
    expect(reason(participation: participation)).to eq(:blocked)
  end

  it "restricts spam, banished and flagged accounts, and accounts without an email" do
    member.update_columns(score: -1)
    expect(reason).to eq(:restricted)
    member.update_columns(score: 0, username: "spam_123")
    expect(reason).to eq(:restricted)
    member.update_columns(username: "fine", email: nil)
    expect(reason).to eq(:unconfirmed)
  end

  it "wants the account to be older than the cutoff, not just as old" do
    giveaway.update_columns(account_cutoff_at: member.reload.created_at)
    expect(reason).to eq(:account_too_new)
    giveaway.update_columns(account_cutoff_at: member.created_at + 1.second)
    expect(reason).to be_nil
  end

  it "lets staff in only when the giveaway allows it, and the creator never" do
    admin = create(:user, :admin, reputation_score: 10, created_at: 1.year.ago)
    expect(reason(admin)).to eq(:staff)
    giveaway.update_columns(allow_staff: true)
    expect(reason(admin)).to be_nil
    giveaway.update_columns(created_by_id: admin.id)
    expect(reason(admin)).to eq(:own_giveaway)

    # A moderator who creates giveaways sees only their own keys.
    moderator = create(:user, :tag_moderator, reputation_score: 10, created_at: 1.year.ago)
    giveaway.update_columns(allow_staff: false)
    expect(reason(moderator)).to be_nil
  end
end
