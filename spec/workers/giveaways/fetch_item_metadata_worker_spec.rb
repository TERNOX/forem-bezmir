require "rails_helper"

RSpec.describe Giveaways::FetchItemMetadataWorker, type: :worker do
  let(:giveaway) { create(:giveaway) }

  def give_up(item, queued_at: Time.current.to_f)
    job = { "args" => [item.id], "created_at" => queued_at }
    described_class.sidekiq_retries_exhausted_block.call(job, StandardError.new)
  end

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
    give_up(item)
    expect(item.reload.metadata_status).to eq("failed")
  end

  it "searches again instead of giving up when the prize was changed after the job was queued" do
    item = create(:giveaway_item, title: "Steam app 504230", steam_app_id: 504_230)
    queued_at = Time.current.to_f
    item.update!(steam_app_id: 70)
    give_up(item, queued_at: queued_at)
    expect(item.reload.metadata_status).to eq("pending")
    expect(described_class.jobs.pluck("args")).to eq([[item.id]])

    give_up(item, queued_at: described_class.jobs.first["created_at"])
    expect(item.reload.metadata_status).to eq("failed")
    expect(described_class.jobs.size).to eq(1)
  end

  it "marks the prize as failed when only its title was found" do
    item = create(:giveaway_item, title: "Steam app 504230", steam_app_id: 504_230)
    queued_at = Time.current.to_f
    steam = instance_double(Steam::Store, app: Steam::Store::App.new(id: 504_230, title: "Celeste"))
    allow(steam).to receive(:download_image).and_raise(Steam::Store::Unavailable)
    expect { Giveaways::FetchItemMetadata.call(item, steam: steam) }.to raise_error(Steam::Store::Unavailable)

    give_up(item, queued_at: queued_at)
    expect(item.reload).to have_attributes(title: "Celeste", metadata_status: "failed")
  end

  it "doesn't mark a prize that was settled meanwhile" do
    item = create(:giveaway_item, metadata_status: "skipped")
    give_up(item)
    expect(item.reload.metadata_status).to eq("skipped")
    expect(described_class.jobs).to be_empty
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
