require "rails_helper"

RSpec.describe Giveaways::Awards::Grant do
  let(:admin) { create(:user, :admin) }
  let(:creator) { create(:user, :tag_moderator) }
  let(:giveaway) { create(:giveaway, :published, created_by: creator) }
  let!(:item) { giveaway.items.sole }
  let(:member) { create(:user) }

  def grant(actor: creator, username: "@#{member.username.upcase}", item_id: item.id)
    described_class.call(giveaway: giveaway, actor: actor, username: username, item_id: item_id)
  end

  it "gives an unused key, logs it and has the member emailed" do
    award, error = grant
    expect(error).to be_nil
    expect(award).to have_attributes(user_id: member.id, source: "grant", status: "delivered", slot: 1,
                                     delivered_at: be_present)
    expect(item.units.sole).to be_assigned
    expect(giveaway.events.last).to have_attributes(action: "award_created", actor_id: creator.id, user_id: member.id)
    expect(Giveaways::DeliverAwardWorker.jobs.pluck("args")).to eq([[award.id]])
  end

  it "takes a free slot next to other prizes, never the same prize twice" do
    other = create(:giveaway_item, giveaway: giveaway)
    create(:giveaway_award, unit: create(:giveaway_unit, item: other), user: member)
    create(:giveaway_unit, item: item)
    expect(grant.first.slot).to eq(2)
    expect(grant).to eq([nil, "This member already has “#{item.title}”."])
  end

  it "leaves prizes sent by hand to admins: they come with the member's address" do
    card = create(:giveaway_item, :manual, giveaway: giveaway)
    card.add_manual_units!(1, created_by: creator)
    expect(grant(item_id: card.id).last).to include("Only admins")
    expect(grant(item_id: card.id, actor: admin).first).to be_pending
  end

  it "gives nothing to a member banned from giveaways" do
    GiveawayBan.create!(user: member)
    expect(grant).to eq([nil, "This account can't take part in giveaways now, so it can't get the prize."])
  end

  it "says why a prize can't be given" do
    expect(grant(username: "nobody").last).to include("no member “nobody”")
    expect(grant(item_id: create(:giveaway_item).id).last).to eq("Choose a prize.")
    expect(grant(username: creator.username).last).to include("created the giveaway")
    Giveaways::Block.add(giveaway: giveaway, user: member, actor: admin)
    expect(grant.last).to include("Unblock them first")
    Giveaways::Block.remove(giveaway: giveaway, user: member, actor: admin)
    item.units.update_all(status: "void")
    expect(grant.last).to include("left")
    member.add_role(:suspended)
    expect(grant.last).to include("suspended")
    giveaway.update_columns(published_at: nil)
    expect(grant.last).to include("Publish")
    expect(GiveawayAward.count).to eq(0)
  end
end
