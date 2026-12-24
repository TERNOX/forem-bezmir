require "rails_helper"

RSpec.describe Giveaways::Pool::EnsureOffer do
  let(:giveaway) { create(:giveaway) }
  let(:member) { create(:user, reputation_score: 10, created_at: 1.year.ago) }
  let(:participation) { giveaway.participations.find_by(user: member) }

  before { allow(Settings::Giveaways).to receive(:enabled).and_return(true) }

  def add_games(count, **attributes)
    Array.new(count) { create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway, **attributes)).item }
  end

  def offer
    result = described_class.call(giveaway: giveaway, user: member)
    result.error || giveaway.participations.find_by(user: member).offer_item_ids
  end

  it "draws three different games that can be taken, and keeps them" do
    games = add_games(5)
    add_games(2, active: false)
    create(:giveaway_item, giveaway: giveaway)
    add_games(1).first.units.update_all(status: "void")
    giveaway.publish

    cards = offer
    expect(cards.uniq.size).to eq(3)
    expect(games.map(&:id)).to include(*cards)
    expect(offer).to eq(cards)
    expect(participation).to have_attributes(rerolls_used: 0, seen_item_ids: cards)
    event = GiveawayEvent.where(action: "offer_drawn").sole
    expect(event).to have_attributes(user_id: member.id, data: include("cards" => match_array(
      GiveawayItem.where(id: cards).pluck(:title),
    )))
  end

  it "replaces for free only the cards that are gone, in their place" do
    add_games(5)
    giveaway.publish
    first, second, third = offer
    GiveawayItem.find(second).update!(active: false)

    cards = offer
    expect(cards.values_at(0, 2)).to eq([first, third])
    expect(cards.second).not_to be_in([first, second, third])
    expect(participation.reload.rerolls_used).to eq(0)
  end

  it "shows what is left when there are fewer than three, and fills up later" do
    add_games(2)
    giveaway.publish
    cards = offer
    expect(cards.size).to eq(2)
    new_game = add_games(1).first
    expect(offer).to eq([*cards, new_game.id])
  end

  it "never offers a game the member already has, even when nothing else is left" do
    giveaway.update!(base_awards: 2)
    owned = add_games(1).first
    create(:giveaway_award, unit: owned.units.first, user: member)
    create(:giveaway_unit, item: owned)
    giveaway.publish

    expect(offer).to eq([])
    expect(participation).to be_offer_started
  end

  it "prefers games the member has not seen" do
    games = add_games(6).map(&:id)
    giveaway.publish
    create(:giveaway_participation, giveaway: giveaway, user: member, seen_item_ids: games.first(4))
    expect(offer).to include(*games.last(2))
  end

  it "leaves no trace of somebody who can't take part" do
    add_games(3)
    giveaway.publish
    member.update_columns(reputation_score: 9)
    result = described_class.call(giveaway: giveaway, user: member)
    expect(result).to have_attributes(error: :not_eligible, reason: :low_reputation)
    expect(GiveawayParticipation.count).to eq(0)
  end

  it "draws nothing more once the member has all the games allowed" do
    games = add_games(4)
    giveaway.publish
    create(:giveaway_award, unit: games.first.units.first, user: member)
    expect(offer).to eq(:limit_reached)
  end

  it "decides by the giveaway as it is now, not as it was loaded" do
    add_games(3)
    giveaway.publish
    giveaway
    Giveaway.find(giveaway.id).cancel
    expect(described_class.call(giveaway: giveaway, user: member)).to have_attributes(reason: :cancelled)
  end
end
