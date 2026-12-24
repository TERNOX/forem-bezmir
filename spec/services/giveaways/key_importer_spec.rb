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
      Обитель зла | KEY1 | KEY2 | KEY3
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
      "KEY1" => "Обитель зла", "KEY2" => "Обитель зла", "KEY3" => "Обитель зла"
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

    result = importer("1145360 | KEYA1\nHADES | KEYA2\nceleste | KEYA3\nTunic | KEYA4").import

    expect(stored_codes.values).to eq(%w[Hades Hades Celeste Tunic])
    expect(giveaway.items.count).to eq(3)
    expect(result.games.first).to have_attributes(item_id: hades.id, new_item: false, keys_count: 2)
  end

  it "never puts a key on a hand-delivered prize with the same title" do
    prize = create(:giveaway_item, :manual, giveaway: giveaway, title: "Hades")
    importer("Hades | KEYA1").import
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
    result = importer("Hack-Slash-Loot | KEYA1\nhttps://store.steampowered.com/app/9/ABCD-EFGH-IJKL/ | KEYA2").preview
    expect(result.keys_count).to eq(2)
  end

  it "strips invisible characters of a paste" do
    importer("Hades |\u00A0\u200BAAAAA-BBBBB-CCCC1\uFEFF\r\nHades | AAAAA-BBBBB-CCCC2").import
    expect(stored_codes.keys).to eq(%w[AAAAA-BBBBB-CCCC1 AAAAA-BBBBB-CCCC2])
  end

  it "tells a bare number, which may have been meant as a title, from a link" do
    result = importer("2048 | KEYA1\nhttps://store.steampowered.com/app/70/ | KEYA2\n2048 (2014) | KEYA3").preview
    expect(result.games.map { |game| [game.title, game.steam_app_id, game.from_number] })
      .to eq([["Steam app 2048", 2048, true], ["Steam app 70", 70, false], ["2048 (2014)", nil, false]])
  end

  it "limits the size of a paste and refuses an empty one" do
    line = "Hades | KEYA1\n"
    expect(importer("# note\n\n").import.error).to eq(:empty)
    expect(importer("# note\n#{line * 2000}").preview.error).to be_nil
    expect(importer(line * 2001).import).to have_attributes(error: :too_many_lines, games: [], keys_count: 0)
    expect(importer("x" * 1_000_001).preview.error_message).to include("too long")
  end

  it "takes the platform of new games" do
    importer("Hades | KEYA1", platform: "gog").import
    expect(giveaway.items.first.platform).to eq("gog")
  end

  it "builds the text for a single game with the line numbers of the paste" do
    text = described_class.text_for_single_game("Hades | II", "KEYA1\r\n\r\nKEYA2\r\nKEYA1")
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
                               "duplicates" => 1, "unreadable" => 1)
    end

    it "has no key in the result, the importer or a code object when printed" do
      subject = importer(mixed_paste)
      result = subject.preview
      code = described_class::Code.new(1, codes.first)
      printed = [result.inspect, result.to_h.to_s, result.to_json, subject.inspect, code.inspect].join

      expect(codes.size).to eq(6)
      expect(printed).not_to match(Regexp.union(codes))
      expect(printed).not_to match(/KEY[123]/)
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
