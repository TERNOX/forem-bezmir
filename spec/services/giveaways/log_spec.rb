require "rails_helper"

RSpec.describe Giveaways::Log do
  let(:actor) { create(:user) }
  let(:item) { create(:giveaway_item) }

  it "keeps names and titles as they were" do
    event = described_class.call("key_revealed_by_admin", giveaway: item.giveaway, actor: actor, item: item)
    username = actor.username
    actor.update_columns(username: "renamed_since")

    expect(event.reload).to have_attributes(
      giveaway_id: item.giveaway_id, giveaway_item_id: item.id, actor_id: actor.id, actor_label: "@#{username}",
      user_id: nil, data: { "giveaway_title" => item.giveaway.title, "item_title" => item.title }
    )
  end

  it "refuses data that sounds like a key or a message, without repeating it" do
    expect { described_class.call("gift_sent", giveaway: item.giveaway, code: "QWERT-ASDFG-ZXCVB") }
      .to raise_error(ArgumentError) { |error| expect(error.message).not_to include("QWERT") }
    expect(GiveawayEvent.count).to eq(0)
  end

  it "knows every action it writes and never changes a line" do
    expect { described_class.call("something_else", giveaway: item.giveaway) }
      .to raise_error(ActiveRecord::RecordInvalid)

    event = described_class.call("giveaway_published", giveaway: item.giveaway, actor: actor)
    expect { event.update!(action: "giveaway_cancelled") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { event.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end
end
