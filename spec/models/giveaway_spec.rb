require "rails_helper"

RSpec.describe Giveaway do
  include ActiveSupport::Testing::TimeHelpers

  describe "validations" do
    it "is a draft pool with the plan's defaults" do
      giveaway = described_class.create!(kind: "pool", title: "Winter pool")
      expect(giveaway).to have_attributes(
        status: "draft", slug: "winter-pool", min_reputation: 10, require_account_before_start: true,
        base_rerolls: 0, base_awards: 1, tiers: [], reroll_reset: "never", reroll_daily_cap: 2,
        extra_awards_delay_hours: 24, offer_hold_minutes: 3, credit_award_cost: nil,
        duplicate_policy: "hold", pool_visibility: "counts"
      )
    end

    it "makes the address from a Ukrainian title and keeps it free" do
      first = create(:giveaway, title: "Зимова роздача")
      expect(first.slug).to match(/\A[a-z\-]+\z/)
      expect(create(:giveaway, title: "Зимова роздача").slug).to eq("#{first.slug}-2")
      expect(create(:giveaway, title: "Зимова роздача").slug).to eq("#{first.slug}-3")
    end

    it "still gets an address when the title has no letters" do
      expect(create(:giveaway, title: "🎁🎁🎁").slug).to match(/\Agiveaway/)
    end

    it "does not take addresses of the giveaway pages themselves" do
      expect(create(:giveaway, title: "Mine").slug).to eq("mine-2")
      expect(build(:giveaway, slug: "awards")).not_to be_valid
    end

    it "refuses a slug typed by hand that is taken or malformed" do
      create(:giveaway, slug: "winter")
      expect(build(:giveaway, slug: "Winter")).not_to be_valid
      expect(build(:giveaway, slug: "two words")).not_to be_valid
    end

    it "never changes its kind" do
      giveaway = create(:giveaway)
      expect(giveaway.update(kind: "raffle")).to be(false)
      expect(giveaway.errors[:kind]).to eq([I18n.t("models.giveaway.kind_locked")])
    end

    it "requires closes_at after opens_at" do
      expect(build(:giveaway, opens_at: 2.days.from_now, closes_at: 1.day.from_now)).not_to be_valid
    end

    it "refuses numbers out of range instead of failing in the database" do
      expect(build(:giveaway, min_reputation: -1)).not_to be_valid
      expect(build(:giveaway, min_reputation: 10**12)).not_to be_valid
      expect(build(:giveaway, base_awards: 0)).not_to be_valid
      expect(build(:giveaway, base_rerolls: 21)).not_to be_valid
      expect(build(:giveaway, credit_award_cost: 0)).not_to be_valid
      [-1, 61, nil, 2.5].each { |minutes| expect(build(:giveaway, offer_hold_minutes: minutes)).not_to be_valid }
      [0, 60].each { |minutes| expect(build(:giveaway, offer_hold_minutes: minutes)).to be_valid }
      expect(build(:giveaway, reroll_daily_cap: nil)).to be_valid
    end

    it "refuses unknown options and a malformed notification address" do
      expect(build(:giveaway, kind: "auction")).not_to be_valid
      expect(build(:giveaway, duplicate_policy: "ignore")).not_to be_valid
      expect(build(:giveaway, notify_email: "not an email")).not_to be_valid
      expect(build(:giveaway, notify_email: "")).to be_valid
    end

    it "has the same rules in the database" do
      giveaway = create(:giveaway)
      expect { described_class.transaction(requires_new: true) { giveaway.update_columns(kind: "auction") } }
        .to raise_error(ActiveRecord::StatementInvalid, /kind_check/)
    end
  end

  describe "tiers" do
    it "accepts form rows, drops empty ones and sorts by reputation" do
      giveaway = create(:giveaway, tiers: [
                          { min_reputation: "100", rerolls: "2", awards: "1" },
                          { min_reputation: "", rerolls: "", awards: "" },
                          { min_reputation: "50", rerolls: "1", awards: "1" },
                        ])
      expect(giveaway.reload.tiers).to eq(
        [{ "min_reputation" => 50, "rerolls" => 1, "awards" => 1 },
         { "min_reputation" => 100, "rerolls" => 2, "awards" => 1 }],
      )
    end

    it "refuses broken rows" do
      [
        [{ min_reputation: "50", rerolls: "many", awards: "1" }],
        [{ min_reputation: "50", rerolls: "1", awards: "" }],
        [{ min_reputation: "50", rerolls: "21", awards: "1" }],
        [{ min_reputation: "50", rerolls: "1", awards: "6" }],
        [{ min_reputation: "50", rerolls: "1", awards: "1" }, { min_reputation: "50", rerolls: "2", awards: "1" }],
        (1..9).map { |n| { min_reputation: n * 10, rerolls: 1, awards: 1 } },
        %w[garbage],
      ].each do |rows|
        giveaway = build(:giveaway, tiers: rows)
        expect(giveaway).not_to be_valid
        expect(giveaway.errors[:base]).to eq([I18n.t("models.giveaway.tiers_invalid")])
      end
    end

    it "gives the base allowance below the first tier and the highest reached one above" do
      giveaway = build(:giveaway, base_rerolls: 0, base_awards: 1, tiers: Giveaways::Tiers::PRESETS["big"])
      expect(giveaway.allowance_for(10)).to eq(rerolls: 0, awards: 1)
      expect(giveaway.allowance_for(49)).to eq(rerolls: 0, awards: 1)
      expect(giveaway.allowance_for(50)).to eq(rerolls: 1, awards: 1)
      expect(giveaway.allowance_for(499)).to eq(rerolls: 3, awards: 2)
      expect(giveaway.allowance_for(10_000)).to eq(rerolls: 5, awards: 2)
    end
  end

  describe ".with_defaults" do
    it "starts from the site-wide settings" do
      Settings::Giveaways.default_min_reputation = 25
      Settings::Giveaways.default_duplicate_policy = "log"

      giveaway = described_class.with_defaults(kind: "pool", title: "New")
      expect(giveaway).to have_attributes(min_reputation: 25, duplicate_policy: "log",
                                          tiers: Giveaways::Tiers::PRESETS["standard"])
      expect(giveaway).to be_valid
    end
  end

  describe "#publish" do
    let(:giveaway) { create(:giveaway, :with_key) }

    it "remembers the first publication and uses it as the account cutoff" do
      freeze_time do
        expect(giveaway.publish).to be(true)
        expect(giveaway.reload).to have_attributes(status: "published", published_at: Time.current,
                                                   account_cutoff_at: Time.current)
      end
      first_published_at = giveaway.published_at

      travel 1.day do
        giveaway.cancel
        expect(giveaway.reload.cancelled_at).to be_present
        expect(giveaway.publish).to be(true)
      end
      expect(giveaway.reload).to have_attributes(published_at: first_published_at, cancelled_at: nil,
                                                 account_cutoff_at: first_published_at)
    end

    it "keeps a cutoff set by hand" do
      cutoff = 1.month.ago.change(usec: 0)
      giveaway.update!(account_cutoff_at: cutoff)
      giveaway.publish
      expect(giveaway.reload.account_cutoff_at).to eq(cutoff)
    end

    it "needs an available prize and stays a draft without one" do
      empty = create(:giveaway)
      expect(empty.publish).to be(false)
      expect(empty.errors[:base]).to eq([I18n.t("models.giveaway.no_prizes")])
      expect(empty).to be_draft
      expect(empty.published_at).to be_nil

      giveaway.items.first.update!(active: false)
      expect(giveaway.publish).to be(false)
    end

    it "needs a future draw time for a raffle" do
      raffle = create(:giveaway, :raffle, :with_key, closes_at: nil)
      expect(raffle.publish).to be(false)
      expect(raffle.errors.full_messages).to eq([I18n.t("models.giveaway.draw_time_required")])

      raffle.update!(closes_at: 1.minute.ago)
      expect(raffle.publish).to be(false)
      expect(raffle.errors.full_messages).to eq([I18n.t("models.giveaway.draw_time_in_past")])

      raffle.update!(closes_at: 1.day.from_now)
      expect(raffle.publish).to be(true)
      expect(raffle.update(closes_at: nil)).to be(false)
    end

    it "does not hold back later saves of a running giveaway" do
      raffle = create(:giveaway, :raffle, :published)
      raffle.units.update_all(status: "assigned")
      raffle.update_columns(closes_at: 1.hour.ago)
      expect(raffle.reload.update(drawn_at: Time.current)).to be(true)
      expect(raffle.update(title: "New title")).to be(true)
    end

    it "moves the draw only into the future, and after it only while there is something to win" do
      raffle = create(:giveaway, :raffle, :published)
      expect(raffle.update(closes_at: 1.minute.ago)).to be(false)
      expect(raffle.errors.full_messages).to eq([I18n.t("models.giveaway.draw_time_in_past")])
      # Closed, but not drawn yet: it opens again.
      raffle.reload.update_columns(closes_at: 1.minute.ago)
      expect(raffle.update(closes_at: 1.day.from_now)).to be(true)

      raffle.update_columns(closes_at: 1.hour.ago, drawn_at: 1.hour.ago)
      expect(raffle.update(closes_at: 1.day.from_now)).to be(true)
      expect(raffle.phase).to eq(:open)

      raffle.update_columns(closes_at: 1.hour.ago, drawn_at: 1.minute.ago)
      raffle.units.update_all(status: "assigned")
      expect(raffle.update(closes_at: 1.day.from_now)).to be(false)
      expect(raffle.errors.full_messages).to eq([I18n.t("models.giveaway.nothing_to_draw")])
    end
  end

  describe "#notification_email" do
    let(:creator) { create(:user, :tag_moderator, email: "creator@example.com") }
    let(:giveaway) { create(:giveaway, created_by: creator) }

    it "prefers the typed address, then the creator's, then the global one" do
      Settings::Giveaways.fulfilment_email = "fallback@example.com"
      giveaway.notify_email = "typed@example.com"
      expect(giveaway.notification_email).to eq("typed@example.com")
      giveaway.notify_email = ""
      expect(giveaway.notification_email).to eq("creator@example.com")
      creator.update_columns(email: nil)
      expect(giveaway.reload.notification_email).to eq("fallback@example.com")
      Settings::Giveaways.fulfilment_email = ""
      expect(giveaway.notification_email).to be_nil
    end

    it "skips a creator who may no longer manage giveaways: the emails hold addresses of members" do
      expect(giveaway.notification_email).to eq("creator@example.com")
      Settings::Giveaways.creator_roles = []
      expect(giveaway.notification_email).to be_nil
    end

    it "is required to publish hand-delivered prizes only" do
      creator.update_columns(email: nil)
      create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway))
      expect(giveaway.reload.publish).to be(true)
      giveaway.cancel

      create(:giveaway_item, :manual, giveaway: giveaway).add_manual_units!(1, created_by: creator)
      expect(giveaway.publish).to be(false)
      expect(giveaway.errors.full_messages).to eq([I18n.t("models.giveaway.notify_email_required")])

      giveaway.update!(notify_email: "typed@example.com")
      expect(giveaway.publish).to be(true)
      expect(giveaway.update(notify_email: "")).to be(false)
    end
  end

  describe "#phase" do
    it "walks through the life of a pool" do
      giveaway = create(:giveaway, :with_key, opens_at: 1.day.from_now, closes_at: 3.days.from_now)
      expect(giveaway.phase).to eq(:draft)
      giveaway.publish
      expect(giveaway.phase).to eq(:upcoming)
      expect(giveaway.phase(2.days.from_now)).to eq(:open)
      expect(giveaway.phase(3.days.from_now)).to eq(:closed)
      giveaway.units.update_all(status: "assigned")
      expect(giveaway.phase(2.days.from_now)).to eq(:exhausted)
      giveaway.cancel
      expect(giveaway.phase(2.days.from_now)).to eq(:cancelled)
    end

    it "tells a raffle waiting for the draw from a drawn one" do
      raffle = create(:giveaway, :raffle, :published)
      expect(raffle.phase).to eq(:open)
      expect(raffle.phase(8.days.from_now)).to eq(:drawing)
      raffle.update!(drawn_at: raffle.closes_at + 2.minutes)
      expect(raffle.phase(8.days.from_now)).to eq(:drawn)
      # A new draw time after the draw: it was drawn, but not for this time.
      raffle.closes_at = 9.days.from_now
      expect(raffle.phase(8.days.from_now)).to eq(:open)
      expect(raffle.phase(10.days.from_now)).to eq(:drawing)
    end

    it "finds the raffles that wait for their draw by the same rule" do
      waiting = create(:giveaway, :raffle, :published, closes_at: 1.hour.from_now)
      again = create(:giveaway, :raffle, :published, closes_at: 1.hour.from_now)
      again.update_columns(drawn_at: 1.day.ago)
      create(:giveaway, :raffle, :published, closes_at: 1.hour.from_now)
        .update_columns(drawn_at: 61.minutes.from_now)
      create(:giveaway, :raffle, :published, closes_at: 1.hour.from_now).cancel
      create(:giveaway, :raffle, :with_key, closes_at: 1.hour.from_now)
      create(:giveaway, :published, closes_at: 1.hour.from_now)
      create(:giveaway, :raffle, :published)
      Timecop.travel(2.hours.from_now) do
        expect(described_class.awaiting_draw).to contain_exactly(waiting, again)
        drawing = described_class.all.select { |giveaway| giveaway.phase == :drawing }
        expect(drawing).to contain_exactly(waiting, again)
      end
    end

    it "starts at the later of opening and publication" do
      giveaway = create(:giveaway, :published)
      expect(giveaway.started_at).to eq(giveaway.published_at)
      giveaway.opens_at = 2.days.from_now
      expect(giveaway.started_at).to eq(giveaway.opens_at)
    end
  end

  describe "#destroy" do
    it "takes the prizes along and leaves the log" do
      giveaway = create(:giveaway, :with_key)
      Giveaways::Log.call("giveaway_deleted", giveaway: giveaway)

      expect(giveaway.destroy).to be_truthy
      expect(GiveawayItem.count + GiveawayUnit.count).to eq(0)
      expect(GiveawayEvent.last).to have_attributes(giveaway_id: nil, data: { "giveaway_title" => giveaway.title })
    end

    it "is refused once a prize was given" do
      giveaway = create(:giveaway, :with_key)
      giveaway.units.first.update!(status: "assigned")
      expect(giveaway.destroy).to be(false)
      expect(giveaway.reload.items.first.destroy).to be(false)
      expect(giveaway.units.count).to eq(1)
    end

    it "outlives its creator's account" do
      giveaway = create(:giveaway, :with_key)
      giveaway.created_by.destroy!
      expect(giveaway.reload.created_by_id).to be_nil
    end
  end
end
