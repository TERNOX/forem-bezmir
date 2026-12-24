require "rails_helper"

RSpec.describe Giveaways::RefreshEmbedsWorker do
  let(:giveaway) { create(:giveaway, :published, title: "Old title", slug: "winter") }
  let(:address) { "https://#{Settings::General.app_domain}/giveaways/winter" }
  let(:article) do
    create(:article, body_markdown: "---\ntitle: A post\npublished: true\n---\n\nLook {% giveaway winter %}")
  end
  let(:comment) { create(:comment, commentable: article, body_markdown: "Here {% embed #{address} %}") }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    giveaway
    [article, comment].each { |record| SyncLiquidEmbedReferencesWorker.new.perform(record.class.name, record.id) }
  end

  it "shows the new title in posts and comments" do
    giveaway.update!(title: "New title")
    expect(described_class.jobs.pluck("args")).to eq([["winter"]])
    described_class.drain
    [article, comment].each do |record|
      expect(record.reload.processed_html).to include("New title")
      expect(record.processed_html).not_to include("Old title")
    end
  end

  it "finds a card whose address was typed in capitals" do
    shouting = create(:article, body_markdown: "---\ntitle: Loud\npublished: true\n---\n\n{% giveaway WINTER %}")
    SyncLiquidEmbedReferencesWorker.new.perform("Article", shouting.id)
    giveaway.update!(title: "New title")
    described_class.drain
    expect(shouting.reload.processed_html).to include("New title")
  end

  it "expires the cached thread of a comment and of a reply" do
    reply = create(:comment, commentable: article, parent: comment, body_markdown: "And {% giveaway winter %}")
    SyncLiquidEmbedReferencesWorker.new.perform("Comment", reply.id)
    LiquidEmbedReference.where(record: comment).delete_all
    comment.update_column(:updated_at, 1.day.ago)
    expect { described_class.new.perform("winter") }.to change { comment.reload.cache_key_with_version }

    LiquidEmbedReference.where(record: reply).delete_all
    SyncLiquidEmbedReferencesWorker.new.perform("Comment", comment.id)
    comment.update_column(:updated_at, 1.day.ago)
    expect { described_class.new.perform("winter") }.to change { comment.reload.cache_key_with_version }
  end

  it "renews the copy of a reply in notifications, under a new cache key" do
    reply = create(:comment, commentable: article, parent: comment, body_markdown: "And {% giveaway winter %}")
    SyncLiquidEmbedReferencesWorker.new.perform("Comment", reply.id)
    reply.update_column(:updated_at, 1.day.ago)
    notification = create(:notification, notifiable: reply, user: comment.user,
                                         json_data: { comment: Notifications.comment_data(reply) })
    giveaway.update!(title: "New title")

    expect do
      sidekiq_perform_enqueued_jobs(only: Notifications::UpdateWorker) { described_class.new.perform("winter") }
    end.to change { notification.reload.json_data.dig("comment", "updated_at") }
    expect(notification.json_data.dig("comment", "processed_html")).to include("New title")
  end

  {
    "is deleted" => ->(giveaway) { giveaway.destroy! },
    "moves to another address" => ->(giveaway) { giveaway.update!(slug: "spring") }
  }.each do |what, change|
    it "takes the dead link away when the giveaway #{what}" do
      change.call(Giveaway.find(giveaway.id))
      described_class.drain
      [article, comment].each do |record|
        expect(record.reload.processed_html).to include(I18n.t("liquid_tags.giveaway_tag.gone"))
        expect(record.processed_html).not_to include("/giveaways/winter")
      end
    end
  end

  it "is not needed for changes the card doesn't show" do
    giveaway.update!(min_reputation: 50, closes_at: 1.day.from_now, description_markdown: "Hello")
    expect(described_class.jobs).to be_empty
  end

  it "survives what was deleted meanwhile" do
    giveaway.update!(title: "New title")
    comment.delete
    expect { described_class.drain }.not_to raise_error
    expect { described_class.new.perform("unknown") }.not_to raise_error
  end
end
