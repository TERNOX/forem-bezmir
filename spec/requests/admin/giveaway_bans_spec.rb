require "rails_helper"

RSpec.describe "Admin::GiveawayBans" do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, username: "alter") }
  let(:json) { { "Accept" => "application/json" } }

  it "is closed to members and to creators who are not admins" do
    ban = GiveawayBan.create!(user: member, reason: "Three accounts")
    [create(:user), create(:user, :tag_moderator)].each do |user|
      sign_in user
      [[:get, admin_giveaway_bans_path], [:post, admin_giveaway_bans_path], [:delete, admin_giveaway_ban_path(ban)]]
        .each { |verb, path| expect { public_send(verb, path) }.to raise_error(Pundit::NotAuthorizedError), path }
    end
    sign_in create(:user, :tag_moderator)
    get admin_giveaways_path
    expect(response.body).not_to include(admin_giveaway_bans_path)
    expect(GiveawayBan.count).to eq(1)
  end

  it "bans by username, lists and lifts" do
    sign_in admin
    get admin_giveaway_bans_path
    expect(response.body).to include("Nobody is banned.")

    member
    post admin_giveaway_bans_path, headers: json, params: { username: " @Alter ", reason: "Three <b>accounts</b>" }
    expect(response.parsed_body).to eq("location" => admin_giveaway_bans_path)
    create(:giveaway_award, user: member, status: "pending")
    get admin_giveaway_bans_path
    expect(response.body).to include("@alter", "by @#{admin.username}", "Three &lt;b&gt;accounts&lt;/b&gt;",
                                     "Still waiting for them", "1 prize")

    post admin_giveaway_bans_path, headers: json, params: { username: "alter" }
    expect(response.parsed_body["errors"]).to eq(["@alter is already banned."])
    post admin_giveaway_bans_path, headers: json, params: { username: "nobody" }
    expect(response.parsed_body["errors"]).to eq(["There is no member “nobody”."])

    ban = GiveawayBan.sole
    2.times do
      delete admin_giveaway_ban_path(ban)
      expect(response).to redirect_to(admin_giveaway_bans_path)
    end
    expect(GiveawayBan.count).to eq(0)
    get admin_giveaway_events_path
    expect(response.body).to include("Banned from all giveaways", "Ban lifted")
  end
end
