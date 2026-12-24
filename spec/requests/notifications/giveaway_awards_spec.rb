require "rails_helper"

# From what an admin does to what the member reads.
RSpec.describe "Notifications about giveaway prizes" do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user) }
  let(:giveaway) { create(:giveaway, :published, title: "Winter <b>giveaway</b>", slug: "winter") }
  let(:cards) do
    get "/notifications"
    Nokogiri::HTML(response.body).css(".spec-notification")
  end
  let(:texts) { cards.map { |card| card.text.squish } }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    sign_in member
  end

  def grant(manual: false)
    item = create(:giveaway_item, *(:manual if manual), giveaway: giveaway, title: manual ? "Steam card" : "Hades")
    manual ? item.add_manual_units!(1, created_by: admin) : create(:giveaway_unit, item: item, code: "SECRE-TCODE-1")
    award, error = Giveaways::Awards::Grant.call(giveaway: giveaway, actor: admin, username: member.username,
                                                 item_id: item.id)
    expect(error).to be_nil
    award
  end

  def deliver
    Notifications::GiveawayAwardWorker.drain
  end

  def mark_sent(award, text: nil)
    Giveaways::Awards::MarkSent.call(award: award, actor: admin, text: text, note_version: award.note_version)
  end

  def revoke(award, reason: nil)
    Giveaways::Awards::Revoke.call(award: award, actor: admin, to_stock: true, known_handed_over: true, reason: reason)
  end

  it "says that a key was given and links to it" do
    grant
    deliver
    get "/notifications/counts"
    expect(response.body).to include("1")
    expect(texts.sole).to include("The organizer of the giveaway “Winter <b>giveaway</b>” gives you “Hades”",
                                  "Your key is waiting")
    expect(cards.sole["class"]).to include("unseen")
    expect(cards.css("a").pluck("href")).to include("/giveaways/winter", "/giveaways/mine")
    expect(cards.css('a[href="/giveaways/mine"]').sole["data-no-instant"]).not_to be_nil
    expect(response.body).not_to include("SECRE")
  end

  it "follows a gift that is sent by hand, without the text for the winner" do
    award = grant(manual: true)
    deliver
    mark_sent(award, text: "CODE-123")
    mark_sent(award, text: "CODE-456")
    deliver
    expect(texts).to contain_exactly(a_string_including("gives you “Steam card”", "sent by hand"),
                                     a_string_including("“Steam card”", "was sent", "The organizer left you a message"))
    expect(response.body).not_to include("CODE-")
  end

  it "says why a prize was taken back, once" do
    award = grant
    2.times { revoke(award, reason: "A <i>second</i> account") }
    deliver
    # The job about the gift ran too late to be true.
    expect(texts.sole).to include("“Hades”", "was cancelled", "Reason: A <i>second</i> account")
  end

  it "says that the credits came back together with the bad news" do
    award = grant
    Credit.add_to(member, 5)
    Giveaways::Credits.spend(award, 5)
    revoke(award)
    deliver
    expect(texts.sole).to include("was cancelled", "You got 5 credits back.")
  end

  it "translates the site's own reason, and tells only those whose prize is gone" do
    grant
    grant(manual: true)
    other = create(:giveaway_award, unit: create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)))
    deliver
    2.times { Giveaways::Cancel.call(giveaway: giveaway, actor: admin) }
    deliver
    expect(Notification.where(action: "revoked").sole.json_data["revoke_reason"]).to eq("giveaway_cancelled")
    reason = I18n.t("views.giveaways.app.revoked_giveaway_cancelled")
    expect(texts.first).to include("“Steam card”", "Reason: #{reason}")
    expect(Notification.where(user_id: other.user_id)).to be_empty
  end

  def held
    grant.tap do |award|
      Notifications::GiveawayAwardWorker.jobs.clear
      Sidekiq::Queues.clear_all
      award.update!(status: "held", delivered_at: nil)
    end
  end

  it "says that a checked prize is theirs" do
    Giveaways::Awards::Approve.call(award: held, actor: admin)
    deliver
    expect(texts.sole).to include("A moderator has checked your prize “Hades”", "it is yours", "Your key is waiting")
    expect(cards.css("a").pluck("href")).to include("/giveaways/mine")
  end

  it "says politely that a prize was not approved, with a reason only when somebody wrote one" do
    award = held
    Giveaways::Awards::Reject.call(award: award, actor: admin)
    deliver
    expect(texts.sole).to include("“Hades”", "did not approve it", "If this is a mistake, write to the site's team.")
    expect(texts.sole).not_to include("Reason", "account")
    expect(cards.css("a[href='/giveaways/mine']")).to be_empty

    Notification.sole.update!(json_data: Notification.sole.json_data.merge("revoke_reason" => "One <b>each</b>"))
    get "/notifications"
    expect(Nokogiri::HTML(response.body).at_css(".spec-notification").text).to include("Reason: One <b>each</b>")
  end

  it "has nothing to say about a game the member picked" do
    unit = giveaway.units.sole
    create(:giveaway_participation, giveaway: giveaway, user: member, offer_item_ids: [unit.giveaway_item_id])
    member.update_columns(created_at: 1.year.ago, reputation_score: 100)
    result = Giveaways::Pool::Claim.call(giveaway: giveaway, user: member, item_id: unit.giveaway_item_id)
    expect(result.award).to be_present
    expect(Notifications::GiveawayAwardWorker.jobs).to be_empty
  end

  it "has no dead links while giveaways are switched off" do
    grant
    deliver
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    expect(texts.sole).to include("gives you “Hades”")
    expect(cards.css("a[href^='/giveaways']")).to be_empty
  end

  describe "a win in a raffle" do
    let(:giveaway) { create(:giveaway, :raffle, title: "Winter <b>raffle</b>", slug: "winter") }

    def win(manual: false, held: false)
      item = create(:giveaway_item, *(:manual if manual), giveaway: giveaway, title: "Hades")
      manual ? item.add_manual_units!(1, created_by: admin) : create(:giveaway_unit, item: item, code: "SECRE-TCODE-1")
      if held
        create(:giveaway_award, unit: item.units.first, user: create(:user, email: "me@gmail.com"))
        create(:giveaway_unit, item: item)
      end
      member.update_columns(reputation_score: 10, created_at: 1.year.ago)
      member.update_columns(email: "m.e@gmail.com") if held
      giveaway.publish
      create(:giveaway_participation, giveaway: giveaway, user: member, entered_at: Time.current)
      giveaway.update_columns(closes_at: 1.minute.ago)
      expect(Giveaways::Raffle::Draw.call(giveaway: giveaway).awards.sole.user).to eq(member)
      deliver
    end

    it "tells the winner, with links to the raffle and to My games" do
      win
      expect(texts.sole).to include("You won “Hades” in the raffle “Winter <b>raffle</b>”!", "Your key is waiting")
      expect(cards.css("a[href^='/giveaways']").pluck("href")).to eq(["/giveaways/winter", "/giveaways/mine"])
    end

    it "says when the prize is sent by hand" do
      win(manual: true)
      expect(texts.sole).to include("sent by hand")
    end

    it "says that a moderator checks it first" do
      win(held: true)
      expect(texts.sole).to include("You won", "A moderator will check the prize first")
      expect(texts.sole).not_to include("Your key is waiting")
    end
  end

  it "is not among comments and posts" do
    grant
    deliver
    %w[comments posts].each do |filter|
      get "/notifications/#{filter}"
      expect(response.body).not_to include("Hades")
    end
  end

  it "goes away with the account" do
    award = grant
    deliver
    Users::Delete.call(member)
    expect(Notification.count).to eq(0)
    revoke(award.reload)
    expect { deliver }.not_to change(Notification, :count)
  end

  it "reaches the account that stays after a merge" do
    grant
    keep = create(:user)
    Giveaways::UserMerge.call(keep_user: keep, delete_user: member, actor: admin)
    deliver
    expect(Notification.pluck(:user_id)).to eq([keep.id])
  end
end
