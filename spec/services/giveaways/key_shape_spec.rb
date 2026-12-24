require "rails_helper"

RSpec.describe Giveaways::KeyShape do
  {
    "Steam" => %w[AAAAA-BBBBB-CCCCC 4X2QK-9TWLH-7VBNM 4X2QK-9TWLH-7VBNM-AB3DE-F6GHJ],
    "old Steam" => ["237ABCDGHJLPRST 23"],
    "GOG" => %w[AB12CD34EF56GH78IJ],
    "Epic" => %w[A1B2C-D3E4F-G5H6J-K7L8M],
    "Xbox" => %w[2BCDF-GHJKM-NPQRT-VWXYZ-34678],
    "PlayStation" => %w[AB1C-DE2F-GH3J ABCDEFGHJKLM5NP2],
    "Nintendo" => ["B0ABCDEFGHJK1234", "B0AB CDEF GHJK 1234"],
    "Ubisoft" => %w[ABC-DE1F-GHJK-LMNP-QRST],
    "gift card" => ["1234567890123456", "1234 5678 9012 3456", "1234-5678-9012-3456"],
    "UUID" => %w[550e8400-e29b-41d4-a716-446655440000],
    "Humble link" => %w[https://www.humblebundle.com/gift?key=aBcDeFgHiJ https://www.humblebundle.com/?gift=aBcDeFgHiJ],
    "link to redeem" => %w[https://www.gog.com/redeem/ABCDEFGH https://redeem.microsoft.com/?token=ABCDE
                           https://store.steampowered.com/account/registerkey?key=4X2QK-9TWLH-7VBNM]
  }.each do |name, keys|
    it "knows a key: #{name}" do
      expect(keys.reject { |key| described_class.key?(key) }).to be_empty
    end
  end

  it "knows a key in lower case" do
    keys = %w[4x2qk-9twlh-7vbnm qwert-asdfg-zxcvb ab12cd34ef56gh78ij b0abcdefghjk1234]
    expect(keys.reject { |key| described_class.key?(key) }).to be_empty
  end

  it "asks about everything else" do
    cells = ["Steam", "GOG", "Epic Games", "PlayStation5", "Windows10", "Xbox Series X", "UA/CIS", "EU", "Region free",
             "9.99", "1 299,00", "1299 UAH", "$19.99", "2026-12-24", "24.12.2026", "Full Game 2024", "Deluxe Edition",
             "half-life-alyx", "used", "Код", "KEY1", "1145360", "", "-", "AAAAA-BBBBB-CCC", "AAAAA-BBBBB-CCCCC (EU)",
             "someone@example.com", "https://store.steampowered.com/app/1145360/Hades/", "https://www.gog.com/game/keyhole",
             "https://cdn.example.com/header.jpg?t=1700000000", "+380 67 123 45 67"]
    expect(cells.select { |cell| described_class.key?(cell) }).to be_empty
  end
end
