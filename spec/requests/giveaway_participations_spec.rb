require "rails_helper"

RSpec.describe "GiveawayParticipations" do
  let(:giveaway) { create(:giveaway, base_rerolls: 1) }
  let(:member) { create(:user, reputation_score: 12, created_at: 1.year.ago) }
  let(:headers) { { "Accept" => "application/json" } }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    6.times do |number|
      item = create(:giveaway_item, giveaway: giveaway, title: "Game #{number}", steam_app_id: number + 1)
      create(:giveaway_unit, item: item, code: "SECRE-TCODE-0000#{number}")
    end
    giveaway.publish
  end

  def json
    response.parsed_body
  end

  def pool
    json["pool"]
  end

  def state
    get giveaway_state_path(giveaway.slug), headers: headers
  end

  def send_action(name, **params)
    post "/giveaways/#{giveaway.slug}/#{name}", params: params, headers: headers
  end

  it "tells a visitor the rules and nothing else" do
    state
    expect(response).to have_http_status(:ok)
    expect(json).to eq("signedIn" => false, "eligible" => false, "reason" => "sign_in", "reputation" => nil,
                       "minReputation" => 10, "phase" => "open", "pool" => nil, "raffle" => nil, "awards" => [],
                       "facts" => ["6 of 6 games left", "Reputation from 10"])
    expect(response.headers["Cache-Control"]).to include("no-store")
    send_action(:offer)
    expect(response).to have_http_status(:unauthorized)
    expect(json).to include("error" => "sign_in", "signedIn" => false)
    expect(GiveawayParticipation.count).to eq(0)
  end

  context "when signed in" do
    before { sign_in member }

    it "draws cards once and rerolls within the budget" do
      state
      expect(pool).to include("started" => false, "offer" => [], "rerollsLeft" => 1, "awardsAllowed" => 1)
      send_action(:offer)
      cards = pool["offer"]
      expect(cards.size).to eq(3)
      state
      expect(pool["offer"]).to eq(cards)

      send_action(:reroll, rerolls_used: 0)
      expect(pool).to include("rerollsUsed" => 1, "rerollsLeft" => 0, "rerollsLeftToday" => 0)
      expect(pool["offer"].pluck("itemId") & cards.pluck("itemId")).to be_empty
      send_action(:reroll, rerolls_used: 1)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json["error"]).to eq("no_rerolls")
    end

    it "gives an offered game, once" do
      send_action(:offer)
      picked = pool["offer"].first
      send_action(:claim, item_id: (giveaway.items.ids - pool["offer"].pluck("itemId")).first)
      expect(json["error"]).to eq("not_offered")
      2.times do
        send_action(:claim, item_id: picked["itemId"])
        expect(response).to have_http_status(:ok)
        expect(json["awards"]).to contain_exactly(include("itemId" => picked["itemId"], "title" => picked["title"],
                                                          "status" => "delivered", "delivery" => "key"))
        expect(pool).to include("offer" => [], "awardsUsed" => 1, "offerStale" => false)
        expect(json["facts"]).to include("5 of 6 games left")
      end
      expect(GiveawayAward.count).to eq(1)
    end

    it "doesn't tell how many games are left when the giveaway keeps it to itself" do
      giveaway.update!(pool_visibility: "hidden")
      send_action(:offer)
      expect(json["facts"]).to eq(["Reputation from 10"])
      expect(json.except("pool").to_json).not_to match(/left/i)
    end

    describe "a game for credits" do
      before do
        giveaway.update!(credit_award_cost: 3, extra_awards_delay_hours: 0)
        Credit.add_to(member, 4)
        send_action(:offer)
        send_action(:claim, item_id: pool["offer"].first["itemId"])
      end

      let(:card) { pool["offer"].first["itemId"] }

      it "keeps the cards and sells one, once, with the price, the balance and how many are left" do
        expect(pool).to include("awardsUsed" => 1, "awardsAllowed" => 1,
                                "credit" => { "cost" => 3, "balance" => 4, "left" => 1 })
        expect(pool["offer"].size).to eq(3)
        expect(json["awards"].sole).to include("paidCredits" => 0)

        item_id = card
        2.times do
          send_action(:claim, item_id: item_id, pay_with_credits: true, expected_cost: 3)
          expect(response).to have_http_status(:ok)
          expect(pool).to include("awardsUsed" => 1, "offer" => [],
                                  "credit" => { "cost" => 3, "balance" => 1, "left" => 0 })
        end
        expect(json["awards"].pluck("paidCredits")).to eq([0, 3])
        expect(member.reload.unspent_credits_count).to eq(1)
      end

      it "charges nothing without the member's clear yes to this price" do
        [[{}, "limit_reached", 422], [{ expected_cost: 3 }, "limit_reached", 422],
         [{ pay_with_credits: "false", expected_cost: 3 }, "limit_reached", 422],
         [{ pay_with_credits: true }, "price_changed", 409],
         [{ pay_with_credits: true, expected_cost: "free" }, "price_changed", 409],
         [{ pay_with_credits: true, expected_cost: 2 }, "price_changed", 409]].each do |params, error, status|
          send_action(:claim, item_id: card, **params)
          expect([json["error"], response.status]).to eq([error, status]), params.to_s
          expect(pool["credit"]).to include("balance" => 4, "left" => 1)
        end
        expect(GiveawayAward.count).to eq(1)
      end

      it "says that there are too few credits and keeps the cards" do
        Credit.remove_from(member, 2)
        send_action(:claim, item_id: card, pay_with_credits: true, expected_cost: 3)
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json).to include("error" => "not_enough_credits", "eligible" => true)
        expect(pool["credit"]).to include("balance" => 2)
        expect(pool["offer"].size).to eq(3)
      end

      it "still rerolls the cards" do
        giveaway.update!(base_rerolls: 1)
        send_action(:reroll, rerolls_used: 0)
        expect(response).to have_http_status(:ok)
        expect(pool["rerollsUsed"]).to eq(1)
      end

      it "makes the member wait like for any second game" do
        giveaway.update!(extra_awards_delay_hours: 24)
        send_action(:claim, item_id: card, pay_with_credits: true, expected_cost: 3)
        expect(json["error"]).to eq("extra_not_open_yet")
        expect(pool).to include("extraOpensAt" => (giveaway.published_at + 24.hours).iso8601)
      end
    end

    it "never sends a key, a hint of one or the stock" do
      bodies = [[:offer], [:reroll, { rerolls_used: 0 }], [:claim, { item_id: 0 }]].map do |name, params|
        send_action(name, **params.to_h)
        expect(response.headers["Cache-Control"]).to include("no-store")
        response.body
      end
      expect(pool["offer"].first.keys).to match_array(%w[itemId title imageUrl placeholderTone platform note delivery
                                                         storeUrl available])
      send_action(:claim, item_id: pool["offer"].first["itemId"])
      bodies << response.body
      state
      bodies << response.body

      secrets = giveaway.units.flat_map { |unit| [unit.code, unit.code_hint, unit.encrypted_code, unit.code_digest] }
      expect(json["awards"].size).to eq(1)
      expect(bodies.join).not_to match(Regexp.union(secrets))
      expect(bodies.join).not_to match(/code|hint|stock|recipient|digest/i)
    end

    it "answers sold_out with new cards and marks a card that is gone" do
      send_action(:offer)
      gone = pool["offer"].second["itemId"]
      GiveawayUnit.where(giveaway_item_id: gone).update_all(status: "assigned")
      state
      expect(pool["offer"].pluck("available")).to eq([true, false, true])
      expect(pool["offerStale"]).to be(true)

      send_action(:claim, item_id: gone)
      expect(response).to have_http_status(:conflict)
      expect(json["error"]).to eq("sold_out")
      expect(pool["offer"].pluck("available")).to eq([true, true, true])
      expect(pool).to include("offerStale" => false, "rerollsUsed" => 0)
    end

    it "tells in seconds how long the cards are kept, and when others give theirs back" do
      other = create(:user, reputation_score: 12, created_at: 1.year.ago)
      GiveawayItem.where(id: giveaway.items.ids.last(3)).update_all(active: false)
      Timecop.freeze do
        send_action(:offer)
        expect(pool).to include("holdSeconds" => 180, "holdOver" => false, "busySeconds" => nil)
        expect(giveaway.participations.sole.offer_held_until).to be_within(1.second).of(3.minutes.from_now)
        expect(response.body).not_to match(/held_?until/i)

        sign_in other
        send_action(:offer)
        expect(response).to have_http_status(:ok)
        expect(json).to include("phase" => "open", "eligible" => true)
        expect(json).not_to have_key("error")
        expect(pool).to include("started" => true, "offer" => [], "holdSeconds" => nil, "busySeconds" => 185)
      end
    end

    it "answers on_hold with other cards when the time is over and somebody else is choosing the game" do
      send_action(:offer)
      wanted = pool["offer"].first["itemId"]
      giveaway.participations.sole.update!(offer_held_until: 1.minute.ago)
      create(:giveaway_participation, giveaway: giveaway, offer_item_ids: [wanted],
                                      offer_held_until: 2.minutes.from_now)
      send_action(:claim, item_id: wanted)
      expect(response).to have_http_status(:conflict)
      expect(json["error"]).to eq("on_hold")
      expect(pool["offer"].pluck("itemId")).not_to include(wanted)
      expect(pool).to include("rerollsUsed" => 0, "holdOver" => false, "holdSeconds" => be_between(170, 180))
    end

    it "answers others_busy to a reroll and spends nothing" do
      send_action(:offer)
      rest = giveaway.items.ids - pool["offer"].pluck("itemId")
      create(:giveaway_participation, giveaway: giveaway, offer_item_ids: rest, offer_held_until: 2.minutes.from_now)
      send_action(:reroll, rerolls_used: 0)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json["error"]).to eq("others_busy")
      expect(pool).to include("rerollsUsed" => 0, "noOtherGames" => true, "busySeconds" => be_between(110, 125))
    end

    it "asks for a new offer when a prize was deleted" do
      send_action(:offer)
      GiveawayItem.find(pool["offer"].first["itemId"]).destroy!
      state
      expect(pool["offer"].size).to eq(2)
      expect(pool["offerStale"]).to be(true)
    end

    it "says that a prize is being checked, and nothing about why" do
      get giveaway_state_path(giveaway.slug), headers: headers
      other = create(:user, reputation_score: 12, created_at: 1.year.ago)
      [other, member].each do |user|
        sign_in user
        send_action(:offer)
        send_action(:claim, item_id: pool["offer"].first["itemId"])
      end
      expect(giveaway.awards.order(:id).pluck(:status)).to eq(%w[delivered held])
      expect(json["awards"].sole).to include("status" => "held")
      expect(pool).to include("awardsUsed" => 1, "offer" => [])
      expect(response.body).not_to match(/signal|same|match|hash|#{other.username}/i)
      expect(response.body).not_to include(giveaway.awards.held.sole.unit.code_hint)
    end

    it "refuses a second account in plain words when the giveaway says so" do
      giveaway.update!(duplicate_policy: "block")
      state
      sign_in create(:user, reputation_score: 12, created_at: 1.year.ago)
      send_action(:offer)
      send_action(:claim, item_id: pool["offer"].first["itemId"])
      sign_in member
      send_action(:offer)
      send_action(:claim, item_id: pool["offer"].first["itemId"])
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json).to include("error" => "duplicate_suspected", "awards" => [], "eligible" => true)
    end

    it "tells a banned member so" do
      GiveawayBan.create!(user: member, reason: "Three accounts")
      state
      expect(json).to include("eligible" => false, "reason" => "banned")
      expect(response.body).not_to include("Three")
      send_action(:offer)
      expect(response).to have_http_status(:forbidden)
      expect(json).to include("error" => "not_eligible", "reason" => "banned")
    end

    describe "remembering the device and the address" do
      let(:address) { "198.51.100.23" }

      before { integration_session.remote_addr = address }

      def set_cookie
        Array(response.headers["Set-Cookie"]).join("\n").split("\n").grep(/\Agiveaway_device=/).first
      end

      it "gives the browser a number once, and keeps only hashes" do
        state
        expect(set_cookie).to match(/; httponly/i).and match(/samesite=lax/i)
        expect(GiveawaySighting.count).to eq(0)
        send_action(:offer)
        expect(set_cookie).to be_nil
        send_action(:reroll, rerolls_used: 0)
        send_action(:claim, item_id: pool["offer"].first["itemId"])

        sightings = GiveawaySighting.all
        expect(sightings.pluck(:user_id, :kind)).to contain_exactly([member.id, "device"], [member.id, "ip"])
        award = GiveawayAward.sole
        expect([award.device_hash, award.ip_hash]).to match_array(sightings.pluck(:value_hash))

        number = cookies.to_hash["giveaway_device"]
        rows = [sightings, GiveawayAward.all, GiveawayEvent.all, GiveawayParticipation.all].flat_map do |records|
          records.map { |record| record.attributes.to_json }
        end
        expect(number).to be_present
        expect(rows.join).not_to match(/#{Regexp.escape(address)}|#{Regexp.escape(number)}/)
        expect(GiveawayEvent.all.map { |event| event.attributes.to_json }.join).not_to match(/\h{64}/)
      end

      it "works without cookies, with weaker evidence" do
        cookies["giveaway_device"] = "made up"
        send_action(:offer)
        expect(response).to have_http_status(:ok)
        cookies.delete("giveaway_device")
        send_action(:claim, item_id: pool["offer"].first["itemId"])
        expect(response).to have_http_status(:ok)
        expect(GiveawaySighting.pluck(:kind)).to eq(["ip"])
        expect(GiveawayAward.sole).to have_attributes(device_hash: nil, ip_hash: be_present)
      end

      it "marks nobody who is not signed in" do
        sign_out member
        state
        expect(set_cookie).to be_nil
        send_action(:offer)
        expect([set_cookie, GiveawaySighting.count]).to eq([nil, 0])
      end
    end

    it "holds a paid prize for a check, and a second account pays nothing when it is refused" do
      giveaway.update!(credit_award_cost: 3, extra_awards_delay_hours: 0)
      state
      other = create(:user, reputation_score: 12, created_at: 1.year.ago)
      sign_in other
      send_action(:offer)
      send_action(:claim, item_id: pool["offer"].first["itemId"])
      Credit.add_to(member, 8)
      sign_in member
      send_action(:offer)
      send_action(:claim, item_id: pool["offer"].first["itemId"])
      giveaway.update!(duplicate_policy: "block", credit_awards_max: 2)
      send_action(:claim, item_id: pool["offer"].first["itemId"], pay_with_credits: true, expected_cost: 3)
      expect(json["error"]).to eq("duplicate_suspected")
      expect(pool["credit"]).to include("balance" => 8)

      giveaway.update!(duplicate_policy: "hold")
      send_action(:claim, item_id: pool["offer"].first["itemId"], pay_with_credits: true, expected_cost: 3)
      expect(json["awards"].last).to include("status" => "held", "paidCredits" => 3)
      expect(pool["credit"]).to include("balance" => 5)
    end

    it "says why the member can't take part" do
      member.update_columns(reputation_score: 3)
      state
      expect(json).to include("eligible" => false, "reason" => "low_reputation", "reputation" => 3)
      send_action(:offer)
      expect(response).to have_http_status(:forbidden)
      expect(json).to include("error" => "not_eligible", "reason" => "low_reputation")
    end

    it "shows awards of this member only" do
      create(:giveaway_award, unit: giveaway.units.first)
      state
      expect(json["awards"]).to eq([])
    end

    it "keeps the forgery protection" do
      ActionController::Base.allow_forgery_protection = true
      send_action(:offer)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(GiveawayParticipation.count).to eq(0)
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    it "limits how often one member may ask" do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails.cache).to receive(:increment) { |*args, **options| store.increment(*args, **options) }
      # Frozen: on a slow machine 31 requests take longer than the minute they are counted in.
      statuses = Timecop.freeze do
        Array.new(31) do
          send_action(:claim, item_id: 0)
          response.status
        end
      end
      expect(statuses.tally).to eq(422 => 30, 429 => 1)
      expect(json).to eq("error" => "rate_limited")
    end

    it "asks to try again when a lock is not released in time" do
      allow(Giveaways::Pool::EnsureOffer).to receive(:call).and_raise(ActiveRecord::QueryCanceled)
      send_action(:offer)
      expect(response).to have_http_status(:service_unavailable)
      expect(json).to eq("error" => "try_again")
    end

    it "has no pool actions in a raffle, and the other way round" do
      expect { send_action(:entry) }.to raise_error(ActiveRecord::RecordNotFound)
      raffle = create(:giveaway, :raffle, :published)
      get giveaway_state_path(raffle.slug), headers: headers
      expect(json).to include("eligible" => true, "pool" => nil)
      expect { post giveaway_offer_path(raffle.slug), headers: headers }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe "a raffle" do
    let(:raffle) { create(:giveaway, :raffle, :published) }

    def entry(method = :post)
      public_send(method, giveaway_entry_path(raffle.slug), headers: headers)
    end

    it "shows a visitor how many take part, and asks to sign in" do
      get giveaway_state_path(raffle.slug), headers: headers
      expect(json["raffle"]).to include("entered" => false, "entrantsCount" => 0, "winners" => [])
      %i[post delete].each do |method|
        entry(method)
        expect(response).to have_http_status(:unauthorized)
        expect(json).to include("error" => "sign_in")
      end
      expect(raffle.participations).to be_empty
    end

    it "enters and leaves, and remembers the device" do
      sign_in member
      get giveaway_state_path(raffle.slug), headers: headers
      entry
      expect(response).to have_http_status(:ok)
      expect(json["raffle"]).to include("entered" => true, "entrantsCount" => 1)
      expect(GiveawaySighting.where(user: member, kind: "device")).to exist
      entry(:delete)
      expect(json["raffle"]).to include("entered" => false, "entrantsCount" => 0)
    end

    it "refuses after a prize and when the member may not take part" do
      sign_in member
      create(:giveaway_award, unit: raffle.units.sole, user: member, source: "grant")
      entry
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json).to include("error" => "already_won", "raffle" => include("result" => "given"))
      member.update_columns(reputation_score: 1)
      entry
      expect(response).to have_http_status(:forbidden)
      expect(json).to include("error" => "not_eligible", "reason" => "low_reputation")
    end

    it "shows the prize to the winner and only to them" do
      winner = create(:user)
      create(:giveaway_participation, giveaway: raffle, user: member, entered_at: Time.current)
      prize = create(:giveaway_award, unit: raffle.units.sole, user: winner, source: "draw")
      raffle.update_columns(closes_at: 2.minutes.ago, drawn_at: 1.minute.ago)
      { winner => ["won", [prize.id]], member => ["lost", []] }.each do |user, (result, ids)|
        sign_in user
        get giveaway_state_path(raffle.slug), headers: headers
        expect(json["phase"]).to eq("drawn")
        expect(json["raffle"]).to include("result" => result, "winners" => [include("username" => winner.username)])
        expect(json["awards"].pluck("id")).to eq(ids)
        expect(response.body).not_to include(prize.unit.code, winner.email)
      end
    end

    it "limits how often one member may ask" do
      sign_in member
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails.cache).to receive(:increment) { |*args, **options| store.increment(*args, **options) }
      statuses = Timecop.freeze do
        Array.new(31) do |number|
          entry(number.even? ? :post : :delete)
          response.status
        end
      end
      expect(statuses.tally).to eq(200 => 30, 429 => 1)
    end
  end

  describe "what is not public yet" do
    def expect_not_found
      expect { state }.to raise_error(ActiveRecord::RecordNotFound)
      expect { send_action(:offer) }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "does not exist while the feature is off, except for the people who manage it" do
      allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      expect_not_found
      sign_in member
      expect_not_found
      sign_in create(:user, :tag_moderator)
      expect_not_found

      sign_in create(:user, :admin)
      state
      expect(json["reason"]).to eq("disabled")
      send_action(:offer)
      expect(response).to have_http_status(:forbidden)
    end

    it "does not exist as a draft or when it was cancelled before publishing" do
      giveaway.update_columns(status: "draft", published_at: nil)
      sign_in member
      expect_not_found
      giveaway.update_columns(status: "cancelled")
      expect_not_found
      giveaway.update_columns(published_at: 1.day.ago)
      state
      expect(json).to include("reason" => "cancelled", "phase" => "cancelled")
    end
  end
end
