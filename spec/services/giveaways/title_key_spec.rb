require "rails_helper"

RSpec.describe Giveaways::TitleKey do
  def same?(one, other)
    described_class.call(one) == described_class.call(other)
  end

  it "ignores case, punctuation, trademark signs and accents" do
    [["S.T.A.L.K.E.R. 2: Heart of Chornobyl", "stalker 2 heart of chornobyl"],
     ["God of War Ragnarök", "God of War: Ragnarok"], ["Assassin’s Creed® III", "Assassin's Creed III"],
     ["The Last of Us™ Part I", "The Last of Us Part I"], ["Half-Life 2", "Half Life 2"],
     ["Відьмак 3: Дикий гін", "відьмак 3 — Дикий Гін"], ["Gods & Monsters", "Gods and Monsters"]].each do |one, other|
      expect(same?(one, other)).to be(true), "#{one} / #{other}"
    end
  end

  it "tells different games apart" do
    [["Hades", "Hades II"], ["Portal", "Portal 2"], ["The Witcher 3", "The Witcher 3: Wild Hunt — Remastered"],
     ["Kingdom Hearts 1.5", "Kingdom Hearts 15"], %w[Мій Міи], ["2048", "2048 (2014)"]].each do |one, other|
      expect(same?(one, other)).to be(false), "#{one} / #{other}"
    end
  end

  it "has no key for a title without letters and digits" do
    expect(described_class.call("???")).to be_nil
    expect(described_class.call(nil)).to be_nil
  end
end
