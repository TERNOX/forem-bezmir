require "rails_helper"

RSpec.describe GamingAccount do
  describe ".normalize" do
    steam64 = "76561197960287930"

    {
      steam_id: {
        "https://steamcommunity.com/id/GabeLoganNewell" => "gabelogannewell",
        "http://www.steamcommunity.com/id/GabeLoganNewell/" => "gabelogannewell",
        "steamcommunity.com/id/gabelogannewell?l=ukrainian" => "gabelogannewell",
        "HTTPS://STEAMCOMMUNITY.COM/ID/gabelogannewell/games/?tab=all" => "gabelogannewell",
        "  GabeLoganNewell\n" => "gabelogannewell",
        "my_name-1" => "my_name-1",
        "https://steamcommunity.com/profiles/#{steam64}" => steam64,
        "steamcommunity.com/profiles/#{steam64}/#comments" => steam64,
        steam64 => steam64,
        "\u200B#{steam64}" => steam64,
        "https://steamcommunity.com/profiles/gabelogannewell" => nil,
        "https://steamcommunity.com/profiles/76561100000000000" => nil,
        "76561100000000000" => nil,
        "https://steamcommunity.com/groups/valve" => nil,
        "https://steamcommunity.com/id/" => nil,
        "https://steamcommunity.com" => nil,
        "https://steamcommunity.com.evil.com/id/foo" => nil,
        "https://evil.com/steamcommunity.com/id/foo" => nil,
        "https://steamcommunity.com@evil.com/id/foo" => nil,
        "https://evil.com/?u=https://steamcommunity.com/id/foo" => nil,
        "ftp://steamcommunity.com/id/foo" => nil,
        "javascript:alert(1)//steamcommunity.com/id/foo" => nil,
        "javascript:alert(1)" => nil,
        "https://steamcommunity.com/id/\"onmouseover=alert(1)" => nil,
        "https://steamcommunity.com/id/..%2F..%2Flogin" => nil,
        "<script>alert(1)</script>" => nil,
        "foo\nhttps://steamcommunity.com/id/bar" => nil,
        "\xFF\xFE" => nil,
        "a" * 33 => nil,
        "a" * 10_000 => nil
      },
      psn_id: {
        "Cool_Player-1" => "Cool_Player-1",
        "https://psnprofiles.com/Hakoom" => "Hakoom",
        "www.psnprofiles.com/Hakoom/" => "Hakoom",
        "https://profile.playstation.com/Hakoom?x=1" => "Hakoom",
        "https://psnprofiles.com/trophies/123-game" => nil,
        "https://psnprofiles.com.evil.com/Hakoom" => nil,
        "https://evil.com/Hakoom" => nil,
        "javascript:alert(1)" => nil,
        "<b>Hakoom</b>" => nil,
        "with space" => nil,
        "ab" => nil,
        "a" * 17 => nil,
        "Гравець" => nil
      },
      xbox_gamertag: {
        "Major Nelson" => "Major Nelson",
        "  Major   Nelson " => "Major Nelson",
        "Player#1234" => "Player#1234",
        "Player # 1234" => "Player#1234",
        "Гравець#1234" => "Гравець#1234",
        "https://www.xbox.com/en-US/play/user/Major%20Nelson" => "Major Nelson",
        "xbox.com/play/user/Player%231234?ref=x" => "Player#1234",
        "https://play.xbox.com/user/Major%20Nelson" => "Major Nelson",
        "https://account.xbox.com/en-us/profile?gamertag=Major%20Nelson" => "Major Nelson",
        "https://www.xbox.com/play/user/%3Cscript%3E" => nil,
        "https://www.xbox.com/play/user/%FF" => nil,
        "https://xbox.com.evil.com/play/user/Player" => nil,
        "https://www.xbox.com/games" => nil,
        "javascript:alert(1)" => nil,
        "\"><img src=x>" => nil,
        "1Player" => nil,
        "Player#abc" => nil,
        "a" * 16 => nil
      },
      nintendo_friend_code: {
        "SW-1234-5678-9012" => "SW-1234-5678-9012",
        "sw 1234 5678 9012" => "SW-1234-5678-9012",
        "SW1234-56789012" => "SW-1234-5678-9012",
        "123456789012" => "SW-1234-5678-9012",
        "SW – 1234 – 5678 – 9012" => "SW-1234-5678-9012",
        "SW-1234-5678-901" => nil,
        "SW-1234-5678-90123" => nil,
        "XX-1234-5678-9012" => nil,
        "SW-1234-5678-9012<script>" => nil,
        "https://evil.com/123456789012" => nil
      }
    }.each do |attribute, examples|
      examples.each do |input, expected|
        it "turns #{input.scrub.truncate(70).inspect} into #{expected.inspect} for #{attribute}" do
          expect(described_class.normalize(attribute, input)).to eq(expected)
        end
      end

      it "leaves stored #{attribute} identifiers as they are" do
        identifiers = examples.values.compact.uniq
        expect(identifiers.map { |identifier| described_class.normalize(attribute, identifier) }).to eq(identifiers)
      end

      it "returns nil for a blank #{attribute}", :aggregate_failures do
        expect(described_class.normalize(attribute, nil)).to be_nil
        expect(described_class.normalize(attribute, "  ")).to be_nil
      end
    end
  end

  describe "#url" do
    it "builds the link from the identifier", :aggregate_failures do
      {
        [:steam_id, "gabelogannewell"] => "https://steamcommunity.com/id/gabelogannewell",
        [:steam_id, "76561197960287930"] => "https://steamcommunity.com/profiles/76561197960287930",
        [:psn_id, "Hakoom"] => "https://profile.playstation.com/Hakoom",
        [:xbox_gamertag, "Major Nelson"] => "https://www.xbox.com/play/user/Major%20Nelson",
        [:xbox_gamertag, "Player#1234"] => "https://www.xbox.com/play/user/Player%231234",
        [:nintendo_friend_code, "SW-1234-5678-9012"] => nil
      }.each { |args, url| expect(described_class.new(*args).url).to eq(url) }
    end
  end

  it "labels a SteamID64 with the platform name", :aggregate_failures do
    expect(described_class.new(:steam_id, "76561197960287930").label).to eq("Steam")
    expect(described_class.new(:steam_id, "gabelogannewell").label).to eq("gabelogannewell")
  end

  it "has an icon for every platform" do
    expect(described_class::ICONS.values.map { |icon| Rails.root.join("app/assets/images/#{icon}.svg") }).to all(exist)
  end
end
