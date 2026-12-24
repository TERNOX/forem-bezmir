require "rails_helper"

RSpec.describe Giveaways::TickWorker do
  let(:jobs) { Giveaways::DeliverAwardWorker.jobs.flat_map { |job| job["args"] } }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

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
