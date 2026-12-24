require "rails_helper"

RSpec.describe Giveaways::TickWorker do
  let(:jobs) { Giveaways::DeliverAwardWorker.jobs.flat_map { |job| job["args"] } }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
  end

  it "queues emails that should have been sent by now" do
    missed = create(:giveaway_award, delivered_at: 10.minutes.ago)
    create(:giveaway_award, delivered_at: 1.minute.ago)
    create(:giveaway_award, delivered_at: 10.minutes.ago, delivery_emailed_at: 9.minutes.ago)
    create(:giveaway_award, delivered_at: 10.minutes.ago, status: "revoked")
    create(:giveaway_award, delivered_at: 10.minutes.ago, user: nil, recipient_label: "@deleted")
    described_class.new.perform
    expect(jobs).to eq([missed.id])
  end

  it "queues emails about gifts: to the winner, and to whoever sends them once the note has settled" do
    fresh = create(:giveaway_award, status: "pending")
    waiting = create(:giveaway_award, status: "pending", created_at: 10.minutes.ago, updated_at: 3.minutes.ago)
    told = create(:giveaway_award, status: "pending", created_at: 10.minutes.ago, updated_at: 3.minutes.ago,
                                   fulfilment_notified_at: 5.minutes.ago, delivery_emailed_at: 9.minutes.ago)
    described_class.new.perform
    expect(jobs).to eq([waiting.id])
    expect(Giveaways::FulfilmentNoticeWorker.jobs.flat_map { |job| job["args"] }).to eq([waiting.id])
    expect([fresh, told].map { |award| award.reload.status }).to all(eq("pending"))
  end

  it "queues no emails that can't go out: without a mail server or an address" do
    create(:giveaway_award, status: "pending", created_at: 10.minutes.ago, updated_at: 3.minutes.ago)
    held = create(:giveaway_award, status: "held")
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(false)
    Sidekiq::Job.clear_all
    described_class.new.perform
    expect(Sidekiq::Job.jobs).to be_empty

    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::Giveaways).to receive(:fulfilment_email).and_return(nil)
    held.giveaway.update_columns(created_by_id: nil)
    GiveawayAward.pending.sole.giveaway.update_columns(created_by_id: nil)
    described_class.new.perform
    expect(Sidekiq::Job.jobs.pluck("class").uniq).to eq(["Giveaways::DeliverAwardWorker"])
  end

  # What happens when every try fails: the tick queues a job, its tries fail, and
  # Sidekiq says that it was the last one. Every hour is enough here.
  describe "an email that never goes out" do
    let(:address) { "team@example.com" }

    def tick_for(hours)
      Array.new(hours) do |hour|
        Timecop.travel((hour + 1).hours.from_now) { fail_queued_jobs }
      end
    end

    def fail_queued_jobs
      Sidekiq::Job.clear_all
      described_class.new.perform
      Sidekiq::Job.jobs.each do |job|
        job["class"].constantize.sidekiq_retries_exhausted_block.call(job, Net::OpenTimeout.new)
      end.size
    end

    def failures
      GiveawayEvent.where("action LIKE '%_failed'").pluck(:action)
    end

    it "is given up after a day: to the winner" do
      award = create(:giveaway_award, delivered_at: 1.minute.ago)
      queued = tick_for(30)
      expect(queued.sum).to be_between(23, 25)
      expect(queued.last(4)).to all(eq(0))
      expect(failures).to eq(["winner_email_failed"])
      expect(Giveaways::EmailFailures.to_winners([award])).to eq(Set[award.id])

      Timecop.travel(31.hours.from_now) do
        Giveaways::Log.call("winner_email_requested", giveaway: award.giveaway, award: award)
        expect(tick_for(30).sum).to be_between(23, 25)
        expect(failures.size).to eq(2)
      end
    end

    it "is given up after a day: about a gift, until the settings or the note change" do
      award = create(:giveaway_award, status: "pending", delivery_emailed_at: Time.current)
      expect(tick_for(30).last(4)).to all(eq(0))
      expect(failures).to eq(["fulfilment_request_failed"])
      Timecop.travel(31.hours.from_now) do
        award.giveaway.update!(notify_email: address)
        expect(tick_for(1)).to eq([1])
      end
    end

    it "is given up after a day: about held prizes, until there is a new one" do
      award = create(:giveaway_award, status: "held")
      expect(tick_for(30).last(4)).to all(eq(0))
      expect(failures).to eq(["review_request_failed"])
      expect(Giveaways::EmailFailures.to_organizer?(award.giveaway)).to be(true)
      Timecop.travel(31.hours.from_now) do
        create(:giveaway_award, status: "held",
                                unit: create(:giveaway_unit, item: create(:giveaway_item, giveaway: award.giveaway)))
        expect(tick_for(1)).to eq([1])
      end
    end

    it "is given up after a day: about the end of a raffle" do
      create(:giveaway, :raffle, :published, notify_email: address)
        .update_columns(closes_at: 2.minutes.ago, drawn_at: 1.minute.ago, updated_at: 1.minute.ago)
      queued = tick_for(30)
      expect(queued.sum).to be_between(23, 25)
      expect(queued.last(4)).to all(eq(0))
      expect(failures).to eq(["raffle_summary_failed"])
    end

    it "still gets its tries when it had to wait for longer than that" do
      create(:giveaway_award, delivered_at: 3.days.ago, created_at: 3.days.ago)
      expect(tick_for(2)).to eq([1, 0])
      expect(failures).to eq(["winner_email_failed"])
    end
  end

  it "returns promised prizes of deleted accounts" do
    orphan = create(:giveaway_award, status: "pending", user: nil, recipient_label: "@deleted")
    described_class.new.perform
    expect(orphan.reload).to be_revoked
    expect(orphan.unit.reload).to be_available
  end

  it "does nothing while giveaways are switched off" do
    create(:giveaway_award, delivered_at: 10.minutes.ago)
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    described_class.new.perform
    expect(jobs).to be_empty
  end

  it "is in the schedule" do
    schedule = YAML.load_file(Rails.root.join("config/schedule.yml"))
    expect(schedule["giveaways_tick"]["class"]).to eq(described_class.name)
  end
end
