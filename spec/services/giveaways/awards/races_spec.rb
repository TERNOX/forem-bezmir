require "rails_helper"

# Admins and members at the same moment, on separate database connections. These
# examples commit, so they delete what they create.
RSpec.describe "Simultaneous changes of a giveaway prize" do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false

  let!(:creator) { create(:user) }
  let!(:admins) { create_list(:user, 2) }
  let!(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }
  let!(:giveaway) { create(:giveaway, created_by: creator) }
  let(:item) { create(:giveaway_item, giveaway: giveaway) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  after do
    GiveawayEvent.where(giveaway_id: giveaway.id).or(GiveawayEvent.where(user_id: member.id)).delete_all
    [GiveawayAward, GiveawayParticipation, GiveawayUnit, GiveawayItem].each do |model|
      model.where(giveaway_id: giveaway.id).delete_all
    end
    giveaway.delete
    [creator, member, *admins].each { |user| User.find(user.id).destroy! }
  end

  def together(*jobs)
    gate = Queue.new
    threads = jobs.map do |job|
      Thread.new do
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection { job.call }
      end
    end
    jobs.size.times { gate << true }
    threads.map(&:value)
  end

  def revoke(award, admin)
    Giveaways::Awards::Revoke.call(award: GiveawayAward.find(award.id), actor: admin, to_stock: true,
                                   known_handed_over: false)
  end

  def award_of(status, manual: false)
    item.update_columns(delivery: "manual") if manual
    unit = create(:giveaway_unit, item: item)
    unit.update_columns(encrypted_code: nil, code_digest: nil) if manual
    create(:giveaway_award, unit: unit, user: member, status: status)
  end

  it "never returns a key the winner has just seen" do
    award = award_of("delivered")
    seen, refusal = together(
      -> { Giveaways::RevealAward.call(GiveawayAward.find(award.id), member).code },
      -> { revoke(award, admins.first) },
    )
    # Either the member saw it and nothing was changed, or the other way round.
    expect(seen.present?).to eq(refusal.present?)
    expect(award.unit.reload.status).to eq(seen ? "assigned" : "available")
  end

  it "gives nothing from a giveaway once it is cancelled, and publishes it once" do
    create(:giveaway_unit, item: item)
    publish = -> { Giveaways::Publish.call(giveaway: Giveaway.find(giveaway.id), actor: admins.first) }
    expect(together(publish, publish)).to eq([nil, nil])
    expect(giveaway.events.where(action: "giveaway_published").count).to eq(1)

    admins.first.add_role(:admin)
    cancelled = lambda do
      Giveaways::Cancel.call(giveaway: Giveaway.find(giveaway.id), actor: admins.last)
      GiveawayAward.uncached { giveaway.awards.count }
    end
    count, (award, error) = together(cancelled, lambda do
      Giveaways::Awards::Grant.call(giveaway: Giveaway.find(giveaway.id), actor: admins.first,
                                    username: member.username, item_id: item.id)
    end)
    expect(award.nil?).to eq(error.present?)
    expect(giveaway.awards.count).to eq(count)
  end

  it "either sends a gift or takes it back" do
    award = award_of("pending", manual: true)
    sent, revoked = together(
      lambda do
        Giveaways::Awards::MarkSent.call(award: GiveawayAward.find(award.id), actor: admins.first, text: "CODE",
                                         note_version: award.note_version)
      end,
      -> { revoke(award, admins.last) },
    )
    expect([sent, revoked].compact.size).to eq(1)
    expect(award.reload.status).to eq(sent ? "revoked" : "delivered")
    expect(award.unit.reload.status).to eq(sent ? "available" : "assigned")
    expect(award.encrypted_admin_message.present?).to eq(sent.nil?)
  end

  it "either approves a held prize or rejects it" do
    award = award_of("held")
    held = -> { GiveawayAward.find(award.id) }
    approved, rejected = together(
      -> { Giveaways::Awards::Approve.call(award: held.call, actor: admins.first) },
      -> { Giveaways::Awards::Reject.call(award: held.call, actor: admins.last, ban: true) },
    )
    expect([approved, rejected].compact.size).to eq(1)
    expect(award.reload.status).to eq(approved ? "revoked" : "delivered")
    expect(award.unit.reload.status).to eq(approved ? "available" : "assigned")
    expect(GiveawayBan.where(user_id: member.id).count).to eq(approved ? 1 : 0)
    expect(giveaway.participations.where.not(blocked_at: nil).count).to eq(approved ? 1 : 0)
  end

  it "gives a member one prize once, by a pick or by an admin" do
    create_list(:giveaway_unit, 3, item: item)
    giveaway.publish
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: member)
    grants = admins.map do |admin|
      lambda do
        Giveaways::Awards::Grant.call(giveaway: giveaway, actor: admin, username: member.username, item_id: item.id)
      end
    end
    claim = -> { Giveaways::Pool::Claim.call(giveaway: giveaway, user: member, item_id: item.id) }
    together(*grants, claim, claim)
    expect(GiveawayAward.where(giveaway: giveaway).sole.user_id).to eq(member.id)
    expect(item.units.assigned.count).to eq(1)
  end

  it "cancels without leaving a promised prize behind" do
    item.update_columns(delivery: "manual")
    create(:giveaway_unit, item: item).update_columns(encrypted_code: nil, code_digest: nil)
    giveaway.notify_email = "sender@example.com"
    giveaway.publish || raise(giveaway.errors.full_messages.to_sentence)
    Giveaways::Pool::EnsureOffer.call(giveaway: giveaway, user: member)
    together(
      -> { Giveaways::Pool::Claim.call(giveaway: giveaway, user: member, item_id: item.id) },
      -> { Giveaways::Cancel.call(giveaway: giveaway, actor: admins.first) },
    )
    expect(giveaway.reload).to be_cancelled
    expect(giveaway.awards.undelivered).to be_empty
    expect(item.units.sole).to be_available
  end
end
