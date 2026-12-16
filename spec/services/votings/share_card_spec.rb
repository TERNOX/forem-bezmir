require "rails_helper"

RSpec.describe Votings::ShareCard do
  let(:voting) { create(:voting, title: "Гра року 2026") }
  # A factory user's avatar is a local upload under public/, read from disk;
  # the site has no logo by default. So, unless an example stubs a remote URL,
  # a render makes no HTTP requests.
  let(:user) { create(:user) }
  let(:ballot) { create(:voting_ballot, voting: voting, user: user) }
  let(:output) { Tempfile.new(["share_card_spec", ".png"]) }

  after { output.close! }

  # Unsaved nominations: the card only reads the picks it is given, so even a
  # full ballot needs no database rows.
  def nomination(ranked: false, max_choices: 1, title: nil)
    attributes = { voting: voting, ranked: ranked, max_choices: max_choices }
    attributes[:title] = title if title
    build(:voting_category, **attributes)
  end

  def nominees(category, count, title: "Nominee")
    Array.new(count) { |index| build(:voting_nominee, category: category, game: nil, title: "#{title} #{index + 1}") }
  end

  def pick(category, picked, other: nil)
    Votings::BallotPicks::Pick.new(category: category, nominees: picked, other: other)
  end

  def single_picks(count)
    Array.new(count) do
      category = nomination
      pick(category, nominees(category, 1))
    end
  end

  def ranked_pick
    category = nomination(ranked: true, max_choices: 3)
    pick(category, nominees(category, 3))
  end

  def render(picks, layout: :card)
    described_class.call(ballot: ballot, picks: picks, layout: layout, path: output.path)
    image = MiniMagick::Image.open(output.path)
    [image.width, image.height]
  end

  # Renders the picture and returns the texts it drew.
  def drawn_texts(picks, layout: :card)
    texts = []
    allow(MiniMagick::Tool::Convert).to receive(:new).and_wrap_original do |original, *args, &block|
      original.call(*args) do |convert|
        block.call(convert)
        texts.concat(convert.args.filter_map { |arg| arg[/\A(?:label|caption):(.*)\z/m, 1]&.delete_suffix("\n.") })
      end
    end
    render(picks, layout: layout)
    texts.uniq
  end

  describe "the vote card" do
    it "is 1080px wide and grows with the number of answered nominations" do
      small = render(single_picks(2))
      large = render(single_picks(10))

      expect(small[0]).to eq(1080)
      expect(large[0]).to eq(1080)
      expect(large[1]).to be > small[1]
    end

    it "is exactly the 1080x1920 story size for a ranked nomination plus 32 single-choice ones" do
      expect(render([ranked_pick] + single_picks(32))).to eq([1080, 1920])
    end

    it "makes room for the ranked nomination on top" do
      without = render(single_picks(4))
      with = render([ranked_pick] + single_picks(4))

      expect(with[1]).to be > without[1]
    end

    it "renders without any pictures, without a logo, and with an 'other'-only or two-pick answer" do
      two = nomination(max_choices: 2)
      other = nomination
      picks = [pick(two, nominees(two, 2)), pick(other, [], other: "Silksong")]

      expect(render(picks)).to eq([1080, render(single_picks(2))[1]])
    end

    it "renders titles with @, %, a backslash and emoji" do
      voting.update!(title: "@/etc/passwd 100% \\n 🎮 Гра року")
      tricky = nomination(title: "@cover %[pixel:p{0,0}] \\ 🏆")
      other = nomination(title: "100% «інше» 🎉")
      picks = [
        pick(tricky, nominees(tricky, 1, title: "@nominee 50% \\x 🕹️")),
        pick(other, [], other: "@home 99% \\ 👾"),
        ranked_pick,
      ]

      expect(render(picks)[0]).to eq(1080)
      expect(render(picks, layout: :preview)).to eq([1200, 630])
    end

    it "renders an empty ballot" do
      expect(render([])[0]).to eq(1080)
    end
  end

  describe "the link preview" do
    it "is 1200x630 with a ranked nomination" do
      expect(render([ranked_pick] + single_picks(5), layout: :preview)).to eq([1200, 630])
    end

    it "is 1200x630 without one" do
      expect(render(single_picks(5), layout: :preview)).to eq([1200, 630])
    end

    it "is 1200x630 with an 'other'-only answer and no pictures" do
      category = nomination
      expect(render([pick(category, [], other: "Silksong")], layout: :preview)).to eq([1200, 630])
    end

    it "counts the answered nominations it has no room for" do
      allow(I18n).to receive(:t).and_call_original

      render([ranked_pick] + single_picks(4), layout: :preview)

      expect(I18n).to have_received(:t).with("views.votings.share.image_total", count: 5)
    end
  end

  describe "the featured nomination" do
    before { voting.update!(title: "Гра Року 2026") }

    def ranked(title, nominee)
      category = nomination(ranked: true, max_choices: 3, title: title)
      pick(category, nominees(category, 3, title: nominee))
    end

    it "is the ranked one the voting is named after, the longest match if several" do
      picks = [ranked("Повернення року", "Remaster"), *single_picks(2),
               ranked("Гра", "Short"), ranked("Гра року", "Winner")]

      texts = drawn_texts(picks, layout: :preview)

      expect(texts).to include("Гра року", "Winner 1", "Winner 3")
      expect(texts).not_to include("Повернення року", "Remaster 1", "Гра", "Short 1")
    end

    it "is the first ranked one when none is named in the title (a blank one never matches)" do
      picks = [ranked("Повернення року", "Remaster"), ranked("", "Blank"), ranked("Розчарування року", "Flop")]

      texts = drawn_texts(picks, layout: :preview)

      expect(texts).to include("Повернення року", "Remaster 1")
      expect(texts).not_to include("Blank 1", "Flop 1")
    end
  end

  describe "names" do
    def named_pick(names, other: nil, ranked: false)
      category = nomination(ranked: ranked, max_choices: [names.size, 1].max)
      picked = names.map { |name| build(:voting_nominee, category: category, game: nil, title: name) }
      pick(category, picked, other: other)
    end

    it "lists whole names only, then how many are left out" do
      picks = [named_pick(["Resident Evil Requiem", "Control Resonant", "Gears of War: E-Day"], other: "Silksong")]

      expect(drawn_texts(picks)).to include("Resident Evil Requiem, Control Resonant +2")
    end

    it "shortens a name that alone is too long at a word boundary, an 'other' answer inside its quotes" do
      long = "The Legend of Zelda: Ocarina of Time Remastered Ultimate Edition"
      other = "Дуже довга власна відповідь, яка не влазить у рядок"
      picks = [named_pick([long, "Silksong"]), named_pick([], other: other)]

      texts = drawn_texts(picks)

      expect(texts).to include("The Legend of Zelda: Ocarina of Time... +1",
                               "«Дуже довга власна відповідь, яка не влазить у...»")
    end

    it "gives a featured name 46 characters and cuts a longer one at a word boundary" do
      whole = "The Legend of Zelda: Ocarina of Time (ремейк)"
      picks = [named_pick([whole, "#{whole} Deluxe", "Hades II"], ranked: true)]

      %i[card preview].each do |layout|
        expect(drawn_texts(picks, layout: layout)).to include(whole, "The Legend of Zelda: Ocarina of Time...")
      end
    end
  end

  describe "wrapped text" do
    let(:card) { described_class.new(ballot: ballot, picks: [], layout: :card, path: output.path) }

    def draw(image)
      MiniMagick::Tool::Convert.new do |convert|
        image.each { |arg| convert << arg.to_s }
        convert << "PNG32:#{output.path}"
      end
      MiniMagick::Image.open(output.path)
    end

    # [top, bottom] rows of the drawn glyphs.
    def ink(image)
      _width, height, _left, top = image["%@"].scan(/\d+/).map(&:to_i)
      [top, top + height]
    end

    it "keeps the descenders of text that fits on one line" do
      caption = draw(card.__send__(:caption, "Гра Року 2026", :bold, 54, "#ffffff", 440))
      label = draw(card.__send__(:label, "Гра Року 2026", :bold, 54, "#ffffff"))

      expect(caption.height).to eq(label.height)
      expect(ink(caption)).to eq(ink(label))
    end

    it "keeps the descenders of the last line, with the lines as tight as before" do
      caption = draw(card.__send__(:caption, "gyp gyp gyp", :bold, 54, "#ffffff", 160))
      line = draw(card.__send__(:label, "gyp", :bold, 54, "#ffffff")).height
      tighten = 10

      expect(caption.height).to eq((3 * (line - tighten)) + tighten)
      # The descenders reach below the tightened line and stop above the edge.
      expect(ink(caption)[1]).to be > caption.height - tighten
      expect(ink(caption)[1]).to be < caption.height
    end
  end

  describe "remote pictures" do
    let(:png) { Rails.root.join("spec/fixtures/files/800x600.png").binread }
    let(:avatar_url) { "https://images.example.com/avatar.png" }
    let(:logo_url) { "https://images.example.com/logo.png" }
    let(:cover_url) { "https://images.example.com/cover.png" }
    let(:picks) do
      category = nomination(ranked: true, max_choices: 3)
      picked = nominees(category, 3)
      allow(picked.first).to receive(:image_url_for).and_return(cover_url)
      [pick(category, picked)] + single_picks(2)
    end

    before do
      allow(user).to receive(:profile_image_url_for).and_return(avatar_url)
      allow(Settings::General).to receive(:resized_logo).and_return(logo_url)
    end

    it "downloads the avatar, the logo and the covers" do
      stub = stub_request(:get, %r{\Ahttps://images\.example\.com/}).to_return(status: 200, body: png)

      expect(render(picks)[0]).to eq(1080)
      expect(render(picks, layout: :preview)).to eq([1200, 630])
      expect(stub).to have_been_requested.times(6)
      [avatar_url, logo_url, cover_url].each do |url|
        expect(a_request(:get, url)).to have_been_made.twice
      end
    end

    it "still renders when they cannot be loaded" do
      stub_request(:get, avatar_url).to_return(status: 404)
      stub_request(:get, logo_url).to_return(status: 200, body: "not an image")
      stub_request(:get, cover_url).to_timeout

      expect(render(picks)[0]).to eq(1080)
      expect(render(picks, layout: :preview)).to eq([1200, 630])
    end
  end
end
