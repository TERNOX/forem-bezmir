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

    it "gives the app the rules and the texts" do
      open_page
      expect(payload["giveaway"]).to include("slug" => "winter", "url" => "/giveaways/winter", "rerollsDaily" => false)
      expect(payload["tiers"]).to eq([{ "reputation" => 10, "rerolls" => 1, "awards" => 1 },
                                      { "reputation" => 100, "rerolls" => 3, "awards" => 2 }])
      expect(payload["preview"]).to be_nil
      expect(payload["strings"]).to include("open_button" => "Open my three games")
      expect(page.at_css('meta[name="robots"]')).to be_nil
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

      giveaway.update!(show_winners: false)
      open_page
      expect(response.body).not_to include("lucky_one")
    end

    it "stays after it is closed or cancelled" do
      giveaway.update!(closes_at: 1.minute.ago)
      open_page
      expect(page.at_css(".giveaway-facts").text).to include("Ended on")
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

  it "has no page for a raffle and an unknown address" do
    create(:giveaway, :raffle, :published, slug: "raffle")
    expect { get "/giveaways/raffle" }.to raise_error(ActiveRecord::RecordNotFound)
    expect { get "/giveaways/nothing-here" }.to raise_error(ActiveRecord::RecordNotFound)
  end

  describe "texts" do
    let(:locales) do
      %w[uk en fr pt].index_with do |locale|
        YAML.load_file(Rails.root.join("config/locales/giveaways/#{locale}.yml"))[locale].slice("views", "mailers")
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
                 sold_out extra_wait no_other_games]
      expect(app.keys).to include(*codes)
    end
  end
end
