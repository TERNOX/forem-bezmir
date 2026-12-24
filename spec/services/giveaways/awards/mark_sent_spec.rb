require "rails_helper"

RSpec.describe Giveaways::Awards::MarkSent do
  let(:admin) { create(:user, :admin) }
  let(:award) do
    item = create(:giveaway_item, :manual, title: "Card")
    item.add_manual_units!(1, created_by: nil)
    create(:giveaway_award, unit: item.units.sole, status: "pending", delivery_emailed_at: 1.hour.ago)
  end
  let(:jobs) { Giveaways::DeliverAwardWorker.jobs.pluck("args") }

  def mark(text: nil, note_version: award.note_version, actor: admin)
    described_class.call(award: award, actor: actor, text: text, note_version: note_version)
  end

  it "keeps the text encrypted, logs without it and has the winner emailed" do
    expect(mark(text: " CODE-123\r\nEnjoy! ")).to be_nil
    expect(award.reload).to have_attributes(status: "delivered", fulfilled_by_id: admin.id,
                                            admin_message: "CODE-123\nEnjoy!", delivery_emailed_at: nil)
    expect(award.encrypted_admin_message).not_to include("CODE-123")
    expect(award.inspect).not_to include(award.encrypted_admin_message)
    event = GiveawayEvent.find_by!(action: "gift_sent")
    expect(event).to have_attributes(user_id: award.user_id, actor_id: admin.id,
                                     data: include("how" => "through the site"))
    expect(event.attributes.to_s).not_to include("CODE-123")
    expect(jobs).to eq([[award.id]])
  end

  it "needs no text when the gift was sent from a mailbox" do
    expect(mark).to be_nil
    expect(award.reload).to have_attributes(status: "delivered", encrypted_admin_message: nil)
  end

  it "does it once: the second person learns that it was sent already" do
    mark(text: "FIRST")
    answer = mark(text: "SECOND", actor: create(:user, :admin))
    expect(answer).to include("already marked as sent by @#{admin.username}")
    expect(award.reload.admin_message).to eq("FIRST")
    expect(jobs.size).to eq(1)
  end

  it "refuses when the winner has changed the note since the page was opened" do
    version = award.note_version
    GiveawayAward.where(id: award.id).update_all(winner_note: "Another address")
    expect(mark(note_version: version)).to include("changed the note")
    expect(award.reload).to be_pending
  end

  it "refuses prizes that are taken back, held or without an owner, and long texts" do
    expect(mark(text: "x" * 2001)).to include("too long")
    { { status: "revoked" } => "taken back", { status: "held" } => "being checked",
      { status: "pending", user_id: nil } => "deleted" }.each do |change, message|
      GiveawayAward.where(id: award.id).update_all(change)
      expect(mark).to include(message)
    end
    expect(GiveawayEvent.where(action: "gift_sent")).to be_empty
    expect(jobs).to be_empty
  end
end
