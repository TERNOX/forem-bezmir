require "rails_helper"

RSpec.describe "Profiles" do
  let(:profile) { create(:profile) }

  describe "POST /profiles" do
    context "when signed out" do
      it "redirects to the login page" do
        patch profile_path(profile), params: {}
        expect(response).to redirect_to(new_magic_link_path)
      end
    end

    context "when signed in" do
      before { sign_in(profile.user) }

      it "updates the user" do
        new_name = "New name, who dis?"
        expect do
          patch profile_path(profile), params: { user: { name: new_name } }
        end.to change { profile.user.reload.name }.to(new_name)
      end

      it "updates the profile" do
        new_location = "New location, who dis?"
        expect do
          patch profile_path(profile), params: { profile: { location: new_location } }
        end.to change { profile.reload.location }.to(new_location)
      end

      it "removes the profile image" do
        expect(profile.user.profile_image_url).to be_present

        patch profile_path(profile), params: { user: { remove_profile_image: "1" } }

        expect(profile.user.reload.profile_image_url).to be_blank
      end

      it "keeps the profile image when removal is not requested" do
        expect do
          patch profile_path(profile), params: { user: { remove_profile_image: "0" } }
        end.not_to change { profile.user.reload.profile_image_url }
      end

      it "saves, keeps and removes gaming accounts", :aggregate_failures do
        patch profile_path(profile), params: {
          profile: { steam_id: "https://steamcommunity.com/id/GabeLoganNewell/", psn_id: "Hakoom",
                     xbox_gamertag: "Player #1234", nintendo_friend_code: "sw 1234 5678 9012" }
        }
        expect(response).to redirect_to(user_settings_path)
        accounts = { "steam_id" => "gabelogannewell", "psn_id" => "Hakoom",
                     "xbox_gamertag" => "Player#1234", "nintendo_friend_code" => "SW-1234-5678-9012" }
        expect(profile.reload.data).to include(accounts)

        patch profile_path(profile), params: { profile: { location: "Kyiv" } }
        expect(profile.reload.data).to include(accounts)

        patch profile_path(profile), params: { profile: { steam_id: "" } }
        expect(profile.reload.data).to include(accounts.except("steam_id"))
        expect(profile.data).not_to have_key("steam_id")
      end

      it "shows an error next to an invalid gaming account and keeps what was typed", :aggregate_failures do
        profile.update!(psn_id: "Hakoom")

        patch profile_path(profile), params: {
          profile: { steam_id: "javascript:alert('x')", psn_id: "Other", location: "Kyiv" }
        }

        form = Nokogiri::HTML(response.body)
        expect(form.at_css("#gaming_account_steam_id")["value"]).to eq("javascript:alert('x')")
        expect(form.at_css("#gaming_account_steam_id")["aria-invalid"]).to eq("true")
        expect(form.at_css("#gaming_account_steam_id_hint").text).to include("Steam must be")
        expect(form.at_css("#gaming_account_psn_id")["value"]).to eq("Other")
        expect(form.at_css("[name='profile[location]']")["value"]).to eq("Kyiv")
        expect(profile.reload.data).to include("psn_id" => "Hakoom")
        expect(profile.data).not_to have_key("steam_id")
      end
    end
  end
end
