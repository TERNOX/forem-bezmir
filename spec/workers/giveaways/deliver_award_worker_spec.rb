require "rails_helper"

RSpec.describe Giveaways::DeliverAwardWorker do
  let(:award) { create(:giveaway_award) }
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
  end

  def run
    described_class.new.perform(award.id)
  end

  it "sends the email once and notes it" do
    expect { 2.times { run } }.to change(deliveries, :size).by(1)
    expect(award.reload.delivery_emailed_at).to be_present
    expect(GiveawayEvent.where(action: "winner_email_sent").sole.giveaway_award_id).to eq(award.id)
  end

  it "gives the claim back when sending fails, so that the next try can send it" do
    error = Net::SMTPServerBusy.new(nil, message: "busy")
    message = instance_double(ActionMailer::MessageDelivery)
    allow(message).to receive(:deliver_now).and_raise(error)
    allow(GiveawayMailer).to receive(:award_delivered).and_return(message)
    expect { run }.to raise_error(Net::SMTPServerBusy)
    expect(award.reload.delivery_emailed_at).to be_nil
    expect(GiveawayEvent.where(action: "winner_email_sent")).to be_empty

    allow(GiveawayMailer).to receive(:award_delivered).and_call_original
    expect { run }.to change(deliveries, :size).by(1)
  end

  it "gives the claim back when Sidekiq stops the job in the middle" do
    allow(GiveawayMailer).to receive(:award_delivered).and_raise(Sidekiq::Shutdown)
    expect { run }.to raise_error(Sidekiq::Shutdown)
    expect(award.reload.delivery_emailed_at).to be_nil
  end

  it "doesn't note an email when the prize was taken back after the claim" do
    allow(GiveawayMailer).to receive(:award_delivered).and_wrap_original do |original, id|
      GiveawayAward.where(id: id).update_all(status: "revoked")
      original.call(id)
    end
    expect { run }.not_to change(deliveries, :size)
    expect(GiveawayEvent.where(action: "winner_email_sent")).to be_empty
  end

  it "sends nothing for prizes without a key, taken back, or without an address" do
    %w[held pending revoked].each do |status|
      award.update!(status: status)
      run
    end
    award.update!(status: "delivered")
    award.item.update_columns(delivery: "manual")
    run
    award.item.update_columns(delivery: "key")
    award.user.update_columns(email: nil)
    run
    expect(deliveries).to be_empty
    expect(award.reload.delivery_emailed_at).to be_nil
  end

  it "waits while giveaways or the mail server are switched off" do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(false)
    run
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    run
    expect(award.reload.delivery_emailed_at).to be_nil
    expect(deliveries).to be_empty
  end

  describe ".queue" do
    it "gets only the id, and only for a key that was not emailed yet" do
      expect { described_class.queue(award) }.to change(described_class.jobs, :size).by(1)
      expect(described_class.jobs.last["args"]).to eq([award.id])

      award.update!(delivery_emailed_at: Time.current)
      described_class.queue(award)
      described_class.queue(create(:giveaway_award, status: "pending"))
      expect(described_class.jobs.size).to eq(1)
    end

    it "never raises: the prize is already given" do
      allow(described_class).to receive(:perform_async).and_raise(Redis::CannotConnectError)
      allow(Honeybadger).to receive(:notify)
      expect { described_class.queue(award) }.not_to raise_error
      expect(Honeybadger).to have_received(:notify)
    end
  end

  describe "at the same time" do
    self.use_transactional_tests = false

    let!(:award) { create(:giveaway_award) }

    after do
      giveaway = award.giveaway
      [GiveawayEvent, GiveawayAward, GiveawayUnit, GiveawayItem].each do |model|
        model.where(giveaway_id: giveaway.id).delete_all
      end
      giveaway.delete
      [award.user, giveaway.created_by].each(&:destroy!)
    end

    it "sends one email from five workers" do
      start = Concurrent::CountDownLatch.new
      allow(GiveawayMailer).to receive(:award_delivered).and_wrap_original do |original, id|
        sleep 0.2 # the others come while this one is sending
        original.call(id)
      end
      threads = Array.new(5) do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            start.wait
            described_class.new.perform(award.id)
          end
        end
      end
      start.count_down
      threads.each(&:join)
      expect(deliveries.size).to eq(1)
    end
  end
end
