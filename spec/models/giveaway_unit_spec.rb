require "rails_helper"

RSpec.describe GiveawayUnit do
  let(:code) { "QWERT-ASDFG-ZXCVB" }
  let(:unit) { create(:giveaway_unit, code: code) }

  it "stores the key encrypted and gives it back" do
    row = described_class.connection.select_one("SELECT * FROM giveaway_units WHERE id = #{unit.id}")
    expect(row.values.join(" ")).not_to include(code)
    expect(unit.reload.code).to eq(code)
  end

  it "shows only the last characters in lists and nothing in the console" do
    expect(unit.masked_code).to eq("•••••-•••••-XCVB")
    expect(unit.inspect).not_to include(code, unit.encrypted_code, unit.code_digest)
  end

  it "never hints more than a third of a short key" do
    expect(described_class.hint_for("KEY1")).to eq("1")
    expect(described_class.hint_for("ABCDEFGH")).to eq("GH")
    expect(described_class.hint_for("ABCDEFGHIJKL")).to eq("IJKL")
  end

  it "exists once in the whole site, whatever the case and spacing" do
    unit
    expect { described_class.transaction(requires_new: true) { create(:giveaway_unit, code: " qwert-asdfg-zxcvb ") } }
      .to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "never has a key without its digest" do
    expect { described_class.transaction(requires_new: true) { unit.update_columns(code_digest: nil) } }
      .to raise_error(ActiveRecord::StatementInvalid, /code_digest_check/)
  end

  it "can't be deleted after it was given" do
    unit.update!(status: "assigned")
    expect(unit.destroy).to be(false)
    unit.update!(status: "void")
    expect(unit.destroy).to be_truthy
  end
end
