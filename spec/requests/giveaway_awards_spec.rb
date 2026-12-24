require "rails_helper"

RSpec.describe "GiveawayAwards" do
  let(:code) { "SECRE-TCODE-00001" }
  let(:giveaway) { create(:giveaway, title: "Winter giveaway") }
  let(:item) { create(:giveaway_item, giveaway: giveaway, title: "Hades") }
  let(:member) { create(:user) }
  let!(:award) { create(:giveaway_award, unit: create(:giveaway_unit, item: item, code: code), user: member) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def json
    response.parsed_body
  end

  def reveal(which = award)
    post reveal_giveaway_award_path(which), as: :json
  end

  def reveal_events
    GiveawayEvent.where(action: "key_revealed")
  end

  describe "My games" do
    it "is the same page for everybody, with the prizes as JSON" do
      pages = [nil, member].map do |user|
        sign_in(user) if user
        get my_giveaway_awards_path
        expect(response.headers["Cache-Control"]).to include("no-store")
        expect(response.body).not_to include("Hades")
        Nokogiri::HTML(response.body).at_css("main").to_html
      end
      expect(pages.uniq.size).to eq(1)
    end

    it "links to the giveaway only when it has a page" do
      sign_in member
      get my_giveaway_awards_path(format: :json)
      expect(json["awards"].sole["giveawayUrl"]).to eq(giveaway_path(giveaway.slug))

      giveaway.update_columns(kind: "raffle")
      get my_giveaway_awards_path(format: :json)
      expect(json["awards"].sole).to include("giveawayTitle" => "Winter giveaway", "giveawayUrl" => nil)
    end

    it "lists all prizes of this member, newest first, and no key" do
      get my_giveaway_awards_path(format: :json)
      expect(json).to eq("signedIn" => false, "awards" => [])

      create(:giveaway_award)
      card = create(:giveaway_item, :manual, giveaway: giveaway, title: "Card", winner_prompt: "Your Steam name?")
      card.add_manual_units!(1, created_by: nil)
      gift = create(:giveaway_award, unit: card.units.first, user: member, status: "pending", slot: 2,
                                     winner_note: "gabe")
      sign_in member
      get my_giveaway_awards_path(format: :json)
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(json["awards"]).to match(
        [include("id" => gift.id, "status" => "pending", "delivery" => "manual", "winnerNote" => "gabe",
                 "winnerPrompt" => "Your Steam name?"),
         include("id" => award.id, "title" => "Hades", "status" => "delivered", "giveawayTitle" => "Winter giveaway",
                 "giveawayUrl" => "/giveaways/#{giveaway.slug}")],
      )
      expect(response.body).not_to match(/#{code}|#{award.unit.code_hint}|encrypted|digest/)
    end
  end

  describe "showing the key" do
    it "answers nobody but its owner" do
      reveal
      expect(response).to have_http_status(:unauthorized)
      expect(json).to eq("error" => "sign_in")

      sign_in create(:user, :super_admin)
      expect { reveal }.to raise_error(ActiveRecord::RecordNotFound)
      expect(award.reload.revealed_at).to be_nil
    end

    it "gives the key as often as asked and notes the first time" do
      sign_in member
      reveal
      expect(response).to have_http_status(:ok)
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(json).to eq("code" => code,
                         "activateUrl" => "https://store.steampowered.com/account/registerkey?key=#{code}")
      first_time = award.reload.revealed_at

      reveal
      expect(json["code"]).to eq(code)
      expect(award.reload.revealed_at).to eq(first_time)
      expect(reveal_events.sole).to have_attributes(user_id: member.id, giveaway_award_id: award.id)
      expect(reveal_events.sole.attributes.to_s).not_to include(code)
    end

    it "has an activation page for Steam only" do
      item.update!(platform: "gog")
      sign_in member
      reveal
      expect(json).to eq("code" => code, "activateUrl" => nil)
    end

    it "refuses prizes that are held, taken back or not sent yet" do
      sign_in member
      %w[held pending revoked].each do |status|
        award.update!(status: status)
        reveal
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json).to eq("error" => "not_ready")
      end
      expect(award.reload.revealed_at).to be_nil
      expect(reveal_events).to be_empty
    end

    it "reads the award again under the locks: it may have been taken back or moved meanwhile" do
      sign_in member
      allow(Giveaways).to receive(:lock_users).and_wrap_original do |original, *users|
        GiveawayAward.where(id: award.id).update_all(status: "revoked")
        original.call(*users)
      end
      reveal
      expect(json).to eq("error" => "not_ready")

      allow(Giveaways).to receive(:lock_users).and_wrap_original do |original, *users|
        GiveawayAward.where(id: award.id).update_all(status: "delivered", user_id: create(:user).id)
        original.call(*users)
      end
      expect { reveal }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "says so when the key can't be read any more" do
      award.unit.update_columns(encrypted_code: "v1:damaged")
      sign_in member
      reveal
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json).to eq("error" => "unreadable")
      expect(award.reload.revealed_at).to be_nil
    end

    it "still works after the giveaway is cancelled" do
      giveaway.cancel
      sign_in member
      reveal
      expect(json["code"]).to eq(code)
    end

    it "limits how often one member may ask" do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails.cache).to receive(:increment) { |*args, **options| store.increment(*args, **options) }
      sign_in member
      statuses = Timecop.freeze { Array.new(21) { reveal && response.status } }
      expect(statuses.tally).to eq(200 => 20, 429 => 1)
      expect(json).to eq("error" => "rate_limited")
    end
  end

  describe "a gift sent by hand" do
    let(:item) { create(:giveaway_item, :manual, giveaway: giveaway, title: "Card") }
    let!(:award) do
      item.add_manual_units!(1, created_by: nil)
      create(:giveaway_award, unit: item.units.sole, user: member, admin_message: code)
    end

    it "shows what came with it on request only" do
      sign_in member
      get my_giveaway_awards_path(format: :json)
      expect(json["awards"].sole).to include("status" => "delivered", "delivery" => "manual", "hasMessage" => true)
      expect(response.body).not_to include(code)
      reveal
      expect(json).to eq("code" => code, "activateUrl" => nil)
      expect(reveal_events.sole.attributes.to_s).not_to include(code)
    end

    it "has nothing to show when it was sent from a mailbox" do
      award.update!(admin_message: nil)
      sign_in member
      get my_giveaway_awards_path(format: :json)
      expect(json["awards"].sole).to include("hasMessage" => false)
      reveal
      expect(json).to eq("error" => "not_ready")
    end
  end

  it "says why a prize was taken back, in the member's language when it was the site" do
    sign_in member
    reasons = ["Used twice", "giveaway_cancelled", nil].map do |reason|
      award.update!(status: "revoked", revoke_reason: reason)
      get my_giveaway_awards_path(format: :json)
      json["awards"].sole["revokeReason"]
    end
    expect(reasons).to eq(["Used twice", "The giveaway was cancelled before the prize was sent.", nil])
  end

  describe "the note for the person who sends the prize" do
    def note(text)
      patch giveaway_award_path(award), params: { winner_note: text }, as: :json
    end

    it "is kept while the prize is not sent" do
      award.update!(status: "pending")
      sign_in member
      note("  my Steam name is gabe  ")
      expect(json).to include("id" => award.id, "winnerNote" => "my Steam name is gabe")
      note("x" * 600)
      expect(award.reload.winner_note.length).to eq(500)
      note(" ")
      expect(award.reload.winner_note).to be_nil
    end

    it "has whoever sends the prize told again when it changes, a few times at most" do
      award.update!(status: "pending", fulfilment_notified_at: 1.hour.ago)
      sign_in member
      note("gabe")
      expect(award.reload.fulfilment_notified_at).to be_nil

      award.update!(fulfilment_notified_at: 1.minute.ago)
      expect { note("gabe") }.not_to(change { award.reload.fulfilment_notified_at })

      GiveawayAward::MAX_NOTICES.times { Giveaways::Log.call("fulfilment_requested", giveaway: giveaway, award: award) }
      expect { note("newell") }.not_to(change { award.reload.fulfilment_notified_at })
      expect(award.winner_note).to eq("newell")
    end

    it "is refused later, and to anybody else" do
      sign_in member
      note("late")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json).to eq("error" => "not_ready")

      award.update!(status: "pending")
      sign_in create(:user)
      expect { note("not mine") }.to raise_error(ActiveRecord::RecordNotFound)
      expect(award.reload.winner_note).to be_nil
    end
  end

  it "leaves the key nowhere on the site, from the pick to the email" do
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    winner = create(:user, reputation_score: 50, created_at: 1.year.ago)
    secret = "WHOLE-FLOWW-00001"
    create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway), code: secret)
    giveaway.publish
    sign_in winner
    post giveaway_offer_path(giveaway.slug), as: :json
    post giveaway_claim_path(giveaway.slug), params: { item_id: json.dig("pool", "offer", 0, "itemId") }, as: :json
    sidekiq_perform_enqueued_jobs(only: Giveaways::DeliverAwardWorker)
    reveal(winner_award = GiveawayAward.find_by!(user_id: winner.id))

    expect(json["code"]).to eq(secret)
    expect(ActionMailer::Base.deliveries.sole.text_part.decoded).to include(secret)
    expect(EmailMessage.count).to eq(0)
    expect(winner_award.reload.delivery_emailed_at).to be_present
    stored = [GiveawayEvent, GiveawayAward, GiveawayUnit, GiveawayParticipation, AuditLog]
      .flat_map { |model| model.all.map { |row| row.attributes.to_json } }
    expect(stored.grep(/#{secret}/)).to be_empty
    get my_giveaway_awards_path(format: :json)
    expect(response.body).not_to include(secret)
  end

  it "is not found while giveaways are switched off, except for people who create them" do
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    requests = [-> { get my_giveaway_awards_path }, -> { get my_giveaway_awards_path(format: :json) }, -> { reveal }]
    sign_in member
    requests.each { |request| expect(&request).to raise_error(ActiveRecord::RecordNotFound) }

    sign_in create(:user, :tag_moderator)
    get my_giveaway_awards_path
    expect(response).to have_http_status(:ok)
  end
end
