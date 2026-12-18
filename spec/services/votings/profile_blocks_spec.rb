require "rails_helper"

RSpec.describe Votings::ProfileBlocks do
  let(:voting) do
    create(:voting, title: "Гра року 2026", opens_at: 2.days.ago, closes_at: 1.day.ago,
                    profile_block_until: 1.week.from_now)
  end
  let(:user) { create(:user) }
  let(:story) { create(:voting_category, voting: voting, title: "Найкраща історія", ranked: true, max_choices: 3) }
  let(:goty) { create(:voting_category, voting: voting, title: "Гра року", ranked: true, max_choices: 3) }
  let(:single) { create(:voting_category, voting: voting, title: "Інді", allow_other: true) }
  let(:story_nominees) { create_list(:voting_nominee, 3, category: story) }
  let(:goty_nominees) { create_list(:voting_nominee, 3, category: goty) }
  let(:single_nominees) { create_list(:voting_nominee, 2, category: single) }

  # Stores picks directly: the voting is already closed, as it usually is
  # while the block shows.
  def ballot_with(picks, voter: user, show_on_profile: true, **attributes)
    ballot = create(:voting_ballot, voting: picks.keys.first&.voting || voting, user: voter,
                                    show_on_profile: show_on_profile, **attributes)
    picks.each do |category, nominees|
      Array(nominees).each_with_index do |nominee, index|
        if nominee.is_a?(String)
          ballot.choices.create!(category: category, other_text: nominee)
        else
          ballot.choices.create!(category: category, nominee: nominee, rank: category.ranked? ? index + 1 : nil)
        end
      end
    end
    ballot
  end

  it "shows the nomination the voting is named after, with its places" do
    ballot = ballot_with({ story => story_nominees.first(2), goty => goty_nominees.reverse })

    blocks = described_class.for(user)

    expect(blocks.size).to eq(1)
    block = blocks.first
    expect(block.voting).to eq(voting)
    expect(block.featured.category).to eq(goty)
    expect(block.featured.nominees).to eq(goty_nominees.reverse)
    expect(block.share_path).to eq("/vote/#{voting.slug}/u/#{user.username}/#{ballot.share_token}")
  end

  it "takes the first ranked nomination when none is named in the voting's title" do
    voting.update!(title: "Підсумки року")
    ballot_with({ single => single_nominees.first, story => story_nominees.first, goty => goty_nominees.first })

    expect(described_class.for(user).first.featured.category).to eq(story)
  end

  it "falls back to the ballot's first answer when it has no ranked pick" do
    ballot_with({ single => [single_nominees.first, "Свій варіант"] })

    featured = described_class.for(user).first.featured
    expect(featured.category).to eq(single)
    expect(featured.nominees).to eq([single_nominees.first])
  end

  it "is empty while the voting has no block" do
    ballot_with({ goty => goty_nominees.first })

    voting.update!(profile_block_until: nil)
    expect(described_class.for(user)).to be_empty

    voting.update!(profile_block_until: 1.minute.ago)
    expect(described_class.for(user)).to be_empty
  end

  it "ends at profile_block_until" do
    ballot_with({ goty => goty_nominees.first })

    expect(described_class.for(user, now: voting.profile_block_until - 1.second).size).to eq(1)
    expect(described_class.for(user, now: voting.profile_block_until)).to be_empty
  end

  it "is empty for an unpublished voting" do
    ballot_with({ goty => goty_nominees.first })
    voting.update!(published: false)

    expect(described_class.for(user)).to be_empty
  end

  it "is empty when the member did not choose to show it" do
    ballot_with({ goty => goty_nominees.first }, show_on_profile: false)

    expect(described_class.for(user)).to be_empty
  end

  it "is empty for a ballot that was never sent" do
    ballot_with({ goty => goty_nominees.first }, submitted_at: nil)

    expect(described_class.for(user)).to be_empty
  end

  it "is empty for restricted members" do
    ballot_with({ goty => goty_nominees.first })
    user.add_role(:suspended)

    expect(described_class.for(user)).to be_empty
  end

  it "still shows a disqualified ballot" do
    ballot_with({ goty => goty_nominees.first }, disqualified_at: Time.current)

    expect(described_class.for(user).size).to eq(1)
  end

  it "only shows the member's own ballot" do
    ballot_with({ goty => goty_nominees.first }, voter: create(:user))

    expect(described_class.for(user)).to be_empty
    expect(described_class.for(nil)).to be_empty
  end

  it "gives one block per voting, newest first" do
    older = voting
    ballot_with({ goty => goty_nominees.first })
    newer = create(:voting, title: "Інді року", profile_block_until: 2.weeks.from_now)
    newer_category = create(:voting_category, voting: newer, title: "Інді року", ranked: true, max_choices: 3)
    ballot_with({ newer_category => create(:voting_nominee, category: newer_category) })

    expect(described_class.for(user).map(&:voting)).to eq([newer, older])
  end

  it "costs one query when no voting has the block on" do
    voting.update!(profile_block_until: nil)
    member = user

    queries = 0
    counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { described_class.for(member) }
    expect(queries).to eq(1)
  end
end
