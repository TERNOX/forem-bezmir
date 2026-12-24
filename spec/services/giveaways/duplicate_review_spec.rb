require "rails_helper"

RSpec.describe Giveaways::DuplicateReview do
  let(:giveaway) { create(:giveaway) }
  let(:first) { create(:user, username: "first") }
  let(:before) { award_for(first) }
  let(:held) do
    award_for(create(:user, username: "second"), status: "held", signals: {
                matches: [{ user_id: first.id, award_id: before.id, by: %w[device] },
                          { user_id: onlooker.id, award_id: nil, by: %w[email] }]
              })
  end
  let(:onlooker) { create(:user, username: "third") }
  let(:review) { described_class.new(GiveawayAward.find(held.id)) }

  def award_for(user, **attributes)
    unit = create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
    create(:giveaway_award, unit: unit, user: user, **attributes)
  end

  it "shows accounts with their prizes as they are now" do
    held
    before.take_back!(reason: "test")
    first.update_columns(username: "renamed")
    later = award_for(first)
    expect(review.member).to have_attributes(label: "@second", awards: [held])
    expect(review.others.sole).to have_attributes(user: first, label: "@renamed", awards: [before, later],
                                                  by: %w[device])
    expect(review.onlookers.sole).to have_attributes(label: "@third", by: %w[email])

    award_for(onlooker)
    expect(described_class.new(held).others.map(&:label)).to eq(%w[@renamed @third])
  end

  it "still names a deleted account by its prize, and forgets one that got nothing" do
    held
    Users::Delete.call(first)
    Users::Delete.call(onlooker)
    expect(review.others.sole).to have_attributes(user: nil, label: "@first", awards: [before])
    expect(review.onlookers).to be_empty
  end

  it "does not compare a member with themselves after two accounts were joined" do
    held
    before.update!(user: held.user, slot: 2)
    expect(review.others).to be_empty
  end

  it "is empty for a prize without marks" do
    expect(described_class.new(before)).to have_attributes(others: [], onlookers: [])
  end
end
