require "rails_helper"

RSpec.describe Notifications::GiveawayAwardWorker, type: :worker do
  let(:award) { create(:giveaway_award) }

  it "makes the notification, and ignores an award that doesn't exist" do
    described_class.new.perform(award.id, "granted")
    described_class.new.perform(0, "granted")
    expect(Notification.pluck(:user_id, :action)).to eq([[award.user_id, "granted"]])
  end

  it "doesn't break the action when the queue is down" do
    allow(described_class).to receive(:perform_async).and_raise(Redis::CannotConnectError)
    allow(Honeybadger).to receive(:notify)
    expect { described_class.queue(award, "granted") }.not_to raise_error
    expect(Honeybadger).to have_received(:notify)
  end
end
