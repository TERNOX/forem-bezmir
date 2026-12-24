require "rails_helper"

RSpec.describe Giveaways::DrawRaffleWorker do
  let(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def raffle(closes_at: 1.minute.ago)
    create(:giveaway, :raffle, :published).tap do |giveaway|
      create(:giveaway_participation, giveaway: giveaway, user: member, entered_at: Time.current)
      giveaway.update_columns(closes_at: closes_at)
    end
  end

  def tick
    Giveaways::TickWorker.new.perform
    jobs = described_class.jobs.pluck("args")
    described_class.clear
    jobs.each do |args|
      described_class.new.perform(*args)
    rescue StandardError
      nil
    end
  end

  it "draws every raffle that is due, once" do
    due = raffle
    later = raffle(closes_at: 1.hour.from_now)
    3.times { tick }
    expect(due.awards.sole.user).to eq(member)
    expect(due.reload.phase).to eq(:drawn)
    expect(later.awards).to be_empty
    described_class.new.perform(later.id)
    described_class.new.perform(0)
    expect(later.reload.drawn_at).to be_nil
  end

  it "waits while giveaways are switched off and draws afterwards" do
    due = raffle(closes_at: 3.days.ago)
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    tick
    described_class.new.perform(due.id)
    expect(due.reload.drawn_at).to be_nil
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    tick
    expect(due.awards.count).to eq(1)
  end

  it "doesn't let a raffle that keeps failing stop the others, and tries it again" do
    broken = raffle(closes_at: 1.hour.ago)
    healthy = raffle
    allow(Giveaways::Raffle::Draw).to receive(:call).and_wrap_original do |original, giveaway:|
      raise "broken" if giveaway == broken

      original.call(giveaway: giveaway)
    end
    tick
    expect(healthy.awards.count).to eq(1)
    expect(broken.awards).to be_empty

    allow(Giveaways::Raffle::Draw).to receive(:call).and_call_original
    tick
    expect(broken.awards.count).to eq(1)
  end
end
