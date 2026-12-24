require "rails_helper"

RSpec.describe "Admin::Giveaways" do
  let(:admin) { create(:user, :admin) }
  let(:moderator) { create(:user, :tag_moderator) }
  let(:json) { { "Accept" => "application/json" } }
  let(:code) { "QWERT-ASDFG-ZXCVB" }

  def errors
    response.parsed_body["errors"]
  end

  # Every address inside a giveaway, as [verb, path, params].
  def nested_requests(giveaway)
    item = giveaway.items.first
    unit = giveaway.units.first
    import = { giveaway_import: { secret_lines: "Hades | #{code}" } }
    member = { username: giveaway.created_by.username }
    [[:get, admin_giveaway_path(giveaway)], [:get, edit_admin_giveaway_path(giveaway)],
     [:patch, admin_giveaway_path(giveaway), { giveaway: { title: "Taken over" } }],
     [:patch, publish_admin_giveaway_path(giveaway)], [:patch, cancel_admin_giveaway_path(giveaway)],
     [:delete, admin_giveaway_path(giveaway)],
     [:get, admin_giveaway_giveaway_events_path(giveaway)],
     [:post, admin_giveaway_giveaway_awards_path(giveaway), member.merge(item_id: item.id)],
     [:get, admin_giveaway_giveaway_participations_path(giveaway)],
     [:patch, block_admin_giveaway_giveaway_participations_path(giveaway), member],
     [:patch, unblock_admin_giveaway_giveaway_participations_path(giveaway), member],
     [:post, admin_giveaway_giveaway_items_path(giveaway), { giveaway_item: { title: "Card", copies: 1 } }],
     [:get, edit_admin_giveaway_giveaway_item_path(giveaway, item)],
     [:patch, admin_giveaway_giveaway_item_path(giveaway, item), { giveaway_item: { title: "Taken over" } }],
     [:delete, admin_giveaway_giveaway_item_path(giveaway, item)],
     [:post, preview_import_admin_giveaway_giveaway_items_path(giveaway), import],
     [:post, import_admin_giveaway_giveaway_items_path(giveaway), import],
     [:post, find_pictures_admin_giveaway_giveaway_items_path(giveaway)],
     [:post, join_admin_giveaway_giveaway_items_path(giveaway), { keep_id: item.id, extra_id: item.id }],
     [:get, admin_giveaway_giveaway_units_path(giveaway)],
     [:post, reveal_admin_giveaway_giveaway_unit_path(giveaway, unit)],
     [:patch, void_admin_giveaway_giveaway_unit_path(giveaway, unit)],
     [:delete, admin_giveaway_giveaway_unit_path(giveaway, unit)],
     [:post, export_admin_giveaway_giveaway_units_path(giveaway)]]
  end

  describe "who gets in" do
    let(:own) { create(:giveaway, :with_key, created_by: moderator, title: "Own giveaway") }
    let(:other) { create(:giveaway, :with_key, title: "Somebody else's giveaway") }

    it "answers 404 to visitors, members and suspended creators, everywhere" do
      suspended = own.created_by.tap { |user| user.add_role(:suspended) }
      [nil, create(:user), create(:user, :trusted), suspended].each do |user|
        user ? sign_in(user) : sign_out(:user)
        requests = nested_requests(own) + [[:get, admin_giveaways_path], [:get, new_admin_giveaway_path]]
        requests.each do |verb, path, params|
          expect { public_send(verb, path, params: params) }.to raise_error(Pundit::NotAuthorizedError), path
        end
      end
      expect(own.reload).to have_attributes(title: "Own giveaway", status: "draft")
      expect(ActionDispatch::ExceptionWrapper.status_code_for_exception("Pundit::NotAuthorizedError")).to eq(404)
    end

    it "shows a creator only their own giveaways, without the admin menu" do
      own
      other
      sign_in moderator
      get admin_giveaways_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Own giveaway", "You see only the giveaways you created")
      expect(response.body).not_to include("Somebody else")
      hrefs = Nokogiri::HTML(response.body).css("a[href]").pluck("href")
      expect(hrefs.grep(%r{\A/admin})).to all(start_with(admin_giveaways_path))
      expect(hrefs).not_to include(admin_giveaway_settings_path, admin_giveaway_events_path)
    end

    it "does not find anything in another creator's giveaway" do
      sign_in moderator
      nested_requests(other).each do |verb, path, params|
        expect { public_send(verb, path, params: params) }.to raise_error(ActiveRecord::RecordNotFound), path
      end
      expect(other.reload).to have_attributes(status: "draft", title: "Somebody else's giveaway")
      expect(GiveawayEvent.count).to eq(0)
    end

    it "does not find another giveaway's prizes and keys through an own one" do
      sign_in moderator
      expect { post reveal_admin_giveaway_giveaway_unit_path(own, other.units.first) }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { get edit_admin_giveaway_giveaway_item_path(own, other.items.first) }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { get admin_giveaway_giveaway_units_path(own, item_id: other.items.first.id) }
        .to raise_error(ActiveRecord::RecordNotFound)
    end

    it "keeps the settings and the site-wide log to admins" do
      sign_in moderator
      [[:get, admin_giveaway_settings_path], [:get, admin_giveaway_events_path],
       [:patch, admin_giveaway_settings_path, { giveaway_settings: { creator_roles: ["trusted"] } }]]
        .each do |verb, path, params|
          expect { public_send(verb, path, params: params) }.to raise_error(Pundit::NotAuthorizedError), path
        end
      expect(Settings::Giveaways.creator_roles).to eq(%w[super_moderator tag_moderator])
    end

    it "closes at once when the role is taken away or unticked" do
      sign_in moderator
      get admin_giveaway_path(own)
      expect(response).to have_http_status(:ok)

      Settings::Giveaways.creator_roles = []
      expect { get admin_giveaway_path(own) }.to raise_error(Pundit::NotAuthorizedError)

      Settings::Giveaways.creator_roles = %w[tag_moderator]
      moderator.remove_role(:tag_moderator, Tag.with_role(:tag_moderator, moderator).first)
      expect { get admin_giveaway_path(own) }.to raise_error(Pundit::NotAuthorizedError)
    end

    it "lets a trusted member and a personal giveaway admin in, and into nothing else" do
      Settings::Giveaways.creator_roles = %w[trusted]
      [create(:user, :trusted), create(:user, :single_resource_admin, resource: Giveaway)].each do |user|
        sign_in user
        get admin_giveaways_path
        expect(response).to have_http_status(:ok)
        [admin_path, admin_users_path, admin_articles_path, admin_votings_path, admin_config_path].each do |path|
          expect { get path }.to raise_error(Pundit::NotAuthorizedError), path
        end
      end
    end

    it "shows an admin everything, with the admin menu" do
      own
      other
      sign_in admin
      get admin_giveaways_path
      expect(response.body).to include("Own giveaway", "Somebody else", "by @#{moderator.username}", "Member Manager",
                                       admin_giveaway_settings_path)
      nested_requests(other).each do |verb, path|
        next unless verb == :get

        get path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  it "offers the tag for a post once the giveaway is published" do
    sign_in admin
    draft = create(:giveaway, :with_key, slug: "winter")
    get admin_giveaway_path(draft)
    expect(response.body).not_to include("{% giveaway")
    draft.publish
    get admin_giveaway_path(draft)
    expect(Nokogiri::HTML(response.body).at_css(".giveaway-embed-code").text).to eq("{% giveaway winter %}")
    get admin_giveaway_path(create(:giveaway, :raffle, :published, slug: "draw"))
    expect(response.body).to include("{% giveaway draw %}")
  end

  it "leads to the page members see" do
    sign_in create(:user, :super_admin)
    [create(:giveaway), create(:giveaway, :raffle)].each do |giveaway|
      get admin_giveaway_path(giveaway)
      expect(response.body).to include(%(href="/giveaways/#{giveaway.slug}"))
    end
  end

  describe "a raffle" do
    let(:raffle) { create(:giveaway, :raffle, :published, title: "Big draw", created_by: moderator) }

    before do
      allow(Settings::Giveaways).to receive(:enabled).and_return(true)
      sign_in moderator
    end

    def main
      Nokogiri::HTML(response.body).at_css("main")
    end

    def text
      main.text.squish
    end

    def draw_form
      main.at_css("form[action='#{draw_admin_giveaway_path(raffle)}']")
    end

    def entrant(**attributes)
      user = create(:user, reputation_score: 10, created_at: 1.year.ago)
      create(:giveaway_participation, giveaway: raffle, user: user, entered_at: Time.current, **attributes)
      user
    end

    it "says how many take part and what happens with the draw" do
      2.times { entrant }
      get admin_giveaway_path(raffle)
      expect(text).to include("Entrants: 2", "The site draws the winners on", "Kyiv time")
      expect(draw_form).to be_nil

      raffle.update_columns(closes_at: 1.minute.ago)
      get admin_giveaway_path(raffle)
      expect(text).to include("draws the winners within a few minutes")
      expect(draw_form.at_css("button").text).to eq("Draw now")
      expect(draw_form["data-confirm"]).to include("Draw 1 prize now?")

      Giveaways::Raffle::Draw.call(giveaway: raffle)
      get admin_giveaway_path(raffle)
      expect(text).to include("The winners were drawn on")
      expect(draw_form).to be_nil
    end

    it "is on the list with the number of entrants" do
      2.times { entrant }
      get admin_giveaways_path
      expect(text).to match(/Big draw.*Entrants ?2/)
      expect(text).not_to include("not drawn")
    end

    it "draws again for prizes that are left" do
      2.times { entrant }
      raffle.update_columns(closes_at: 1.minute.ago)
      first = Giveaways::Raffle::Draw.call(giveaway: raffle).awards.sole
      create(:giveaway_unit, item: raffle.items.sole)
      get admin_giveaways_path
      expect(text).to include("1 prize not drawn")
      get admin_giveaway_path(raffle)
      expect(draw_form.at_css("button").text).to eq("Draw for the remaining 1 prize")
      expect(draw_form["data-confirm"]).to include("among the 1 entrant who had no prize")

      prizes = draw_form.at_css("input[name=prizes]")["value"]
      post draw_admin_giveaway_path(raffle), params: { prizes: prizes }
      second = raffle.awards.order(:id).last
      expect(second.user).not_to eq(first.user)
      expect(flash[:success]).to eq("1 winner: @#{second.user.username}.")
      # Pressed twice.
      post draw_admin_giveaway_path(raffle), params: { prizes: prizes }
      expect(raffle.awards.count).to eq(2)

      create(:giveaway_unit, item: raffle.items.sole)
      get admin_giveaway_path(raffle)
      expect(text).to include("every entrant has had one")
      expect(draw_form).to be_nil
    end

    it "doesn't promise a draw while giveaways are switched off" do
      raffle.update_columns(closes_at: 1.minute.ago)
      allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      get admin_giveaway_path(raffle)
      expect(text).to include("when giveaways are switched on again")
      expect(draw_form).to be_nil
    end

    it "says when nobody could win" do
      raffle.update_columns(closes_at: 1.minute.ago)
      post draw_admin_giveaway_path(raffle), params: { prizes: 1 }
      expect(flash[:success]).to eq("Nobody won: there is no entrant left who may take part.")
      expect(raffle.reload.phase).to eq(:drawn)
    end

    it "lets only people who manage the raffle draw" do
      entrant
      raffle.update_columns(closes_at: 1.minute.ago)
      sign_in create(:user, :tag_moderator)
      expect { post draw_admin_giveaway_path(raffle) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(raffle.awards).to be_empty
    end

    it "lists the entrants with marks on both accounts of a pair, and filters them" do
      first = entrant
      second = entrant(flags: { "matches" => [{ "user_id" => first.id, "by" => %w[device email] }] })
      left = entrant(entered_at: nil)
      get admin_giveaway_giveaway_participations_path(raffle)
      expect(text).to include("Entrants: 2", "Maybe one person: 2", "@#{left.username}", "doesn't take part",
                              "same device and same mailbox as @#{first.username}",
                              "same device and same mailbox as @#{second.username}")
      get admin_giveaway_giveaway_participations_path(raffle, marked: 1)
      expect(text).to include("@#{first.username}", "@#{second.username}")
      expect(text).not_to include("@#{left.username}")

      # Marks don't outlive the account they are about.
      second.destroy!
      get admin_giveaway_giveaway_participations_path(raffle)
      expect(text).not_to include("Maybe one person", "@#{second.username}")
    end

    it "has a form without the settings of a pool, and explains the draw time after the draw" do
      get edit_admin_giveaway_path(raffle)
      expect(text).to include("Draw winners at", "Kyiv time", "One chance per person")
      expect(text).not_to match(/reroll/i)
      raffle.update_columns(closes_at: 1.hour.ago, drawn_at: 1.minute.ago)
      get edit_admin_giveaway_path(raffle)
      expect(text).to include("A later time opens the raffle again")
      get edit_admin_giveaway_path(create(:giveaway, created_by: moderator))
      expect(text).not_to include("Draw winners at")
    end

    it "says in clear words why it can't be published" do
      draft = create(:giveaway, :raffle, created_by: moderator, closes_at: nil)
      problems = lambda do
        patch publish_admin_giveaway_path(draft)
        expect(draft.reload).to be_draft
        flash[:danger]
      end
      expect(problems.call).to include("Add at least one prize before publishing")
      create(:giveaway_unit, item: create(:giveaway_item, giveaway: draft))
      expect(problems.call).to include("Set the time of the draw")
      draft.update_columns(closes_at: 1.minute.ago)
      expect(problems.call).to include("The time of the draw must be in the future. It is in Kyiv time")
    end
  end

  describe "creating and changing" do
    before { sign_in moderator }

    it "asks for the kind, then shows a short form" do
      get new_admin_giveaway_path
      expect(response.body).to include("kind=pool", "kind=raffle")

      get new_admin_giveaway_path(kind: "pool")
      page = Nokogiri::HTML(response.body)
      visible = page.css("form.giveaway-form input:not([type=hidden])").reject { |i| i.ancestors("details").any? }
      expect(visible.pluck("name"))
        .to eq(%w[giveaway[title] giveaway[min_reputation] giveaway[require_account_before_start]])
      expect(page.at_css("details.giveaway-form__advanced")["open"]).to be_nil
      expect(page.css("tbody [data-giveaway-tiers-target=row]").size).to eq(4)

      get new_admin_giveaway_path(kind: "raffle")
      expect(response.body).to include("raffle[secret_lines]")
      expect(response.body).not_to include("giveaway[tiers]", "giveaway[base_rerolls]")
    end

    # giveaway_form_controller.js sends these forms; with data-remote rails-ujs
    # would send each of them a second time.
    it "sends no form twice" do
      giveaway = create(:giveaway, :with_key, created_by: moderator)
      sign_in admin
      [new_admin_giveaway_path(kind: "pool"), new_admin_giveaway_path(kind: "raffle"),
       edit_admin_giveaway_path(giveaway), admin_giveaway_path(giveaway), admin_giveaway_settings_path,
       edit_admin_giveaway_giveaway_item_path(giveaway, giveaway.items.first)].each do |path|
        get path
        forms = Nokogiri::HTML(response.body).css("form.giveaway-form")
        expect(forms).to be_present
        expect(forms.pluck("data-remote").compact).to be_empty, path
      end
    end

    it "creates a pool for the person who sent it, whatever the form says" do
      post admin_giveaways_path, headers: json, params: {
        giveaway: { kind: "pool", title: "Winter pool", min_reputation: 20, created_by_id: admin.id,
                    status: "published",
                    tiers: [{ min_reputation: "" }, { min_reputation: "100", rerolls: "3", awards: "2" }] }
      }
      giveaway = Giveaway.last
      expect(response.parsed_body).to eq("location" => admin_giveaway_path(giveaway))
      expect(giveaway).to have_attributes(
        created_by_id: moderator.id, status: "draft", min_reputation: 20,
        tiers: [{ "min_reputation" => 100, "rerolls" => 3, "awards" => 2 }]
      )
    end

    it "answers with English errors and saves nothing" do
      allow(Settings::UserExperience).to receive(:default_locale).and_return("uk")
      post admin_giveaways_path, headers: json, params: { locale: "uk", giveaway: { kind: "pool", title: "" } }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(errors).to eq(["Title can't be blank"])
      post admin_giveaways_path, headers: json, params: { giveaway: { kind: "auction", title: "x" } }
      expect(errors).to eq(["Choose a pool or a raffle."])
      expect(Giveaway.count).to eq(0)
    end

    it "removes all bonus lines when none are left in the form" do
      giveaway = create(:giveaway, created_by: moderator, tiers: Giveaways::Tiers::PRESETS["big"])
      patch admin_giveaway_path(giveaway), headers: json, params: { giveaway: { tiers: [{ min_reputation: "" }] } }
      expect(giveaway.reload.tiers).to eq([])
    end

    it "logs the names of changed settings, not their values" do
      giveaway = create(:giveaway, created_by: moderator)
      patch admin_giveaway_path(giveaway), headers: json,
                                           params: { giveaway: { title: "New", notify_email: "me@example.com" } }
      expect(giveaway.events.last).to have_attributes(
        action: "giveaway_settings_changed", actor_id: moderator.id,
        data: { "giveaway_title" => "New", "changed" => %w[title notify_email] }
      )
      expect(response.parsed_body["location"]).to eq(admin_giveaway_path(giveaway))
    end

    it "sets how long the cards are kept for a member, for pools only" do
      giveaway = create(:giveaway, created_by: moderator)
      get edit_admin_giveaway_path(giveaway)
      field = Nokogiri::HTML(response.body).at_css("input[name='giveaway[offer_hold_minutes]']")
      expect(field.to_h).to include("value" => "3", "min" => "0", "max" => "60")

      patch admin_giveaway_path(giveaway), headers: json, params: { giveaway: { offer_hold_minutes: "10" } }
      expect(giveaway.reload.offer_hold_minutes).to eq(10)
      expect(giveaway.events.last.data["changed"]).to eq(["offer_hold_minutes"])

      ["61", ""].each do |value|
        patch admin_giveaway_path(giveaway), headers: json, params: { giveaway: { offer_hold_minutes: value } }
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(giveaway.reload.offer_hold_minutes).to eq(10)

      raffle = create(:giveaway, :raffle, created_by: moderator)
      get edit_admin_giveaway_path(raffle)
      expect(response.body).not_to include("offer_hold_minutes")
    end

    it "asks for an address when the creator's account has none" do
      moderator.update_columns(email: nil)
      get new_admin_giveaway_path(kind: "pool")
      field = Nokogiri::HTML(response.body).at_css("[name='giveaway[notify_email]']")
      expect(field.ancestors("details")).to be_empty
    end
  end

  describe "creating a raffle" do
    before { sign_in moderator }

    def create_raffle(raffle, **giveaway)
      post admin_giveaways_path, headers: json, params: {
        giveaway: { kind: "raffle", title: "", closes_at: 3.days.from_now.iso8601, **giveaway }, raffle: raffle
      }
    end

    it "takes the game and its keys in one go and names the raffle after the game" do
      create_raffle({ prize: "https://store.steampowered.com/app/1145360/Hades_II/",
                      secret_lines: "#{code}\r\n\r\nKEYAA-KEYAA-00002" })
      giveaway = Giveaway.last
      expect(giveaway).to have_attributes(kind: "raffle", title: "Hades II", created_by_id: moderator.id)
      expect(giveaway.items.first).to have_attributes(steam_app_id: 1_145_360, delivery: "key")
      expect(giveaway.units.map(&:code)).to eq([code, "KEYAA-KEYAA-00002"])
      patch publish_admin_giveaway_path(giveaway)
      expect(giveaway.reload).to be_published
    end

    it "asks about keys that don't look like keys before it saves anything" do
      raffle = { prize: "Hades", secret_lines: "#{code}\nSteam gift\nEU" }
      create_raffle(raffle)
      expect(errors).to eq(["Line 3: a key must have 4 to 500 characters",
                            "Line 2: “Steam gift” doesn't look like a key."])
      token = response.parsed_body["doubtful"]
      expect([Giveaway.where(kind: "raffle").count, GiveawayUnit.count]).to eq([0, 0])

      raffle[:secret_lines] = "#{code}\nSteam gift"
      create_raffle({ **raffle, doubtful: token })
      expect(Giveaway.last.units.map(&:code)).to contain_exactly(code, "Steam gift")
      create_raffle({ **raffle, secret_lines: "Another text", doubtful: token })
      expect(errors.sole).to include("not the one you checked")
    end

    it "takes copies to send by hand" do
      create_raffle({ prize: "Steam card 800 UAH", copies: "2" })
      item = Giveaway.last.items.first
      expect(item).to have_attributes(title: "Steam card 800 UAH", delivery: "manual", platform: "other")
      expect(item.units.count).to eq(2)
    end

    it "can be saved without a prize" do
      create_raffle({ prize: "", secret_lines: "", copies: "" }, title: "Later")
      expect(Giveaway.last.items).to be_empty
    end

    it "saves nothing and never repeats a key when something is wrong" do
      create(:giveaway_unit, code: "KEYST-ORED1-00001")
      count = Giveaway.count
      {
        { prize: "", secret_lines: code } => "Say what the prize is: a Steam link or a title.",
        { prize: "Hades" } => "Paste at least one key, or say how many copies you will send by hand.",
        { prize: "Hades", secret_lines: code, copies: "2" } =>
          "Paste keys or give a number of copies, not both. You can add the other kind later.",
        { prize: "Hades", copies: "0" } => "Copies to send by hand: a number from 1 to 100.",
        { prize: "https://gog.com/hades", secret_lines: code } =>
          "Prize: the link is not a Steam game page: write the title instead.",
        { prize: "Hades", secret_lines: "#{code}\nKEYST-ORED1-00001\n#{code}" } =>
          "Line 2: the key …0001 is already in a giveaway",
        { prize: "1145360", secret_lines: code } => "Title can't be blank"
      }.each do |raffle, message|
        create_raffle(raffle)
        expect(response).to have_http_status(:unprocessable_entity)
        expect(errors.first).to eq(message)
        expect(response.body).not_to include(code)
      end
      expect([Giveaway.count, GiveawayUnit.count, GiveawayEvent.count]).to eq([count, 1, 0])
    end
  end

  describe "publishing, cancelling and deleting" do
    before { sign_in moderator }

    let(:giveaway) { create(:giveaway, :with_key, created_by: moderator) }

    it "publishes, cancels and explains what publishing again does" do
      patch publish_admin_giveaway_path(giveaway)
      expect(giveaway.reload).to be_published
      patch cancel_admin_giveaway_path(giveaway)
      expect(giveaway.reload).to be_cancelled

      get admin_giveaway_path(giveaway)
      expect(response.body).to include("Publish again", "members can take part again with the unused prizes")
      patch cancel_admin_giveaway_path(giveaway)
      expect(giveaway.events.order(:id).pluck(:action)).to eq(%w[giveaway_published giveaway_cancelled])
    end

    it "publishes once when the button is pressed twice" do
      2.times { patch publish_admin_giveaway_path(giveaway) }
      expect(flash[:success]).to eq("Published.")
      expect(giveaway.events.where(action: "giveaway_published").count).to eq(1)
    end

    it "has no pages in other formats" do
      sign_in create(:user, :admin)
      [admin_giveaways_path(format: :json), admin_giveaway_path(giveaway, format: :json),
       new_admin_giveaway_path(format: :xml), edit_admin_giveaway_path(giveaway, format: :json),
       admin_giveaway_awards_path(format: :json), admin_giveaway_settings_path(format: :json),
       admin_giveaway_giveaway_units_path(giveaway, format: :json)].each do |path|
        expect { get path }.to raise_error(ActiveRecord::RecordNotFound), path
      end
    end

    it "says why an empty giveaway can't be published" do
      empty = create(:giveaway, created_by: moderator)
      patch publish_admin_giveaway_path(empty)
      expect(flash[:danger]).to eq("Not published yet: Add at least one prize before publishing.")
      expect(empty.reload).to be_draft
    end

    it "deletes a giveaway but not one with given prizes" do
      delete admin_giveaway_path(giveaway)
      expect(Giveaway.exists?(giveaway.id)).to be(false)
      expect(GiveawayEvent.last).to have_attributes(action: "giveaway_deleted", giveaway_id: nil)

      given = create(:giveaway, :with_key, created_by: moderator)
      given.units.update_all(status: "assigned")
      delete admin_giveaway_path(given)
      expect(flash[:danger]).to include("Cancel it instead")
      expect(given.reload.events).to be_empty
    end
  end

  describe "prizes and keys" do
    let(:giveaway) { create(:giveaway, created_by: moderator) }
    let(:paste) { "Hades | #{code}\n2048 | KEYNN-UMBER-00001\nHades | #{code.downcase}\nno separator here" }

    before { sign_in moderator }

    def import(path = import_admin_giveaway_giveaway_items_path(giveaway), text: paste)
      post path, headers: json, params: { giveaway_import: { secret_lines: text, platform: "steam" } }
    end

    it "previews without a key in the answer and without saving" do
      import(preview_import_admin_giveaway_giveaway_items_path(giveaway))
      html = response.parsed_body["html"]

      expect(html).to include("Hades", "Add 2 keys", "Line 3: the key …xcvb is repeated in this paste",
                              "Line 4: no key", "Steam app 2048", "https://store.steampowered.com/app/2048/",
                              "“2048 (2014)”")
      expect(html).not_to match(/#{code}|KEYNN-UMBER-00001/i)
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(GiveawayItem.count).to eq(0)
    end

    describe "with cells that don't look like keys" do
      let(:paste) { "Game\tStore\tCode\nHades\tSteam\t#{code}\nTunic\t<b>GOG.com</b>\tKEYNN-UMBER-00001" }
      let(:path) { preview_import_admin_giveaway_giveaway_items_path(giveaway) }

      def fragment(**options)
        post path, headers: json, params: { giveaway_import: { secret_lines: paste, **options } }
        Nokogiri::HTML.fragment(response.parsed_body["html"])
      end

      it "names them in the preview and leaves them out, unless the box in it is ticked" do
        preview = fragment
        expect(preview.text.squish).to include("Steam, line 2", "<b>GOG.com</b>, line 3", "Add 2 keys",
                                               "Line 1: this is the header of the table")
        box = preview.at_css("input[type=checkbox]")
        expect(box["checked"]).to be_nil

        ticked = fragment(doubtful: box["value"])
        expect(ticked.text).to include("will be added as keys", "Add 4 keys")
        expect(ticked.at_css("input[type=checkbox]")["checked"]).to be_present

        import
        expect(flash[:success]).to eq("Added 2 keys for 2 games. Skipped: 2 cells that didn't look like a key; " \
                                      "Line 1: this is the header of the table.")
        expect(giveaway.units.map(&:code)).to contain_exactly(code, "KEYNN-UMBER-00001")
      end

      it "imports what was shown with the ticked box, and nothing after the text has changed" do
        token = fragment.at_css("input[type=checkbox]")["value"]
        post import_admin_giveaway_giveaway_items_path(giveaway), headers: json, params: {
          giveaway_import: { secret_lines: paste.sub("Steam", "Epic"), doubtful: token }
        }
        expect(errors).to eq(["The list is not the one you checked. Look at it again."])
        expect(giveaway.units.count).to eq(0)

        post import_admin_giveaway_giveaway_items_path(giveaway), headers: json, params: {
          giveaway_import: { secret_lines: paste, doubtful: token }
        }
        expect(giveaway.units.map(&:code)).to contain_exactly(code, "KEYNN-UMBER-00001", "Steam", "<b>GOG.com</b>")
      end
    end

    it "imports, and no page shows a key afterwards" do
      import
      expect(response.parsed_body).to eq("location" => admin_giveaway_path(giveaway))
      expect(giveaway.units.count).to eq(2)

      pages = [admin_giveaway_path(giveaway), admin_giveaway_giveaway_units_path(giveaway), admin_giveaways_path,
               admin_giveaway_giveaway_events_path(giveaway), edit_admin_giveaway_path(giveaway),
               edit_admin_giveaway_giveaway_item_path(giveaway, giveaway.items.first)]
      pages.each do |path|
        get path
        expect(response.body).not_to match(/#{code}|KEYNN-UMBER-00001/i), path
        expect(response.body).not_to include(giveaway.units.first.encrypted_code, giveaway.units.first.code_digest)
        expect(response.headers["Cache-Control"]).to include("no-store")
      end
      expect(AuditLog.all.map(&:data).to_s).not_to match(/#{code}/i)
    end

    it "answers with the reasons when nothing can be added" do
      import(text: "no separator here")
      expect(errors).to eq(["No new keys.", "Line 1: no key: put “|” or a tab between the game and the key"])
      import(text: "")
      expect(errors).to eq(["Nothing to import: paste at least one line."])
    end

    it "shows a key on request only, without caching, and logs it first" do
      import
      unit = giveaway.units.first
      post reveal_admin_giveaway_giveaway_unit_path(giveaway, unit), headers: json
      expect(response.parsed_body).to eq("code" => code)
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(giveaway.events.last).to have_attributes(
        action: "key_revealed_by_admin", actor_id: moderator.id,
        data: { "giveaway_title" => giveaway.title, "item_title" => "Hades", "unit_id" => unit.id, "ending" => "XCVB" }
      )
    end

    it "does not show a key when the log can't be written" do
      import
      allow(GiveawayEvent).to receive(:create!).and_raise(ActiveRecord::ConnectionFailed)
      expect { post reveal_admin_giveaway_giveaway_unit_path(giveaway, giveaway.units.first), headers: json }
        .to raise_error(ActiveRecord::ConnectionFailed)
      expect(response&.body.to_s).not_to include(code)
    end

    it "explains a key that can't be decrypted any more" do
      import
      unit = giveaway.units.first
      unit.update_columns(encrypted_code: "v1:broken")
      post reveal_admin_giveaway_giveaway_unit_path(giveaway, unit), headers: json
      expect(errors.first).to include("SECRET_KEY_BASE")
      post export_admin_giveaway_giveaway_units_path(giveaway)
      expect(flash[:danger]).to include("SECRET_KEY_BASE")
    end

    it "downloads unused keys of this giveaway only" do
      import(text: "=cmd | #{code}\nTunic | KEYUS-ED111-00001")
      giveaway.units.last.update!(status: "assigned")
      create(:giveaway_unit, code: "KEYELSEWHERE")
      post export_admin_giveaway_giveaway_units_path(giveaway)

      expect(CSV.parse(response.body.delete_prefix("\uFEFF")))
        .to eq([["Game", "Platform", "Steam app", "Key"], ["'=cmd", "steam", nil, code]])
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(giveaway.events.last).to have_attributes(action: "keys_exported", data: include("keys" => 1))
    end

    it "never lets a pasted key run as a formula in a downloaded file" do
      item = create(:giveaway_item, giveaway: giveaway)
      %w[=1+1+1 +2+2+2 -3+3+3 @SUM(1)].each { |formula| create(:giveaway_unit, item: item, code: formula) }
      post export_admin_giveaway_giveaway_units_path(giveaway)

      expect(CSV.parse(response.body, headers: true).pluck("Key")).to eq(%w['=1+1+1 '+2+2+2 '-3+3+3 '@SUM(1)])
    end

    it "puts aside and deletes unused keys, never given ones" do
      import
      first, second = giveaway.units.order(:id)
      patch void_admin_giveaway_giveaway_unit_path(giveaway, first)
      expect(first.reload).to be_void
      delete admin_giveaway_giveaway_unit_path(giveaway, first)
      expect(GiveawayUnit.exists?(first.id)).to be(false)

      second.update!(status: "assigned")
      patch void_admin_giveaway_giveaway_unit_path(giveaway, second)
      delete admin_giveaway_giveaway_unit_path(giveaway, second)
      expect(second.reload).to be_assigned
      expect(giveaway.events.order(:id).pluck(:action)).to eq(%w[keys_imported unit_voided unit_deleted])
    end

    it "adds a prize sent by hand and more copies of it" do
      post admin_giveaway_giveaway_items_path(giveaway), headers: json, params: {
        giveaway_item: { title: "Steam card", copies: "2", winner_prompt: "Your profile link", delivery: "key" }
      }
      item = giveaway.items.first
      expect(item).to have_attributes(title: "Steam card", delivery: "manual", platform: "other")
      expect(item.units.count).to eq(2)

      patch admin_giveaway_giveaway_item_path(giveaway, item), headers: json,
                                                               params: { giveaway_item: { title: "Card", copies: "3" } }
      expect(item.reload.title).to eq("Card")
      expect(item.units.count).to eq(5)

      [["", "Copies must be"], ["1000", "Copies must be"]].each do |copies, message|
        post admin_giveaway_giveaway_items_path(giveaway), headers: json,
                                                           params: { giveaway_item: { title: "Card", copies: copies } }
        expect(errors.first).to start_with(message)
      end
    end

    it "switches a prize off and deletes it" do
      import
      item = giveaway.items.first
      patch admin_giveaway_giveaway_item_path(giveaway, item), params: { giveaway_item: { active: "0" } }
      expect(response).to redirect_to(admin_giveaway_path(giveaway))
      expect(item.reload.active).to be(false)
      delete admin_giveaway_giveaway_item_path(giveaway, item)
      expect(giveaway.items.reload.map(&:title)).to eq(["Steam app 2048"])
      expect(giveaway.events.order(:id).last).to have_attributes(action: "item_deleted", data: include("units" => 1))
    end

    it "warns when nobody would be told about a prize to send by hand" do
      get admin_giveaway_path(giveaway)
      expect(response.body).to include(moderator.email)
      moderator.update_columns(email: nil)
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("We don't know whom to email")
    end
  end

  describe "settings" do
    before { sign_in admin }

    let(:values) do
      s = Settings::Giveaways
      { enabled: "0", fulfilment_email: "", key_in_email: "1", default_min_reputation: s.default_min_reputation.to_s,
        default_require_account_before_start: "1", default_duplicate_policy: "hold", default_credit_award_cost: "250",
        new_account_days: "30", fingerprint_retention_days: "180", creator_roles: ["", *s.creator_roles],
        default_tiers: [{ min_reputation: "" }, *s.default_tiers] }
    end

    def save(changes)
      patch admin_giveaway_settings_path, headers: json, params: { giveaway_settings: values.merge(changes) }
    end

    it "explains what ticked people see" do
      get admin_giveaway_settings_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("only the giveaways they created", "Tag moderators", "Trusted members")
      boxes = Nokogiri::HTML(response.body).css("[name='giveaway_settings[creator_roles][]'][checked]")
      expect(boxes.pluck("value")).to eq(%w[super_moderator tag_moderator])
    end

    it "saves and logs only what changed" do
      changes = { creator_roles: ["", "trusted"], default_min_reputation: "25", key_in_email: "0" }
      save(changes)
      expect(response.parsed_body).to eq("location" => admin_giveaway_settings_path)
      expect(Settings::Giveaways).to have_attributes(creator_roles: ["trusted"], default_min_reputation: 25,
                                                     key_in_email: false)
      expect(GiveawayEvent.last.data["changed"]).to contain_exactly("creator_roles", "default_min_reputation",
                                                                    "key_in_email")
      expect(Settings::Giveaways.where.not(var: GiveawayEvent.last.data["changed"])).to be_empty

      expect { save(changes) }.not_to change(GiveawayEvent, :count)
      save(creator_roles: [""])
      expect(Settings::Giveaways.allowed_creator_roles).to eq([])
    end

    it "saves nothing when one value is wrong" do
      save(default_min_reputation: "25", fulfilment_email: "nope")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(errors).to eq(["Fulfilment email is invalid"])
      save(default_min_reputation: "")
      expect(errors).to eq(["Default min reputation must be a whole number."])
      save(creator_roles: ["warned"])
      expect(errors.first).to include("Unknown creator roles")
      expect(Settings::Giveaways.default_min_reputation).to eq(10)
      expect(GiveawayEvent.count).to eq(0)
    end
  end

  describe "log" do
    it "shows a creator the log of an own giveaway and an admin the whole one" do
      giveaway = create(:giveaway, :with_key, created_by: moderator, title: "First")
      Giveaways::Log.call("keys_imported", giveaway: giveaway, actor: moderator, keys: 9, duplicates: 1)
      Giveaways::Log.call("giveaway_published", giveaway: create(:giveaway, title: "Second"), actor: admin)

      sign_in moderator
      get admin_giveaway_giveaway_events_path(giveaway)
      expect(response.body).to include("Keys added", "keys: 9 · duplicates: 1", "@#{moderator.username}")
      expect(response.body).not_to include("Second")

      sign_in admin
      get admin_giveaway_events_path
      expect(response.body).to include("First", "Second", "Giveaway published")
    end

    it "is filtered and downloaded as a file no spreadsheet runs" do
      giveaway = create(:giveaway, title: "=cmd()")
      member = create(:user, username: "gabe")
      Giveaways::Log.call("award_created", giveaway: giveaway, user: member, actor: member)
      Giveaways::Log.call("giveaway_published", giveaway: giveaway, actor: admin)
      GiveawayEvent.where(action: "giveaway_published").update_all(created_at: 1.month.ago)
      sign_in admin

      { { who: "@GAB" } => "Got a prize", { what: "giveaway_published" } => "Giveaway published",
        { from: 2.days.ago.to_date } => "Got a prize",
        { to: 2.days.ago.to_date } => "Giveaway published" }.each do |filter, found|
        get admin_giveaway_events_path(format: :csv, **filter)
        rows = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
        expect(rows.pluck("What")).to eq([found]), filter.to_s
        expect(rows.first["Giveaway"]).to eq("'=cmd()")
      end
      get admin_giveaway_events_path(from: "nonsense", who: "gab")
      expect(Nokogiri::HTML(response.body).css(".giveaway-log tbody tr").size).to eq(1)
    end
  end

  it "keeps the address /giveaways free" do
    expect(ReservedWords.all).to include("giveaways")
    expect(build(:user, username: "giveaways")).not_to be_valid
    expect(build(:organization, slug: "giveaways")).not_to be_valid
  end

  describe "titles and pictures" do
    let(:giveaway) { create(:giveaway, created_by: moderator) }
    let(:worker) { Giveaways::FetchItemMetadataWorker }

    before do
      sign_in moderator
      worker.clear
    end

    def queued
      worker.jobs.map { |job| job["args"].first }
    end

    it "starts the search after an import and after a new raffle" do
      post import_admin_giveaway_giveaway_items_path(giveaway),
           params: { giveaway_import: { secret_lines: "Hades | #{code}\n504230 | #{code}2" } }, headers: json
      expect(queued).to eq(giveaway.items.ids)

      post admin_giveaways_path,
           params: { giveaway: { kind: "raffle", title: "Raffle", closes_at: 1.day.from_now },
                     raffle: { prize: "Hades II", copies: 2 } }, headers: json
      expect(queued.last).to eq(Giveaway.last.items.first.id)
    end

    it "doesn't look for the picture of a card sent by hand until somebody asks" do
      post admin_giveaway_giveaway_items_path(giveaway),
           params: { giveaway_item: { title: "Steam card, 800 UAH", copies: 1 } }, headers: json
      item = giveaway.items.first
      expect(item.metadata_status).to eq("skipped")
      expect(queued).to be_empty

      get admin_giveaway_path(giveaway)
      expect(response.body).to include("No picture.", "Find a picture")
      post find_pictures_admin_giveaway_giveaway_items_path(giveaway), params: { id: item.id }
      expect(item.reload.metadata_status).to eq("pending")
      expect(queued).to eq([item.id])
    end

    it "shows what is being looked for, what is missing, and tries all failed ones again" do
      create(:giveaway_item, giveaway: giveaway, title: "Looking")
      failed = create_list(:giveaway_item, 2, giveaway: giveaway, metadata_status: "failed")
      create(:giveaway_item, giveaway: giveaway, title: "Found", metadata_status: "ok",
                             game: create(:game, igdb_cover_image_id: "abc"))
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("1 prize left", "Looking for the picture", "2 prizes without a picture",
                                       "Try again for 2", 'data-giveaway-prizes-pending-value="true"')

      get admin_giveaway_path(giveaway, pictures: "missing")
      expect(response.body).not_to include("Found")

      post find_pictures_admin_giveaway_giveaway_items_path(giveaway)
      expect(failed.map { |item| item.reload.metadata_status }).to eq(%w[pending pending])
    end

    it "offers to try again when the search got lost" do
      item = create(:giveaway_item, giveaway: giveaway)
      item.update_columns(updated_at: 1.hour.ago)
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("Try again")
      expect(response.body).not_to include("Looking for the picture")
    end

    it "keeps an uploaded picture out of the search" do
      item = create(:giveaway_item, giveaway: giveaway)
      patch admin_giveaway_giveaway_item_path(giveaway, item),
            params: { giveaway_item: { image: fixture_file_upload("800x600.png", "image/png") } }
      expect(item.reload).to have_attributes(metadata_status: "skipped", image: be_present)
      expect(queued).to be_empty

      post find_pictures_admin_giveaway_giveaway_items_path(giveaway), params: { id: item.id }
      expect(item.reload.metadata_status).to eq("skipped")
    end

    it "warns about one game added twice in a pool and joins it with one click" do
      keep = create(:giveaway_item, giveaway: giveaway, title: "Celeste")
      extra = create(:giveaway_item, giveaway: giveaway, title: "CELESTE", steam_app_id: 504_230)
      create(:giveaway_unit, item: extra, code: code)
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("is here twice", "Join them")

      post join_admin_giveaway_giveaway_items_path(giveaway), params: { keep_id: keep.id, extra_id: extra.id }
      expect(giveaway.items.reload).to eq([keep])
      expect(keep.units.map(&:code)).to eq([code])
      get admin_giveaway_path(giveaway)
      expect(response.body).to include("Two prizes joined")
      expect(response.body).not_to include("is here twice")
    end

    it "says nothing about it in a raffle" do
      raffle = create(:giveaway, :raffle, created_by: moderator)
      create_list(:giveaway_item, 2, giveaway: raffle, title: "Celeste")
      get admin_giveaway_path(raffle)
      expect(response.body).not_to include("is here twice")
    end
  end
end
