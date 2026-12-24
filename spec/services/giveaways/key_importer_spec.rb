require "rails_helper"

RSpec.describe Giveaways::KeyImporter do
  let(:creator) { create(:user) }
  let(:giveaway) { create(:giveaway, created_by: creator) }
  let(:mixed_paste) do
    <<~TEXT
      # keys from the December bundle

      Hades | AAAAA-BBBBB-CCCC1
      https://store.steampowered.com/app/504230/Celeste/?l=ukrainian | AAAAA-BBBBB-CCCC2
      store.steampowered.com/app/504230 | AAAAA-BBBBB-CCCC3
      1145360 | AAAAA-BBBBB-CCCC4
      Tunic\tAAAAA-BBBBB-CCCC5\t\tAAAAA-BBBBB-CCCC6
      Обитель зла | KEYBB-KEYBB-00001 | KEYBB-KEYBB-00002 | KEYBB-KEYBB-00003
      hades | aaaaa-bbbbb-cccc1
      Broken line without a separator
    TEXT
  end

  def importer(text, **options)
    described_class.new(giveaway: giveaway, text: text, actor: creator, **options)
  end

  def stored_codes
    giveaway.units.order(:id).to_h { |unit| [unit.code, unit.item.title] }
  end

  it "reads every line format" do
    result = importer(mixed_paste).import

    expect(stored_codes).to eq(
      "AAAAA-BBBBB-CCCC1" => "Hades",
      "AAAAA-BBBBB-CCCC2" => "Steam app 504230", "AAAAA-BBBBB-CCCC3" => "Steam app 504230",
      "AAAAA-BBBBB-CCCC4" => "Steam app 1145360",
      "AAAAA-BBBBB-CCCC5" => "Tunic", "AAAAA-BBBBB-CCCC6" => "Tunic",
      "KEYBB-KEYBB-00001" => "Обитель зла", "KEYBB-KEYBB-00002" => "Обитель зла", "KEYBB-KEYBB-00003" => "Обитель зла"
    )
    expect(giveaway.items.reload.pluck(:title, :steam_app_id, :delivery, :platform, :metadata_status, :position)).to eq(
      [["Hades", nil, "key", "steam", "pending", 1], ["Steam app 504230", 504_230, "key", "steam", "pending", 2],
       ["Steam app 1145360", 1_145_360, "key", "steam", "pending", 3], ["Tunic", nil, "key", "steam", "pending", 4],
       ["Обитель зла", nil, "key", "steam", "pending", 5]],
    )
    expect(result.keys_count).to eq(9)
    expect(result.duplicates.map(&:to_h)).to eq([{ line: 9, hint: "ccc1", stored: false }])
    expect(result.unreadable.map(&:to_h)).to eq([{ line: 10, problem: :no_key }])
    expect(giveaway.units.pluck(:status, :created_by_id).uniq).to eq([["available", creator.id]])
  end

  it "previews the same result without writing" do
    preview = importer(mixed_paste).preview

    expect(preview.games.map { |game| [game.title, game.new_item, game.keys_count] }).to eq(
      [["Hades", true, 1], ["Steam app 504230", true, 2], ["Steam app 1145360", true, 1], ["Tunic", true, 2],
       ["Обитель зла", true, 3]],
    )
    expect(preview.duplicates.size).to eq(1)
    expect([GiveawayItem.count, GiveawayUnit.count, GiveawayEvent.count]).to eq([0, 0, 0])
  end

  it "adds keys to games that are already there: by app id first, then by title in any case" do
    hades = create(:giveaway_item, giveaway: giveaway, title: "Hades", steam_app_id: 1_145_360)
    create(:giveaway_item, giveaway: giveaway, title: "Celeste")
    create(:giveaway_item, title: "Tunic") # another giveaway

    result = importer(<<~TEXT).import
      1145360 | KEYAA-KEYAA-00001
      HADES | KEYAA-KEYAA-00002
      celeste | KEYAA-KEYAA-00003
      Tunic | KEYAA-KEYAA-00004
    TEXT

    expect(stored_codes.values).to eq(%w[Hades Hades Celeste Tunic])
    expect(giveaway.items.count).to eq(3)
    expect(result.games.first).to have_attributes(item_id: hades.id, new_item: false, keys_count: 2)
  end

  it "never puts a key on a hand-delivered prize with the same title" do
    prize = create(:giveaway_item, :manual, giveaway: giveaway, title: "Hades")
    importer("Hades | KEYAA-KEYAA-00001").import
    expect(prize.units).to be_empty
    expect(giveaway.items.where(title: "Hades").count).to eq(2)
  end

  it "skips keys stored in any giveaway and creates no empty games for them" do
    create(:giveaway_unit, code: "AAAAA-BBBBB-CCCC1")
    result = importer("Hades | aaaaa-bbbbb-cccc1").import

    expect(result.keys_count).to eq(0)
    expect(result.duplicates.first).to have_attributes(line: 1, hint: "ccc1", stored: true)
    expect(giveaway.items).to be_empty
    expect(GiveawayEvent.count).to eq(0)
  end

  it "leaves out a key that somebody else stored between the check and the write" do
    allow(GiveawayUnit).to receive(:where).and_call_original
    allow(GiveawayUnit).to receive(:where).with(code_digest: anything).and_return(GiveawayUnit.none)
    create(:giveaway_unit, code: "AAAAA-BBBBB-CCCC1")

    result = importer("Hades | AAAAA-BBBBB-CCCC1\nTunic | AAAAA-BBBBB-CCCC2").import
    expect(result.games.map(&:title)).to eq(["Tunic"])
    expect(result.duplicates.map(&:to_h)).to eq([{ line: 1, hint: "CCC1", stored: true }])
    expect(giveaway.items.pluck(:title)).to eq(["Tunic"])
  end

  it "names the problem of a line it can't read" do
    text = <<~TEXT
      AAAAA-BBBBB-CCCC1 | Hades
      Hades AAAAA-BBBBB-CCCC1 | AAAAA-BBBBB-CCCC2
       | AAAAA-BBBBB-CCCC1
      Hades
      https://www.humblebundle.com/x | AAAAA-BBBBB-CCCC1
      Hades | AAAAA-BBBBB-CCCC1, AAAAA-BBBBB-CCCC2
      Game | Key
      #{'x' * 256} | AAAAA-BBBBB-CCCC1
      |||
    TEXT
    result = importer(text).import

    expect(result.unreadable.map { |line| [line.line, line.problem] }).to eq(
      [[1, :key_first], [2, :key_first], [3, :no_game], [4, :no_key], [5, :unknown_link],
       [6, :several_keys_in_cell], [7, :bad_key], [8, :title_too_long], [9, :no_game]],
    )
    expect(result.unreadable.map(&:message)).to all(be_present)
    expect(GiveawayItem.count).to eq(0)
  end

  it "does not mistake a game title or a store address for a key" do
    result = importer(<<~TEXT).preview
      Hack-Slash-Loot | KEYAA-KEYAA-00001
      https://store.steampowered.com/app/9/ABCD-EFGH-IJKL/ | KEYAA-KEYAA-00002
    TEXT
    expect(result.keys_count).to eq(2)
  end

  describe "cells that don't look like a key" do
    let(:table) do
      <<~TEXT
        Game\tStore\tCode\tRegion / price
        Hades\tSteam\tAAAAA-BBBBB-CCCC1\t
        Celeste\tSteam\tAAAAA-BBBBB-CCCC2\tUA/CIS
        Dead Cells\tGOG\tAAAAA-BBBBB-CCCC3\t9.99
      TEXT
    end
    let(:keys) do
      { "AAAAA-BBBBB-CCCC1" => "Hades", "AAAAA-BBBBB-CCCC2" => "Celeste", "AAAAA-BBBBB-CCCC3" => "Dead Cells" }
    end

    it "leaves out the header, the store, the region and the price of a table, and says so" do
      preview = importer(table).preview
      expect(preview.games.map { |game| [game.title, game.keys_count] })
        .to eq([["Hades", 1], ["Celeste", 1], ["Dead Cells", 1]])
      expect(preview.doubtful.map(&:to_a))
        .to eq([[2, "Steam", true], [3, "Steam", true], [3, "UA/CIS", true], [4, "GOG", false], [4, "9.99", true]])
      expect(preview.problems).to eq(["Line 1: this is the header of the table"])

      expect(importer(table).import.left_out.size).to eq(5)
      expect(stored_codes).to eq(keys)
      expect(GiveawayEvent.sole.data).to include("keys" => 3, "left_out" => 5)
    end

    it "leaves them out of a table without a header too" do
      importer(table.lines.drop(1).join).import
      expect(stored_codes).to eq(keys)
    end

    it "knows a header that begins with the column of row numbers" do
      importer("#\tGame\tCode\n1\tHades\tAAAAA-BBBBB-CCCC1\n#\tCeleste\tAAAAA-BBBBB-CCCC2").import
      expect(stored_codes).to eq("AAAAA-BBBBB-CCCC1" => "Hades")
    end

    it "still skips a comment above the table" do
      importer("# Game | Code\n#\tHades\tAAAAA-BBBBB-CCCC2\nHades | AAAAA-BBBBB-CCCC1").import
      expect(stored_codes).to eq("AAAAA-BBBBB-CCCC1" => "Hades")
    end

    it "takes them as keys when somebody says so about this very list" do
      token = importer(table).preview.doubtful_token
      preview = importer(table, doubtful: token).preview
      expect(preview).to have_attributes(keys_count: 6, doubtful_taken: true, left_out: have_attributes(size: 1))
      expect(preview.problems.last).to eq("Line 3: the key …m is repeated in this paste")

      importer(table, doubtful: token).import
      expect(stored_codes).to eq(keys.merge("Steam" => "Hades", "UA/CIS" => "Celeste", "9.99" => "Dead Cells"))
    end

    it "imports nothing when the answer was about another list" do
      token = importer(table).preview.doubtful_token
      changed = table.sub("UA/CIS", "EU-only")
      expect(importer(changed, doubtful: token).import.error_message).to include("not the one you checked")
      expect(importer(changed, doubtful: "1").preview.error).to eq(:changed)
      expect(importer("Hades | AAAAA-BBBBB-CCCC1", doubtful: token).import.error).to eq(:changed)
      expect(GiveawayUnit.count).to eq(0)
    end

    it "finds the games in another column, and asks about anything in a column that is not for keys" do
      text = "№\tМагазин\tНазва гри\tКлюч\tSteam ID\n1\tSteam\tHades\tAAAAA-BBBBB-CCCC1\t76561198000000001"
      preview = importer(text).preview
      expect(preview.games.sole).to have_attributes(title: "Hades", keys_count: 1)
      expect(preview.doubtful.map(&:text)).to eq(%w[1 Steam …0001])
    end

    it "keeps a line that has nothing but such cells" do
      result = importer("Hades | Steam\nCeleste | GOG").import
      expect(result.doubtful.map(&:text)).to eq(["Steam"])
      expect(result.unreadable.map(&:problem)).to eq([:bad_key])
      expect(giveaway.items).to be_empty
    end

    it "never shows a key inside such a cell" do
      result = importer("Hades | AAAAA-BBBBB-CCCC1 (EU) | code: B0ABCDEF12345678").preview
      expect(result.doubtful.map(&:text)).to eq(["…CCC1 (EU)", "code: …5678"])
      expect([result.inspect, result.to_json].join).not_to match(/BBBBB|ABCDEF/)
    end
  end

  it "strips invisible characters of a paste" do
    importer("Hades |\u00A0\u200BAAAAA-BBBBB-CCCC1\uFEFF\r\nHades | AAAAA-BBBBB-CCCC2").import
    expect(stored_codes.keys).to eq(%w[AAAAA-BBBBB-CCCC1 AAAAA-BBBBB-CCCC2])
  end

  it "tells a bare number, which may have been meant as a title, from a link" do
    result = importer(<<~TEXT).preview
      2048 | KEYAA-KEYAA-00001
      https://store.steampowered.com/app/70/ | KEYAA-KEYAA-00002
      2048 (2014) | KEYAA-KEYAA-00003
    TEXT
    expect(result.games.map { |game| [game.title, game.steam_app_id, game.from_number] })
      .to eq([["Steam app 2048", 2048, true], ["Steam app 70", 70, false], ["2048 (2014)", nil, false]])
  end

  it "limits the size of a paste and refuses an empty one" do
    line = "Hades | KEYAA-KEYAA-00001\n"
    expect(importer("# note\n\n").import.error).to eq(:empty)
    expect(importer("# note\n#{line * 2000}").preview.error).to be_nil
    expect(importer(line * 2001).import).to have_attributes(error: :too_many_lines, games: [], keys_count: 0)
    expect(importer("x" * 1_000_001).preview.error_message).to include("too long")
  end

  it "takes the platform of new games" do
    importer("Hades | KEYAA-KEYAA-00001", platform: "gog").import
    expect(giveaway.items.first.platform).to eq("gog")
  end

  it "builds the text for a single game with the line numbers of the paste" do
    text = described_class.text_for_single_game("Hades | II",
                                                "KEYAA-KEYAA-00001\r\n\r\nKEYAA-KEYAA-00002\r\nKEYAA-KEYAA-00001")
    result = importer(text).import

    expect(giveaway.items.pluck(:title)).to eq(["Hades II"])
    expect(result.keys_count).to eq(2)
    expect(result.duplicates.first.line).to eq(4)
  end

  describe "keeping keys out of sight" do
    let(:codes) { mixed_paste.scan(/[A-Z]{5}-[A-Z]{5}-[A-Z0-9]{5}/).uniq }

    it "logs counts only" do
      importer(mixed_paste).import
      event = GiveawayEvent.last
      expect(event).to have_attributes(action: "keys_imported", actor_id: creator.id)
      expect(event.data).to eq("giveaway_title" => giveaway.title, "keys" => 9, "games" => 5, "new_games" => 5,
                               "duplicates" => 1, "unreadable" => 1, "left_out" => 0)
    end

    it "has no key in the result, the importer or a code object when printed" do
      subject = importer(mixed_paste)
      result = subject.preview
      code = described_class::Code.new(1, codes.first)
      printed = [result.inspect, result.to_h.to_s, result.to_json, subject.inspect, code.inspect].join

      expect(codes.size).to eq(9)
      expect(printed).not_to match(Regexp.union(codes))
      expect(printed).not_to match(/KEYBB/)
    end

    it "has no key in any stored row" do
      importer(mixed_paste).import
      tables = %w[giveaways giveaway_items giveaway_units giveaway_events audit_logs]
      rows = tables.flat_map { |table| ActiveRecord::Base.connection.select_all("SELECT * FROM #{table}").to_a }
      expect(rows.to_s).not_to match(Regexp.union(codes))
    end

    it "is posted under parameter names that the logs filter" do
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      names = %w[secret_lines secret_code secret_message]
      filtered = filter.filter("giveaway_import" => names.index_with { codes.first })
      expect(filtered.to_s).not_to include(codes.first)
      expect(filtered["giveaway_import"].values).to all(eq("[FILTERED]"))
    end
  end
end
