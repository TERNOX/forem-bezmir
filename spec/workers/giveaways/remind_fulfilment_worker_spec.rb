require "rails_helper"

RSpec.describe Giveaways::RemindFulfilmentWorker do
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    allow(Settings::Giveaways).to receive(:enabled).and_return(true)
    allow(ForemInstance).to receive(:smtp_enabled?).and_return(true)
    allow(Settings::UserExperience).to receive(:default_locale).and_return("en")
  end

  it "writes one email per address about gifts that wait for days, without members' addresses" do
    creator = create(:user, :tag_moderator)
    old = Array.new(2) do
      award = create(:giveaway_award, status: "pending", created_at: 4.days.ago)
      award.giveaway.update!(created_by: creator)
      award
    end
    other = create(:giveaway_award, status: "pending", created_at: 4.days.ago)
    recent = create(:giveaway_award, status: "pending", created_at: 1.day.ago)
    create(:giveaway_award, status: "delivered", created_at: 4.days.ago)

    described_class.new.perform
    expect(deliveries.flat_map(&:to)).to contain_exactly(creator.email, other.giveaway.created_by.email)
    email = deliveries.detect { |mail| mail.to == [creator.email] }
    expect(email.subject).to eq("2 prizes are waiting to be sent")
    text = email.text_part.decoded
    expect(text).to include(*old.map { |award| "@#{award.user.username}" }, "/giveaways/awards?state=pending")
    expect(text).not_to include("@#{recent.user.username}", *old.map { |award| award.user.email })
  end

  it "also reminds about held prizes, in the same email" do
    held = create(:giveaway_award, status: "held", created_at: 25.hours.ago)
    recent = create(:giveaway_award, status: "held", created_at: 1.hour.ago, giveaway: held.giveaway)
    described_class.new.perform
    expect(deliveries.sole.subject).to eq("1 prize is waiting to be checked")
    expect(deliveries.sole.text_part.decoded).to include("@#{held.user.username}", "/giveaways/awards?state=held")
    expect(deliveries.sole.text_part.decoded).not_to include("@#{recent.user.username}", "state=pending")

    gift = create(:giveaway_award, status: "pending", created_at: 4.days.ago)
    gift.giveaway.update!(created_by: held.giveaway.created_by)
    described_class.new.perform
    expect(deliveries.last.subject).to eq("2 prizes are waiting for you")
    expect(deliveries.last.text_part.decoded).to include("state=held", "state=pending")
  end

  it "is in the schedule once a day" do
    entry = YAML.load_file(Rails.root.join("config/schedule.yml"))["giveaways_remind_fulfilment"]
    expect(entry).to include("class" => described_class.name, "cron" => "0 8 * * *")
  end
end
