require "rails_helper"

RSpec.describe Giveaways::ReviewNoticeWorker do
  let(:giveaway) { create(:giveaway, title: "Winter") }
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
  end

  def hold(**attributes)
    unit = create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
    create(:giveaway_award, unit: unit, status: "held", **attributes)
  end

  # What the tick queues is done at once.
  def tick
    Giveaways::TickWorker.new.perform
    described_class.jobs.pluck("args").each { |args| described_class.new.perform(*args) }
    Sidekiq::Job.clear_all
  end

  it "writes one email about all held prizes, and the next one an hour later" do
    awards = Array.new(3) { hold }
    2.times { tick }
    email = deliveries.sole
    expect(email).to have_attributes(to: [giveaway.created_by.email], subject: "3 prizes are waiting to be checked")
    text = email.text_part.decoded
    expect(text).to include("“Winter”", *awards.map { |award| "@#{award.user.username}" },
                            "/giveaways/awards?giveaway_id=#{giveaway.id}&state=held")
    expect(text).not_to include(*awards.map { |award| award.user.email }, *awards.map { |award| award.unit.code })
    expect(giveaway.events.sole).to have_attributes(action: "review_requested", data: include("prizes" => 3))

    late = hold
    tick
    expect(deliveries.size).to eq(1)
    Timecop.travel(61.minutes.from_now) { tick }
    expect(deliveries.last.subject).to eq("4 prizes are waiting to be checked")
    expect(late.reload.fulfilment_notified_at).to be_present
  end

  it "keeps the pause when the prizes of the last email are decided meanwhile" do
    approved = hold
    rejected = hold
    tick
    moderator = create(:user)
    Giveaways::Awards::Approve.call(award: approved, actor: moderator)
    Giveaways::Awards::Reject.call(award: rejected, actor: moderator)
    late = hold
    # A deleted giveaway in the log must not stop the others.
    create(:giveaway).tap { |other| Giveaways::Log.call("review_requested", giveaway: other) }.destroy!

    expect { tick }.not_to change { late.reload.fulfilment_notified_at }
    Timecop.travel(61.minutes.from_now) { tick }
    expect(late.reload.fulfilment_notified_at).to be_present
  end

  it "goes to the address of the giveaway first, then the creator, then the settings" do
    hold
    giveaway.update!(notify_email: "team@example.com")
    tick
    expect(deliveries.last.to).to eq(["team@example.com"])

    giveaway.update!(notify_email: nil, created_by: nil)
    hold
    allow(Settings::Giveaways).to receive(:fulfilment_email).and_return("spare@example.com")
    Timecop.travel(2.hours.from_now) { tick }
    expect(deliveries.last.to).to eq(["spare@example.com"])
  end

  it "tries again when the email could not be sent" do
    award = hold
    allow(GiveawayMailer).to receive(:review_needed).and_raise(Net::OpenTimeout)
    expect { described_class.new.perform(giveaway.id) }.to raise_error(Net::OpenTimeout)
    expect(award.reload.fulfilment_notified_at).to be_nil
    expect(GiveawayEvent.count).to eq(0)
  end

  it "tries for another day when one more prize is held after it gave up" do
    exhausted = described_class.sidekiq_retries_exhausted_block
    give_up = -> { exhausted.call({ "args" => [giveaway.id] }, StandardError.new) }
    failures = giveaway.events.where(action: "review_request_failed")
    hold
    Timecop.travel(25.hours.from_now) do
      give_up.call
      expect(failures.count).to eq(1)
      hold
      give_up.call
      expect(failures.count).to eq(1)
      expect(Giveaways::EmailFailures.about_reviews([giveaway])).to be_empty
    end
    Timecop.travel(50.hours.from_now) { give_up.call }
    expect(failures.count).to eq(2)
  end

  it "has nothing to say about prizes that are decided or belong to nobody" do
    hold(user: nil, recipient_label: "@deleted")
    hold.update!(status: "delivered")
    described_class.new.perform(giveaway.id)
    described_class.new.perform(0)
    expect(deliveries).to be_empty
  end

  it "lists only the first ones of many" do
    stub_const("GiveawayMailer::LISTED", 2)
    3.times { hold }
    tick
    expect(deliveries.sole.text_part.decoded).to include("And 1 more prize.")
  end
end
