require "rails_helper"

RSpec.describe "Giveaways" do
  let(:creator) { create(:user, :tag_moderator) }
  let(:giveaway) do
    create(:giveaway, title: "Winter giveaway", slug: "winter", created_by: creator, base_rerolls: 1,
                      tiers: [{ min_reputation: 100, rerolls: 3, awards: 2 }])
  end
  let(:page) { Nokogiri::HTML(response.body) }
  let(:payload) { JSON.parse(page.at_css("#giveaway-app")["data-giveaway"]) }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    4.times do |number|
      item = create(:giveaway_item, giveaway: giveaway, title: "Game #{number}")
      create(:giveaway_unit, item: item, code: "SECRE-TCODE-0000#{number}")
    end
  end

  def open_page(user = nil)
    user ? sign_in(user) : sign_out(:user)
    get "/giveaways/winter"
  end

  context "when published" do
    before { giveaway.publish }

    it "shows the same page to everybody, without keys and caching" do
      pages = [nil, create(:user), creator, create(:user, :super_admin)].map do |user|
        open_page(user)
        expect(response).to have_http_status(:ok)
        expect(response.headers["Cache-Control"]).to include("no-store")
        expect(response.headers["X-Accel-Expires"]).to be_nil
        Nokogiri::HTML(response.body).at_css("main").to_html
      end
      expect(pages.uniq.size).to eq(1)
      secrets = giveaway.units.flat_map { |unit| [unit.code, unit.encrypted_code, unit.code_digest] }
      expect(response.body).not_to match(Regexp.union(secrets))
    end

    it "exists only as a page" do
      %w[/giveaways/winter.json /giveaways/winter.xml /giveaways.json /giveaways/mine.xml /giveaways.rss].each do |path|
        expect { get path }.to raise_error(ActiveRecord::RecordNotFound), path
      end
    end

    it "gives the app the rules and the texts" do
      open_page
      expect(payload["giveaway"]).to include("slug" => "winter", "url" => "/giveaways/winter", "rerollsDaily" => false)
      expect(payload["tiers"]).to eq([{ "reputation" => 10, "rerolls" => 1, "awards" => 1 },
                                      { "reputation" => 100, "rerolls" => 3, "awards" => 2 }])
      expect(payload["preview"]).to be_nil
      expect(payload["strings"]).to include("open_button" => "Open my three games")
      expect(page.at_css('meta[name="robots"]')).to be_nil
    end

    it "says how long the cards are kept for a member, or that they are not" do
      rules = lambda do
        open_page
        Nokogiri::HTML(response.body).at_css("section[aria-labelledby='giveaway-rules']").text.squish
      end
      expect(rules.call).to include("You have 3 minutes to choose a game")
      expect(rules.call).not_to include("Cards are not reserved")
      expect(payload["giveaway"]).to include("holdMinutes" => 3)

      giveaway.update!(offer_hold_minutes: 1)
      expect(rules.call).to include("You have 1 minute to choose a game")
      giveaway.update!(offer_hold_minutes: 0)
      expect(rules.call).not_to include("to choose a game")
      expect(rules.call).to include("Cards are not reserved")
    end

    it "keeps the language of the page in the answers to the app" do
      get "/locale/fr/giveaways/winter"
      facts = page.css("#giveaway-facts li").map(&:text)
      expect(facts).to include(I18n.t("views.giveaways.show.from_reputation", count: 10, locale: :fr))
      get "#{payload.dig('giveaway', 'url')}/state"
      expect(response.parsed_body["facts"]).to eq(facts)
    end

    it "has tags for link previews, with the banner or the site's picture" do
      open_page
      tag = ->(name) { page.at_css("meta[property='og:#{name}']")["content"] }
      expect(tag.call("title")).to eq("Winter giveaway")
      expect(tag.call("description")).to include("Winter giveaway")
      expect(tag.call("url")).to end_with("/giveaways/winter")
      expect(tag.call("image")).to eq(Settings::General.main_social_image.to_s)

      giveaway.update!(description_markdown: "Ten **games** for you",
                       banner_image: fixture_file_upload("800x600.png", "image/png"))
      open_page
      document = Nokogiri::HTML(response.body)
      expect(document.at_css("meta[property='og:image']")["content"]).to match(%r{\Ahttp.*/uploads/giveaways/.*\.png})
      expect(document.at_css("meta[property='og:description']")["content"]).to eq("Ten games for you")
    end

    it "says how many are left, unless told not to" do
      create(:giveaway_award, unit: giveaway.units.first)
      open_page
      expect(page.at_css(".giveaway-facts").text).to include("3 of 4 games left", "Reputation from 10")
      expect(page.css(".giveaway-games li")).to be_empty

      giveaway.update!(pool_visibility: "titles")
      open_page
      expect(Nokogiri::HTML(response.body).css(".giveaway-games li").size).to eq(4)
      expect(Nokogiri::HTML(response.body).css(".giveaway-games__gone").size).to eq(1)

      giveaway.update!(pool_visibility: "hidden")
      open_page
      expect(Nokogiri::HTML(response.body).at_css("main").text).not_to include("games left")
    end

    it "lists who got what, without held prizes and restricted or deleted accounts" do
      units = giveaway.units.to_a
      winner = create(:user, username: "lucky_one")
      restricted = create(:user, :suspended, username: "restricted_one")
      held = create(:user, username: "held_one")
      create(:giveaway_award, unit: units[0], user: winner)
      create(:giveaway_award, unit: units[1], user: restricted)
      create(:giveaway_award, unit: units[2], user: held, status: "held")
      create(:giveaway_award, unit: units[3], user: nil, recipient_label: "@deleted_one")
      open_page
      winners = page.css(".giveaway-winners li").map { |row| row.text.squish }
      expect(winners).to eq(["@lucky_one #{units[0].item.title}"])
      # Nothing is left, so the list says itself who sees it.
      expect(page.at_css("section[aria-labelledby='giveaway-winners']").text).to include("Everyone can see this list.")

      giveaway.update!(show_winners: false)
      open_page
      expect(response.body).not_to include("lucky_one")
    end

    it "says in the rules that more games cost credits, only when they do" do
      open_page
      rules = page.at_css(".giveaway-rules").text.squish
      expect(rules).not_to include("credit")
      expect(payload).to include("badgesUrl" => "/badges", "creditsUrl" => "/credits")

      { 1 => "you can get one more for 250 credits.", 2 => "you can get another 2 games for 250 credits each." }
        .each do |count, text|
          giveaway.update!(credit_award_cost: 250, credit_awards_max: count)
          open_page
          expect(Nokogiri::HTML(response.body).at_css(".giveaway-rules").text.squish).to include(text)
        end
    end

    it "stays after it is closed or cancelled" do
      giveaway.update!(closes_at: 1.minute.ago)
      open_page
      expect(page.at_css(".giveaway-facts").text).to include("Ended on")
      expect(page.at_css("main").text).not_to include("How it works")
      expect(page.at_css(".giveaway-facts").text).not_to include("Reputation")
      giveaway.cancel
      open_page
      expect(Nokogiri::HTML(response.body).at_css(".giveaway-facts").text).to include("Cancelled")
    end
  end

  describe "who sees a page that is not public" do
    shared_examples "a page for its managers only" do |banner|
      it "is not found for others and a harmless preview for them" do
        [nil, create(:user), create(:user, :tag_moderator)].each do |user|
          expect { open_page(user) }.to raise_error(ActiveRecord::RecordNotFound)
        end

        [creator, create(:user, :super_admin)].each do |user|
          open_page(user)
          document = Nokogiri::HTML(response.body)
          expect(document.at_css(".giveaway-preview").text).to include(banner)
          expect(document.at_css('meta[name="robots"]')["content"]).to eq("noindex")
          cards = JSON.parse(document.at_css("#giveaway-app")["data-giveaway"])["preview"]
          expect(cards.pluck("title")).to eq(["Game 0", "Game 1", "Game 2"])

          post "/giveaways/winter/offer", as: :json
          expect(response).to have_http_status(:forbidden)
          post "/giveaways/winter/claim", params: { item_id: giveaway.items.first.id }, as: :json
          expect(response).to have_http_status(:forbidden)
        end
        expect([GiveawayParticipation.count, GiveawayAward.count, giveaway.units.assigned.count]).to eq([0, 0, 0])
      end
    end

    context "with a draft" do
      it_behaves_like "a page for its managers only", "isn't published"
    end

    context "with the feature switched off" do
      before do
        giveaway.publish
        allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      end

      it_behaves_like "a page for its managers only", "switched off"
    end
  end

  it "has no page at an unknown address" do
    expect { get "/giveaways/nothing-here" }.to raise_error(ActiveRecord::RecordNotFound)
  end

  describe "a raffle" do
    let(:raffle) do
      create(:giveaway, :raffle, title: "Big draw", slug: "big-draw", closes_at: Time.utc(2030, 1, 5, 18))
    end
    let(:hades) { create(:giveaway_item, giveaway: raffle, title: "Hades", steam_app_id: 1_145_360) }
    let(:main) { Nokogiri::HTML(response.body).at_css("main") }
    let(:payload) { JSON.parse(main.at_css("#giveaway-app")["data-giveaway"]) }

    before do
      create_list(:giveaway_unit, 2, item: hades)
      card = create(:giveaway_item, :manual, giveaway: raffle, title: "Steam card", note: "For any game")
      card.add_manual_units!(1, created_by: nil)
      raffle.publish
    end

    it "shows the prizes, the time of the draw in Kyiv and its own rules" do
      get "/giveaways/big-draw"
      expect(main.at_css(".giveaway-hero__eyebrow").text).to eq("Raffle")
      expect(main.css(".giveaway-facts li").map(&:text))
        .to eq(["Draw on January 5, 20:00", "3 prizes", "Reputation from 10"])
      prizes = main.css(".giveaway-prizes-list li").map { |prize| prize.text.squish }
      expect(prizes).to match([include("Hades", "2 copies", "Store page"),
                               include("Steam card", "For any game", "Sent by hand")])
      expect(main.text).to include("at random", "leave until the draw", "My games", "who won what")
      expect(main.text).not_to match(/reroll|three (random )?games/i)
      expect(payload["giveaway"]).to include("kind" => "raffle", "closesAt" => raffle.closes_at.iso8601)
      expect(response.body).not_to include(*raffle.units.filter_map(&:code))
      expect(Nokogiri::HTML(response.body).at_css("meta[property='og:description']")["content"])
        .to include("Raffle “Big draw”")
    end

    it "is the same page after the draw: the winners come with the state" do
      get "/giveaways/big-draw"
      before = main.to_html
      winner = create(:user)
      create(:giveaway_award, unit: hades.units.first, user: winner, source: "draw")
      raffle.update_columns(drawn_at: raffle.closes_at)
      Timecop.travel(raffle.closes_at + 1.hour) { get "/giveaways/big-draw" }
      after = Nokogiri::HTML(response.body).at_css("main")
      expect(after.to_html).not_to include(winner.username)
      expect(after.text).not_to include("How it works")
      prizes = [Nokogiri::HTML(before), after].map { |html| html.at_css(".giveaway-prizes-list").to_html }
      expect(prizes.uniq.size).to eq(1)
    end

    it "is a preview for its managers before it is published" do
      raffle.update_columns(status: "draft", published_at: nil)
      expect { get "/giveaways/big-draw" }.to raise_error(ActiveRecord::RecordNotFound)
      sign_in raffle.created_by
      get "/giveaways/big-draw"
      expect(main.text).to include("Preview", "Hades")
      expect(payload["preview"]).to eq([])
    end

    def section(name)
      Nokogiri::HTML(response.body).at_css("section[aria-labelledby='giveaways-#{name}']")
    end

    it "is on the list before, during and after the draw" do
      get "/giveaways"
      expect(section(:open).text).to include("Big draw", "Draw on January 5, 20:00")
      raffle.update_columns(closes_at: 1.minute.ago)
      get "/giveaways"
      expect(section(:drawing).text).to include("Big draw", "Drawing the winners")
      expect(response.body).not_to include("No giveaways are open right now")
      raffle.update_columns(drawn_at: Time.current)
      get "/giveaways"
      expect(section(:finished).text).to include("Big draw")
    end
  end

  describe "the list" do
    let(:main) { page.at_css("main") }

    def open_list(user = nil)
      user ? sign_in(user) : sign_out(:user)
      get "/giveaways"
    end

    it "is the same page for everybody, not cached, with facts instead of the prizes" do
      giveaway.publish
      pages = [nil, create(:user), creator, create(:user, :super_admin)].map do |user|
        open_list(user)
        expect(response).to have_http_status(:ok)
        expect(response.headers["Cache-Control"]).to include("no-store")
        Nokogiri::HTML(response.body).at_css("main").to_html
      end
      expect(pages.uniq.size).to eq(1)
      expect(main.at_css("section h2").text).to eq("Open now")
      expect(main.at_css("h3 a").to_h).to include("href" => "/giveaways/winter")
      expect(main.at_css(".giveaway-facts").text).to include("4 of 4 games left", "Reputation from 10")
      expect(response.body).not_to match(/SECRE|Game 0/)
      expect(main.at_css(".giveaway-notice, .giveaway-stage, .giveaway-preview")).to be_nil
    end

    it "doesn't say how many are left before anybody can take one" do
      giveaway.publish
      giveaway.update!(opens_at: 1.day.from_now)
      open_list
      expect(main.at_css("section").text).to include("Coming soon", "Starts on", "4 games", "Reputation from 10")
      expect(main.text).not_to include("left")
    end

    it "has links for members and for people who create giveaways, shown by the browser" do
      open_list
      mine = main.at_css('a[href="/giveaways/mine"]')
      expect(mine["class"]).to include("giveaway-for-members")
      expect(mine["data-no-instant"]).not_to be_nil
      manage = main.at_css('a[href="/admin/content_manager/giveaways"]')
      expect(manage.parent["class"]).to include("hidden", ApplicationPolicy.base_dom_class_for(record: Giveaway,
                                                                                               query: :create?))
      expect(page.at_css("title").text).to include("Game giveaways")
      expect(page.at_css("meta[property='og:url']")["content"]).to end_with("/giveaways")
      expect(page.at_css("meta[name='description']")["content"]).to include("Game keys")
      expect(page.at_css("meta[name='robots']")).to be_nil
    end

    it "gives giveaways without a picture different backgrounds, always the same for one" do
      others = create_list(:giveaway, 2, :published)
      giveaway.publish
      open_list
      tones = main.css(".giveaway-cover--closed").map { |cover| cover["class"][/tone-\d/] }
      expect(tones).to match_array([giveaway, *others].map { |one| "tone-#{one.id % 5}" })
      expect(tones.uniq.size).to eq(3)
    end

    it "says so when nothing is open, and still shows the finished ones" do
      open_list
      expect(main.text).to include("No giveaways are open right now")
      expect(main.css("section")).to be_empty

      giveaway.publish
      giveaway.cancel
      open_list
      again = Nokogiri::HTML(response.body).at_css("main")
      expect(again.text).to include("No giveaways are open right now")
      expect(again.at_css("section").text).to include("Finished", "Winter giveaway", "Cancelled")
    end

    it "is a preview for managers while the feature is off" do
      giveaway.publish
      allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      [nil, create(:user)].each do |user|
        expect { open_list(user) }.to raise_error(ActiveRecord::RecordNotFound)
      end

      { creator => true, create(:user, :super_admin) => true, create(:user, :tag_moderator) => false }
        .each do |user, listed|
          open_list(user)
          document = Nokogiri::HTML(response.body)
          expect(document.at_css(".giveaway-preview").text).to include("switched off")
          expect(document.at_css('meta[name="robots"]')["content"]).to eq("noindex")
          expect(document.css(".giveaway-list h3").any?).to eq(listed)
        end
    end

    it "is linked from the page of a giveaway and from My games" do
      giveaway.publish
      %w[/giveaways/winter /giveaways/mine].each do |path|
        get path
        expect(Nokogiri::HTML(response.body).at_css('main a[href="/giveaways"]').text).to include("All giveaways")
      end
    end
  end

  describe "texts" do
    let(:locales) do
      %w[uk en fr pt].index_with do |locale|
        YAML.load_file(Rails.root.join("config/locales/giveaways/#{locale}.yml"))[locale]
          .slice("views", "mailers", "liquid_tags")
      end
    end

    # { "views.giveaways.app.take" => "Take" }; plural forms are one text.
    def flatten(texts, prefix = nil)
      texts.each_with_object({}) do |(key, value), all|
        path = [prefix, key].compact.join(".")
        nested = value.is_a?(Hash) && !value.key?("other")
        nested ? all.merge!(flatten(value, path)) : all[path] = value
      end
    end

    # i18n-tasks doesn't check views.*
    it "exist in every language, with the same variables and all plural forms" do
      english = flatten(locales["en"])
      variables = ->(text) { (text.is_a?(Hash) ? text["other"] : text).scan(/%\{\w+\}/).sort }
      forms = { "uk" => %w[one few many other], "en" => %w[one other], "fr" => %w[one other], "pt" => %w[one other] }
      locales.each do |locale, tree|
        texts = flatten(tree)
        expect(texts.keys).to match_array(english.keys), locale
        texts.each do |key, text|
          expect(variables.call(text)).to eq(variables.call(english[key])), "#{locale}: #{key}"
          expect(text.keys).to eq(forms[locale]), "#{locale}: #{key}" if text.is_a?(Hash)
        end
      end
    end

    it "explain every reason and refusal" do
      app = I18n.t("views.giveaways.app")
      reasons = Giveaways::Eligibility::REASONS - %i[disabled draft] # shown as a preview
      expect(app.keys).to include(*reasons.map { |reason| :"reason_#{reason}" })
      codes = %i[error_sign_in error_not_eligible error_limit_reached error_not_offered error_no_rerolls
                 error_no_offer error_rate_limited error_try_again error_not_ready error_unreadable
                 sold_out extra_wait no_other_games error_already_won]
      expect(app.keys).to include(*codes)
    end

    it "are in the app wherever it asks for one" do
      sources = Rails.root.glob("app/javascript/giveaways/*.{js,jsx}").map(&:read).join
      used = sources.scan(/'(raffle_[a-z_]+)'/).flatten.uniq
      expect(used.size).to be > 20
      expect(I18n.t("views.giveaways.app").keys).to include(*used.map(&:to_sym))
    end
  end
end
