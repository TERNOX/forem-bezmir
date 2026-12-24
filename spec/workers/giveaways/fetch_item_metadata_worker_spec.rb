require "rails_helper"

RSpec.describe Giveaways::FetchItemMetadataWorker, type: :worker do
  let(:giveaway) { create(:giveaway) }

  it "queues waiting prizes one after another, with nothing but the id" do
    items = create_list(:giveaway_item, 3, giveaway: giveaway)
    create(:giveaway_item, giveaway: giveaway, metadata_status: "failed")
    create(:giveaway_item)

    Timecop.freeze do
      described_class.queue_for(giveaway)
      expect(described_class.jobs.pluck("args")).to eq(items.map { |item| [item.id] })
      # The first one has no "at": it runs now.
      expect(described_class.jobs.map { |job| job["at"] && (job["at"] - Time.current.to_f).round }).to eq([nil, 2, 4])
    end
  end

  it "lets Sidekiq retry when Steam is unavailable, then marks the prize as failed" do
    item = create(:giveaway_item, giveaway: giveaway)
    allow(Giveaways::FetchItemMetadata).to receive(:call).and_raise(Steam::Store::Unavailable)
    expect { described_class.new.perform(item.id) }.to raise_error(Steam::Store::Unavailable)
    expect(item.reload.metadata_status).to eq("pending")

    expect(described_class.sidekiq_options["retry"]).to eq(5)
    described_class.sidekiq_retries_exhausted_block.call({ "args" => [item.id] }, StandardError.new)
    expect(item.reload.metadata_status).to eq("failed")
  end

  it "doesn't mark a prize that was settled meanwhile" do
    item = create(:giveaway_item, metadata_status: "skipped")
    described_class.sidekiq_retries_exhausted_block.call({ "args" => [item.id] }, StandardError.new)
    expect(item.reload.metadata_status).to eq("skipped")
  end

  it "ignores a deleted prize" do
    expect { described_class.new.perform(0) }.not_to raise_error
    item = create(:giveaway_item)
    allow(Giveaways::FetchItemMetadata).to receive(:call) do |prize|
      GiveawayItem.find(prize.id).destroy!
      prize.reload
    end
    expect { described_class.new.perform(item.id) }.not_to raise_error
  end
end
