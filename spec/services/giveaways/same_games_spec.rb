require "rails_helper"

RSpec.describe Giveaways::SameGames do
  let(:giveaway) { create(:giveaway) }

  def prize(title, **attributes)
    create(:giveaway_item, giveaway: giveaway, title: title, **attributes)
  end

  def pairs
    described_class.pairs(giveaway.items.includes(:game).to_a).map { |pair| [pair.keep.title, pair.extra.title] }
  end

  it "finds the same Steam number, title or catalog game" do
    game = create(:game, igdb_cover_image_id: "abc")
    prize("Celeste", steam_app_id: 504_230)
    prize("Селеста", steam_app_id: 504_230)
    prize("S.T.A.L.K.E.R. 2")
    prize("Stalker 2", steam_app_id: 1_643_320)
    prize("Hades", game: game)
    prize("Аїд", game: game)
    prize("Hades II")
    prize("Celeste!")

    expect(pairs).to contain_exactly(%w[Celeste Селеста], ["Celeste", "Celeste!"], ["S.T.A.L.K.E.R. 2", "Stalker 2"],
                                     %w[Hades Аїд])
  end

  it "leaves different games and switched off prizes alone" do
    prize("Prey", steam_app_id: 480_490)
    prize("Prey", steam_app_id: 3970)
    prize("Tunic")
    prize("Tunic", active: false)
    expect(pairs).to be_empty
  end

  it "keeps the prize that has a picture" do
    prize("Celeste")
    prize("CELESTE", game: create(:game, igdb_cover_image_id: "abc"))
    expect(pairs).to eq([%w[CELESTE Celeste]])
  end
end
