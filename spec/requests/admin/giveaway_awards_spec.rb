require "rails_helper"

RSpec.describe "Admin::GiveawayAwards" do
  let(:admin) { create(:user, :admin) }
  let(:moderator) { create(:user, :tag_moderator) }
  let(:json) { { "Accept" => "application/json" } }
  let(:giveaway) { create(:giveaway, title: "Winter", created_by: moderator) }
  let(:member) { create(:user, username: "gabe") }
  let(:key_award) { create(:giveaway_award, unit: unit_of("Hades"), user: member) }
  let(:gift) do
    item = create(:giveaway_item, :manual, giveaway: giveaway, title: "Steam card", winner_prompt: "Your Steam name?")
    item.add_manual_units!(1, created_by: nil)
    create(:giveaway_award, unit: item.units.sole, user: member, status: "pending", slot: 2, winner_note: "newell")
  end
  let(:other) { create(:giveaway_award, unit: create(:giveaway_unit, item: create(:giveaway_item, title: "Foreign"))) }

  def unit_of(title, code: "SECRE-TCODE-00001")
    create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway, title: title), code: code)
  end

  def errors
    response.parsed_body["errors"]
  end

  def csv
    CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
  end

  def requests(award)
    [[:get, admin_giveaway_award_path(award)], [:patch, mark_sent_admin_giveaway_award_path(award)],
     [:patch, revoke_admin_giveaway_award_path(award), { prize: "void" }],
     [:patch, approve_admin_giveaway_award_path(award)], [:patch, reject_admin_giveaway_award_path(award)],
     [:post, resend_admin_giveaway_award_path(award)], [:post, reveal_admin_giveaway_award_path(award)]]
  end

  it "is closed to members and to creators of other giveaways" do
    sign_in create(:user)
    [*requests(gift), [:get, admin_giveaway_awards_path]].each do |verb, path, params|
      expect { public_send(verb, path, params: params) }.to raise_error(Pundit::NotAuthorizedError), path
    end
    sign_in create(:user, :tag_moderator)
    requests(gift).each do |verb, path, params|
      expect { public_send(verb, path, params: params) }.to raise_error(ActiveRecord::RecordNotFound), path
    end
    expect(gift.reload).to be_pending
  end

  describe "the list" do
    before { [key_award, gift, other] }

    it "shows who got what and what to do, to a creator only for own giveaways, without addresses" do
      sign_in moderator
      get admin_giveaway_awards_path
      expect(response.body).to include("@gabe", "Hades", "Steam card", "Key given", "To send", "Send it")
      expect(response.body).not_to include("Foreign", member.email, "newell", "SECRE")
      get admin_giveaway_awards_path(giveaway_id: giveaway.id, state: "pending")
      expect(response.body).to include("Gifts to send", "Steam card")
      expect { get admin_giveaway_awards_path(giveaway_id: other.giveaway_id) }
        .to raise_error(ActiveRecord::RecordNotFound)

      sign_in admin
      get admin_giveaway_awards_path
      expect(response.body).to include("Foreign", "Hades")
    end

    it "filters by member, prize, giveaway, state and dates, also for the file" do
      sign_in admin
      key_award.update_columns(created_at: 10.days.ago)
      { { q: "@GABE" } => ["Steam card", "Hades"], { q: "had" } => ["Hades"], { q: "%" } => [],
        { giveaway_id: other.giveaway_id } => ["Foreign"], { state: "pending" } => ["Steam card"],
        { q: "gabe", to: 5.days.ago.to_date } => ["Hades"] }.each do |filter, titles|
        get admin_giveaway_awards_path(format: :csv, **filter)
        expect(csv.pluck("Prize")).to eq(titles), filter.to_s
      end
    end

    it "downloads a file without keys, addresses and notes, safe for a spreadsheet" do
      gift.item.update!(title: "=HYPERLINK(1)")
      sign_in admin
      get admin_giveaway_awards_path(format: :csv)
      expect(csv.pluck("Member")).to include("gabe")
      expect(csv.pluck("Prize")).to include("'=HYPERLINK(1)")
      expect(response.body).not_to match(/SECRE|#{member.email}|newell/)
      expect(response.headers["Cache-Control"]).to include("no-store")
    end

    it "is linked with the number of gifts to send" do
      sign_in moderator
      get admin_giveaways_path
      expect(response.body).to include("Gifts to send: 1", "To send: 1")
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("1 gift to send by hand", "1 prize not sent yet will be taken back")
    end
  end

  describe "sending a gift" do
    before { sign_in moderator }

    it "shows the address and the note, and says where the email went" do
      allow(Settings::Giveaways).to receive(:enabled).and_return(true)
      allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
      get admin_giveaway_award_path(gift)
      expect(response.body).to include("mailto:#{ERB::Util.url_encode(member.email).gsub('%40', '@')}", "newell",
                                       "Your Steam name?", "An email about it goes to #{moderator.email}")
      get admin_giveaway_award_path(key_award)
      expect(response.body).not_to include(member.email, "SECRE")
    end

    it "sends a text through the site; it is masked afterwards and logged when looked at" do
      patch mark_sent_admin_giveaway_award_path(gift), headers: json, params: {
        secret_message: "GIFT-CODE-1", note_version: gift.note_version
      }
      expect(response.parsed_body).to eq("location" => admin_giveaway_award_path(gift))
      get admin_giveaway_award_path(gift)
      expect(response.body).to include("This gift is sent", "Marked as sent")
      expect(response.body).not_to include("GIFT-CODE-1")

      post reveal_admin_giveaway_award_path(gift), headers: json
      expect(response.parsed_body).to eq("code" => "GIFT-CODE-1")
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(GiveawayEvent.last).to have_attributes(action: "gift_text_seen_by_admin", actor_id: moderator.id)
      expect(GiveawayEvent.all.map { |event| event.attributes.to_json }.join).not_to include("GIFT-CODE-1")
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      expect(filter.filter("secret_message" => "GIFT-CODE-1").to_s).not_to include("GIFT-CODE-1")
    end

    it "explains why it was not sent" do
      patch mark_sent_admin_giveaway_award_path(gift), headers: json, params: { note_version: "old" }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(errors.sole).to include("changed the note")
    end

    it "says so when the site is too busy, and changes nothing" do
      allow(Giveaways::Awards::MarkSent).to receive(:call).and_raise(ActiveRecord::QueryCanceled)
      patch mark_sent_admin_giveaway_award_path(gift), headers: json
      expect(errors.sole).to include("nothing was changed")
    end
  end

  describe "taking back" do
    before { sign_in moderator }

    it "offers to put aside a key the member may know, and says why" do
      get admin_giveaway_award_path(key_award)
      form = Nokogiri::HTML(response.body).at_css("form[action$=revoke]")
      expect(form.at_css("input[name=prize][checked]")["value"]).to eq("return")

      key_award.update!(revealed_at: Time.current)
      get admin_giveaway_award_path(key_award)
      form = Nokogiri::HTML(response.body).at_css("form[action$=revoke]")
      expect(form.at_css("input[name=prize][checked]")["value"]).to eq("void")
      expect(form.text).to include("already seen this key")

      patch revoke_admin_giveaway_award_path(key_award), headers: json, params: {
        prize: "void", handed_over: "1", reason: "Rules"
      }
      expect(key_award.reload).to have_attributes(status: "revoked", revoke_reason: "Rules")
      expect(key_award.unit.reload).to be_void
    end

    it "keeps what was given once: the key can't be deleted afterwards" do
      Giveaways::Awards::Revoke.call(award: key_award, actor: moderator, to_stock: true, known_handed_over: false)
      delete admin_giveaway_giveaway_unit_path(giveaway, key_award.unit)
      expect(flash[:danger]).to include("stays in the log")
      expect(key_award.unit.reload).to be_available
    end

    describe "a prize that cost credits" do
      before do
        Credit.add_to(member, 5)
        Giveaways::Credits.spend(key_award, 3)
      end

      def refund_box
        get admin_giveaway_award_path(key_award)
        Nokogiri::HTML(response.body).at_css("form[action$=revoke] input[type=checkbox][name=refund]")
      end

      it "offers to give them back, and does unless unticked" do
        expect(refund_box["checked"]).to be_present
        patch revoke_admin_giveaway_award_path(key_award), headers: json, params: { prize: "void", refund: "1" }
        expect(flash[:success]).to eq("Taken back from @gabe. They got 3 credits back.")
        expect(member.reload.unspent_credits_count).to eq(5)
        get admin_giveaway_awards_path
        expect(response.body.squish).to include("for 3 credits, given back")
        get admin_giveaway_awards_path(format: :csv)
        expect(csv.sole.to_h).to include("Paid, credits" => "3", "Credits given back" => "yes")
      end

      it "keeps them when unticked" do
        patch revoke_admin_giveaway_award_path(key_award), headers: json, params: { prize: "void", refund: "0" }
        expect(flash[:success]).to eq("Taken back from @gabe.")
        expect(member.reload.unspent_credits_count).to eq(2)
        get admin_giveaway_award_path(key_award)
        expect(response.body).to include("<dd>3 credits</dd>", "Paid with credits")
      end

      it "shows the price next to the member, and no box for a free prize or a deleted account" do
        create(:giveaway_participation, giveaway: giveaway, user: member)
        get admin_giveaway_giveaway_participations_path(giveaway)
        expect(response.body).to include("paid 3 credits")
        key_award.update_columns(user_id: nil)
        expect(refund_box).to be_nil
        key_award.update_columns(user_id: member.id, paid_credits: 0)
        expect(refund_box).to be_nil
      end
    end

    it "asks what happens to the prize" do
      patch revoke_admin_giveaway_award_path(key_award), headers: json
      expect(errors).to eq(["Choose what happens to the prize."])
      expect(key_award.reload).to be_delivered
    end
  end

  describe "checking a held prize" do
    let(:suspect) { create(:user, username: "alter", name: "Alter Ego") }
    let(:held) do
      create(:giveaway_award, unit: unit_of("Celeste", code: "SECRE-TCODE-00009"), user: suspect, status: "held",
                              device_hash: "d" * 64, email_hash: "e" * 64, hold_reason: "device, email",
                              signals: { matches: [{ user_id: member.id, award_id: key_award.id, by: %w[device email] },
                                                   { user_id: 0, award_id: nil, by: %w[device] }],
                                         same_ip: 2, new_account: true })
    end

    before { held }

    it "is on the list of giveaways and has a tab, for whoever runs the giveaway" do
      sign_in moderator
      get admin_giveaways_path
      expect(response.body).to include("Prizes to check: 1", "To check: 1")
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("1 prize to check")
      get admin_giveaway_awards_path(state: "held")
      expect(response.body).to include("Prizes to check", "@alter", "Check it",
                                       "same device as another winner · same mailbox as another winner · " \
                                       "same internet address as 2 other participants · new account")
      sign_in create(:user, :tag_moderator)
      get admin_giveaways_path
      expect(response.body).not_to include("to check")
    end

    it "shows both accounts side by side, what they have in common, and no hashes or addresses" do
      sign_in moderator
      get admin_giveaway_award_path(held)
      accounts = Nokogiri::HTML(response.body).css(".giveaway-compare__account").map { |node| node.text.squish }
      expect(accounts.size).to eq(2)
      expect(accounts.first).to include("This member", "@alter", "Alter Ego", "Celeste", "Being checked")
      expect(accounts.last).to include("@gabe", "Hades", "Key given", "Same device", "Same mailbox")
      expect(response.body).not_to match(/d{64}|e{64}|#{suspect.email}|#{member.email}|SECRE/)
      expect(response.body).not_to match(/\bban\b|Banned/i)
      expect(response.body).not_to include("Take the prize back")
    end

    it "filters marked prizes, also for the file" do
      sign_in moderator
      get admin_giveaway_awards_path(marked: 1, format: :csv)
      expect(csv.pluck("Member")).to eq(["alter"])
      expect(csv.first["Marks"]).to start_with("same device as another winner")
      expect(response.body).not_to match(/\h{64}/)
    end

    it "gives the prize when it is approved" do
      sign_in moderator
      patch approve_admin_giveaway_award_path(held), headers: json
      expect(response.parsed_body).to eq("location" => admin_giveaway_award_path(held))
      expect(held.reload).to be_delivered
      get admin_giveaway_award_path(held)
      expect(response.body).to include("Checked", "@#{moderator.username}", "Looks like another account")
      patch approve_admin_giveaway_award_path(held), headers: json
      expect(errors.sole).to include("already approved")
    end

    it "takes the prize back when it is rejected; only admins ban from everything" do
      sign_in moderator
      expect do
        patch reject_admin_giveaway_award_path(held), headers: json, params: { ban: 1 }
      end.to raise_error(Pundit::NotAuthorizedError)
      expect(held.reload).to be_held

      patch reject_admin_giveaway_award_path(held), headers: json, params: { reason: "One each" }
      expect(held.reload).to have_attributes(status: "revoked", revoke_reason: "One each")
      expect(GiveawayBan.count).to eq(0)
      get admin_giveaway_award_path(held)
      expect(response.body).to include("Blocked in this giveaway")
    end

    it "bans at the same time when an admin says so, and shows the ban to admins only" do
      sign_in admin
      get admin_giveaway_award_path(held)
      expect(response.body).to include("Also ban @alter from all giveaways")
      patch reject_admin_giveaway_award_path(held), headers: json, params: { ban: 1 }
      expect(GiveawayBan.sole.user_id).to eq(suspect.id)
      get admin_giveaway_award_path(held)
      expect(response.body).to include("Banned from all giveaways")
      sign_in moderator
      get admin_giveaway_award_path(held)
      expect(response.body).not_to include("Banned")
      get admin_giveaway_giveaway_events_path(giveaway)
      expect(response.body).not_to include("ban from", "Ban lifted</td>")
    end

    it "shows a check without the other account when it is gone" do
      Users::Delete.call(member)
      sign_in moderator
      get admin_giveaway_award_path(held)
      expect(response.body).to include("@gabe", "This account is deleted.")
      held.update!(signals: {})
      get admin_giveaway_award_path(held)
      expect(response.body).to include("is not here any more")
    end
  end

  it "emails the winner again only when emails go out" do
    sign_in moderator
    post resend_admin_giveaway_award_path(key_award), headers: json
    expect(errors.sole).to include("switched off")
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    post resend_admin_giveaway_award_path(key_award), headers: json
    expect(response).to have_http_status(:ok)
    expect(Giveaways::DeliverAwardWorker.jobs.size).to eq(1)
  end

  it "gives an unused prize to a member and blocks and unblocks one" do
    sign_in moderator
    unit = unit_of("Celeste", code: "SECRE-TCODE-00002")
    giveaway.publish
    get admin_giveaway_path(giveaway)
    expect(response.body).to include("Give a prize to a member yourself")
    post admin_giveaway_giveaway_awards_path(giveaway), headers: json, params: {
      username: member.username, item_id: unit.item.id
    }
    award = GiveawayAward.sole
    expect(response.parsed_body).to eq("location" => admin_giveaway_award_path(award))

    patch block_admin_giveaway_giveaway_participations_path(giveaway), params: { username: "@Gabe", award_id: award.id }
    expect(response).to redirect_to(admin_giveaway_award_path(award))
    get admin_giveaway_giveaway_participations_path(giveaway, blocked: 1)
    expect(response.body).to include("@gabe", "Unblock", "1 prize")
    patch unblock_admin_giveaway_giveaway_participations_path(giveaway), params: { username: "gabe" }
    expect(giveaway.participations.sole).not_to be_blocked
    patch block_admin_giveaway_giveaway_participations_path(giveaway), headers: json, params: { username: "nobody" }
    expect(errors).to eq(["There is no member “nobody”."])
  end

  it "shows prizes of deleted accounts, held ones and raffles without breaking" do
    sign_in admin
    raffle = create(:giveaway, :raffle)
    drawn = create(:giveaway_award, unit: create(:giveaway_unit, item: create(:giveaway_item, giveaway: raffle)),
                                    source: "draw", status: "held")
    key_award.update!(status: "revoked", revoke_reason: "account_removed", user: nil)
    gift.update!(user: nil)
    get admin_giveaway_awards_path
    expect(response.body).to include("Being checked: 1", "the account was deleted")
    [drawn, key_award, gift].each do |award|
      get admin_giveaway_award_path(award)
      expect(response).to have_http_status(:ok)
    end
  end
end
