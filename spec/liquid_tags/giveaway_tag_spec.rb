require "rails_helper"

RSpec.describe GiveawayTag, type: :liquid_tag do
  let(:creator) { create(:user, :tag_moderator) }
  let(:member) { create(:user) }
  let!(:giveaway) { create(:giveaway, :published, title: "Winter & snow", slug: "winter-2026", created_by: creator) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def render_tag(markup, user: member, source: nil)
    Liquid::Template.parse(markup, { user: user, source: source }).render
  end

  def article_with(text)
    build(:article, user: member, body_markdown: text)
  end

  it "renders a card from a slug and from an address" do
    site = Settings::General.app_domain
    # With URL.url: ForemTag, which is there for all links to this site, must not take it.
    ["{% giveaway winter-2026 %}", "{% giveaway WINTER-2026 %}", "{% embed #{URL.url('/giveaways/winter-2026')} %}",
     "{% giveaway https://#{site}/giveaways/winter-2026 %}",
     "{% embed https://#{site}/giveaways/winter-2026?utm=1 %}", "{% embed https://#{site}/giveaways/winter-2026/ %}"]
      .each do |markup|
        card = Nokogiri::HTML.fragment(render_tag(markup)).at_css(".ltag__giveaway")
        expect(card.text).to include("Winter & snow")
        expect(card.at_css("a")["href"]).to end_with("/giveaways/winter-2026")
      end
  end

  it "leaves other sites and other pages to the usual embeds" do
    site = Settings::General.app_domain
    ["https://www.steamgifts.com/giveaways/winter-2026", "https://#{site}/giveaways/mine",
     "https://#{site}/giveaways", "https://#{site}/giveaways/winter-2026/state"].each do |link|
      expect(UnifiedEmbed::Registry.find_liquid_tag_for(link: link)).not_to eq(described_class), link
    end
  end

  it "says nothing that changes: the card is the same after games are taken, dates moved and all is over" do
    before = render_tag("{% giveaway winter-2026 %}")
    create(:giveaway_award, unit: giveaway.units.sole)
    create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway, title: "New game"))
    giveaway.update!(closes_at: 1.day.from_now, min_reputation: 500, pool_visibility: "titles")
    giveaway.cancel
    expect(render_tag("{% giveaway winter-2026 %}", user: creator)).to eq(before)
  end

  it "has words for a raffle that stay true after the draw" do
    raffle = create(:giveaway, :raffle, :published, slug: "raffle", created_by: creator)
    before = render_tag("{% giveaway raffle %}")
    expect(before).to include("Raffle", "random entrants", "Go to the raffle", "giveaway-cover--ticket")
    expect(before).not_to include("Three random games", raffle.items.sole.title)
    raffle.update_columns(closes_at: 1.minute.ago)
    expect(Giveaways::Raffle::Draw.call(giveaway: raffle).error).to be_nil
    expect(render_tag("{% giveaway raffle %}")).to eq(before)
  end

  it "tells the author what is wrong" do
    create(:giveaway, :with_key, slug: "draft", created_by: creator)
    not_found = "Giveaway not found or not published yet."
    { "nothing" => [not_found, not_found], "" => [not_found, not_found],
      "draft" => [not_found, /Publish it first/] }.each do |slug, (for_member, for_creator)|
      expect { render_tag("{% giveaway #{slug} %}") }.to raise_error(StandardError, for_member)
      expect { render_tag("{% giveaway #{slug} %}", user: creator) }.to raise_error(StandardError, for_creator)
    end

    article = article_with("---\ntitle: A post\n---\n\nLook: {% giveaway nothing %}")
    expect(article).not_to be_valid
    expect(article.errors.full_messages.to_sentence).to include(not_found)
  end

  it "is for managers only while giveaways are switched off" do
    allow(Settings::Giveaways).to receive(:enabled).and_return(false)
    expect { render_tag("{% giveaway winter-2026 %}") }.to raise_error(StandardError, /not found/)
    expect(render_tag("{% giveaway winter-2026 %}", user: creator)).to include("Winter &amp; snow")
  end

  describe "a post that already has the card" do
    let(:text) do
      "---\ntitle: A post\npublished: true\n---\n\nCome and get it!\n\n{% giveaway winter-2026 %}\n\nGood luck!"
    end
    let(:article) { article_with(text).tap(&:save!) }

    before { article }

    it "holds the whole card, with the text around it" do
      html = Nokogiri::HTML.fragment(article.processed_html)
      expect(html.css(".ltag__giveaway a .giveaway-cover").size).to eq(1)
      expect(html.at_css(".ltag__giveaway__cta").text).to eq("Go to the giveaway")
      expect(html.css("p").map(&:text)).to eq(["Come and get it!", "Good luck!"])
      expect(article.processed_html).not_to include("&lt;")
    end

    it "can be edited while giveaways are switched off, and keeps the card" do
      allow(Settings::Giveaways).to receive(:enabled).and_return(false)
      expect(article.update(body_markdown: "#{text} One more thing.")).to be(true)
      expect(article.processed_html).to include("Winter &amp; snow", "One more thing")
    end

    it "can be edited after the giveaway was cancelled or deleted" do
      giveaway.cancel
      article.update!(body_markdown: "#{text} Cancelled.")
      expect(article.processed_html).to include("Winter &amp; snow")

      giveaway.destroy!
      article.update!(body_markdown: "#{text} Deleted.")
      expect(article.processed_html).to include("This giveaway no longer exists", "Deleted.")
      expect(article.processed_html).not_to include("/giveaways/winter-2026")
    end

    it "keeps a comment with an address editable too" do
      body = "{% embed https://#{Settings::General.app_domain}/giveaways/winter-2026 %}"
      comment = create(:comment, commentable: article, user: member, body_markdown: body)
      giveaway.destroy!
      expect(comment.reload.update(body_markdown: "#{body} Late!")).to be(true)
      expect(comment.processed_html).to include("no longer exists")
    end

    it "has a preview, which doesn't know the post" do
      SyncLiquidEmbedReferencesWorker.new.perform("Article", article.id)
      giveaway.destroy!
      expect(render_tag(text, source: Article.new)).to include("no longer exists")
    end

    it "doesn't excuse other giveaways" do
      expect(article.update(body_markdown: "#{text} {% giveaway winter %}")).to be(false)
      expect(article.reload.update(body_markdown: "#{text} {% giveaway winter-2026-2 %}")).to be(false)
    end
  end
end
