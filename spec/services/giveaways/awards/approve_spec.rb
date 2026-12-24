require "rails_helper"

RSpec.describe Giveaways::Awards::Approve do
  let(:moderator) { create(:user) }
  let(:award) { create(:giveaway_award, status: "held", fulfilment_notified_at: 1.hour.ago) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def approve
    described_class.call(award: award, actor: moderator)
  end

  it "gives the key, writes one email and tells the member, once" do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    expect(approve).to be_nil
    expect(award.reload).to have_attributes(status: "delivered", reviewed_by_id: moderator.id,
                                            delivered_at: be_present, reviewed_at: be_present)
    expect(approve).to eq("This prize was already approved by @#{moderator.username}.")

    expect(Notifications::GiveawayAwardWorker.jobs.pluck("args")).to eq([[award.id, "approved"]])
    2.times { Giveaways::DeliverAwardWorker.new.perform(award.id) }
    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[award.user.email]])
    expect(ActionMailer::Base.deliveries.sole.text_part.decoded).to include(award.unit.code)
    expect(award.giveaway.events.pluck(:action, :actor_id)).to include(["award_approved", moderator.id])
    expect(Giveaways::RevealAward.call(award, award.user).code).to eq(award.unit.code)
  end

  it "passes a gift on to whoever sends it, and tells them anew" do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    award.item.update_columns(delivery: "manual")
    expect(approve).to be_nil
    expect(award.reload).to have_attributes(status: "pending", delivered_at: nil, fulfilment_notified_at: nil)
    award.update_columns(updated_at: 5.minutes.ago)
    Giveaways::TickWorker.new.perform
    expect(Giveaways::FulfilmentNoticeWorker.jobs.pluck("args")).to eq([[award.id]])
  end

  it "refuses a member who may not take part any more, without the word ban" do
    Giveaways::Ban.add(user: award.user, actor: create(:user, :admin))
    expect(approve).to eq("This account can't take part in giveaways now, so it can't get the prize.")
    GiveawayBan.delete_all
    award.user.add_role(:suspended)
    expect(approve).to include("can't take part")
    expect(award.reload).to be_held
    expect(Giveaways::DeliverAwardWorker.jobs).to be_empty
  end

  it "has nothing to approve when the account is gone or the prize was taken back" do
    award.update!(user: nil)
    expect(approve).to include("account is deleted")
    award.take_back!(reason: "account_removed")
    expect(approve).to eq("This prize was already taken back.")
  end
end
