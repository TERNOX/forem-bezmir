require "rails_helper"

RSpec.describe Giveaways::FulfilmentNoticeWorker do
  let(:deliveries) { ActionMailer::Base.deliveries }
  let(:award) { create(:giveaway_award, status: "pending") }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
  end

  def run
    described_class.new.perform(award.id)
  end

  it "asks once, and once more after the note has changed" do
    2.times { run }
    expect(deliveries.sole).to have_attributes(to: [award.giveaway.created_by.email], reply_to: [award.user.email])
    expect(award.reload.fulfilment_notified_at).to be_present

    award.update!(fulfilment_notified_at: nil, winner_note: "gabe")
    2.times { run }
    expect(deliveries.size).to eq(2)
    expect(deliveries.last.subject).to start_with("New note from @#{award.user.username}")
    expect(GiveawayEvent.where(action: "fulfilment_requested").count).to eq(2)
  end

  it "keeps a note that arrives while the email is being written" do
    allow(GiveawayMailer).to receive(:fulfilment_needed).and_wrap_original do |original, id|
      GiveawayAward.where(id: id).update_all(fulfilment_notified_at: nil, winner_note: "late")
      original.call(id)
    end
    run
    expect(GiveawayAward.awaiting_notice.ids).to eq([award.id])
  end

  it "waits when the gift is sent, nobody has an address or emails are off" do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(false)
    run
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    award.giveaway.created_by.update_columns(email: nil)
    run
    expect(award.reload.fulfilment_notified_at).to be_nil
    award.update!(status: "delivered")
    run
    expect(deliveries).to be_empty
  end
end
