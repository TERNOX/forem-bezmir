require "rails_helper"

RSpec.describe Giveaways::RaffleSummaryWorker do
  let(:giveaway) { create(:giveaway, :raffle, title: "Winter & snow", notify_email: "team@example.com") }
  let(:item) { create(:giveaway_item, giveaway: giveaway, title: "Hades") }
  let(:deliveries) { ActionMailer::Base.deliveries }
  let(:text) { deliveries.last.text_part.decoded }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
  end

  def entrant
    user = create(:user, reputation_score: 10, created_at: 1.year.ago)
    create(:giveaway_participation, giveaway: giveaway, user: user, entered_at: Time.current)
    user
  end

  def draw(keys: 1)
    create_list(:giveaway_unit, keys, item: item)
    giveaway.publish
    giveaway.update_columns(closes_at: 1.minute.ago)
    Giveaways::Raffle::Draw.call(giveaway: giveaway).awards
  end

  def perform
    described_class.new.perform(giveaway.id)
  end

  it "tells how it ended, once, without keys and addresses" do
    3.times { entrant }
    awards = draw(keys: 2)
    3.times { perform }
    email = deliveries.sole
    expect(email).to have_attributes(to: ["team@example.com"], subject: "The raffle “Winter & snow” has been drawn")
    [text, email.html_part.decoded].each do |body|
      expect(body).to include("Entrants: 3.", "Winners: 2.", "nothing else to do",
                              *awards.map { |award| "@#{award.user.username}: “Hades”" },
                              "/admin/content_manager/giveaways/#{giveaway.id}")
      expect(body).not_to include(*giveaway.units.map(&:code), *awards.map { |award| award.user.email })
    end
    expect(giveaway.events.where(action: "raffle_summary_sent").count).to eq(1)
  end

  it "says what is left to do" do
    pair = Array.new(2) { entrant }
    pair.each { |user| Giveaways::Sightings.record(user, Giveaways::Fingerprint.new(device: "pc")) }
    card = create(:giveaway_item, :manual, giveaway: giveaway, title: "Card", position: -1)
    card.add_manual_units!(1, created_by: nil)
    draw(keys: 3)
    perform
    expect(text).to include("1 prize has to be checked", "1 prize has to be sent by hand", "2 prizes are left.",
                            "draw again for the rest")
    expect(text).not_to include("nothing else to do")
  end

  it "is sent also when nobody took part" do
    draw
    perform
    expect(text).to include("Entrants: 0.", "Winners: 0.", "1 prize is left.")
  end

  it "lists only the first ones of many" do
    stub_const("GiveawayMailer::LISTED", 2)
    3.times { entrant }
    draw(keys: 3)
    perform
    expect(text).to include("Winners: 3.", "And 1 more.")
  end

  it "comes again for the next draw time, about the new winners only" do
    first = entrant
    draw(keys: 2)
    perform
    giveaway.reload.update!(closes_at: 1.hour.from_now)
    second = entrant
    Timecop.travel(2.hours.from_now) do
      Giveaways::Raffle::Draw.call(giveaway: giveaway)
      2.times { perform }
    end
    expect(deliveries.size).to eq(2)
    expect(text).to include("Entrants: 1.", "@#{second.username}")
    expect(text).not_to include("@#{first.username}:")
  end

  it "is tried again when it could not be sent, by Sidekiq or by the tick" do
    draw
    allow(GiveawayMailer).to receive(:raffle_summary).and_raise(Net::OpenTimeout)
    expect { perform }.to raise_error(Net::OpenTimeout)
    expect(giveaway.events.where(action: "raffle_summary_sent")).to be_empty
    allow(GiveawayMailer).to receive(:raffle_summary).and_call_original

    queued = lambda do
      Sidekiq::Job.clear_all
      Giveaways::TickWorker.new.perform
      described_class.jobs.map { |job| job["args"].first }
    end
    expect(queued.call).to be_empty
    Timecop.travel(5.minutes.from_now) { expect(queued.call).to eq([giveaway.id]) }
    Timecop.travel(8.days.from_now) { expect(queued.call).to be_empty }
    perform
    Timecop.travel(5.minutes.from_now) { expect(queued.call).to be_empty }
  end

  it "stays silent without an address, without email, for a cancelled raffle and before the draw" do
    perform
    draw
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(false)
    perform
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    giveaway.update_columns(notify_email: nil, created_by_id: nil)
    perform
    giveaway.update_columns(notify_email: "team@example.com", status: "cancelled")
    perform
    expect(deliveries).to be_empty
    expect(giveaway.events.where(action: "raffle_summary_sent")).to be_empty
  end

  it "is written in every language of the site" do
    entrant
    draw(keys: 2)
    subjects = %w[uk en fr pt].map do |locale|
      allow(Settings::UserExperience).to receive(:default_locale).and_return(locale)
      email = GiveawayMailer.raffle_summary(giveaway.id)
      expect([email.text_part.decoded, email.html_part.decoded].join).not_to match(/translation missing|%\{/i)
      email.subject
    end
    expect(subjects.uniq.size).to eq(4)
  end
end
