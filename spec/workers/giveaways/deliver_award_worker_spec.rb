require "rails_helper"

RSpec.describe Giveaways::DeliverAwardWorker do
  let(:award) { create(:giveaway_award) }
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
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

  it "sends nothing for prizes that are held, taken back, or without an address" do
    %w[held revoked].each do |status|
      award.update!(status: status)
      run
    end
    award.update!(status: "delivered")
    award.user.update_columns(email: nil)
    run
    expect(deliveries).to be_empty
    expect(award.reload.delivery_emailed_at).to be_nil
  end

  it "writes once that a gift was won and once that it was sent, even if the first email is late" do
    award.item.update_columns(delivery: "manual")
    award.update!(status: "pending")
    2.times { run }
    expect(deliveries.sole.subject).to start_with("Your prize:")

    # Marked as sent while an email about the win is being sent, which then fails.
    award.reload.update!(delivery_emailed_at: nil)
    allow(GiveawayMailer).to receive(:award_pending) do
      GiveawayAward.where(id: award.id).update_all(status: "delivered", delivery_emailed_at: nil)
      described_class.new.perform(award.id)
      raise Net::ReadTimeout
    end
    expect { run }.to raise_error(Net::ReadTimeout)
    2.times { run }
    expect(deliveries.map(&:subject)).to match([/Your prize:/, /Your prize was sent:/])
  end

  describe "sending again" do
    it "sends one more email, however often it was asked for" do
      run
      first = award.reload.delivery_emailed_at
      2.times { described_class.queue_again(award) }
      expect { described_class.drain }.to change(deliveries, :size).by(1)
      expect(award.reload.delivery_emailed_at).to be > first
    end

    it "keeps the time of the last email when it fails, so the key still counts as emailed" do
      run
      first = award.reload.delivery_emailed_at
      described_class.queue_again(award)
      allow(GiveawayMailer).to receive(:award_delivered).and_raise(Net::ReadTimeout)
      expect { described_class.drain }.to raise_error(Net::ReadTimeout)
      expect(award.reload.delivery_emailed_at).to eq(first)
    end
  end

  describe "after the last try" do
    let(:failures) { GiveawayEvent.where(action: "winner_email_failed") }

    def give_up(*args)
      described_class.sidekiq_retries_exhausted_block.call({ "args" => args }, StandardError.new)
    end

    it "says nothing during the first day, when the email went out after all, or the prize is gone" do
      give_up(award.id)
      award.update_columns(created_at: 2.days.ago)
      award.update!(delivery_emailed_at: Time.current)
      give_up(award.id)
      award.update!(delivery_emailed_at: nil, status: "revoked")
      give_up(award.id)
      give_up(0)
      expect(failures).to be_empty
    end

    it "logs an email somebody asked for at once: the tick doesn't repeat it" do
      run
      give_up(award.id, award.reload.delivery_emailed_at.iso8601(6))
      expect(failures.sole).to have_attributes(giveaway_award_id: award.id, user_id: award.user_id)
      give_up(award.id, 1.day.ago.iso8601(6))
      expect(failures.count).to eq(1)
    end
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
    it "gets only the id, and only for a prize the winner was not emailed about" do
      expect { described_class.queue(award) }.to change(described_class.jobs, :size).by(1)
      expect(described_class.jobs.last["args"]).to eq([award.id])

      award.update!(delivery_emailed_at: Time.current)
      described_class.queue(award)
      described_class.queue(create(:giveaway_award, status: "held"))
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

    it "is given up once by two workers" do
      award.update_columns(created_at: 2.days.ago, delivered_at: 2.days.ago)
      threads = Array.new(2) do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            described_class.sidekiq_retries_exhausted_block.call({ "args" => [award.id] }, StandardError.new)
          end
        end
      end
      threads.each(&:join)
      expect(GiveawayEvent.where(giveaway_id: award.giveaway_id, action: "winner_email_failed").count).to eq(1)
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
