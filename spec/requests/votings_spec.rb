require "rails_helper"

RSpec.describe "Votings" do
  let(:voting) { create(:voting, slug: "gra-roku-2026", title: "Гра року 2026") }
  let!(:category) do
    create(:voting_category, voting: voting, title: "Гра року", max_choices: 3, ranked: true, rank_points: [3, 2, 1])
  end
  let!(:nominees) { create_list(:voting_nominee, 3, category: category) }
  let(:user) { create(:user) }

  describe "GET /vote/:slug" do
    it "renders a published voting with its nominees in the app payload" do
      get "/vote/gra-roku-2026"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Гра року 2026")
      payload = JSON.parse(Nokogiri::HTML(response.body).at_css("#voting-app")["data-voting"])
      expect(payload["categories"].first["nominees"].pluck("id")).to eq(nominees.map(&:id))
      expect(payload["categories"].first["points"]).to eq([3, 2, 1])
      expect(payload["results"]).to be_nil
    end

    it "does not expose results until they are published" do
      voting.update!(results_published_at: Time.current)
      get "/vote/gra-roku-2026"
      payload = JSON.parse(Nokogiri::HTML(response.body).at_css("#voting-app")["data-voting"])
      expect(payload["results"]).to include("ballotsCount" => 0)
    end

    it "serves the results frozen on publishing, in the shape the app reads, without counting again" do
      Votings::BallotSubmitter.call(voting: voting, user: user,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[1].id] } })
      voting.publish_results!
      user.add_role(:suspended) # would drop the only counted ballot from a live count
      allow(Votings::Results).to receive(:call).and_call_original

      get "/vote/gra-roku-2026"

      expect(Votings::Results).not_to have_received(:call)
      payload = JSON.parse(Nokogiri::HTML(response.body).at_css("#voting-app")["data-voting"])
      results = payload["results"]
      expect(results["ballotsCount"]).to eq(1)
      expect(results["categories"].keys).to eq([category.id.to_s])
      category_result = results["categories"][category.id.to_s]
      expect(category_result["voters"]).to eq(1)
      expect(category_result["rows"].first).to eq(
        "nomineeId" => nominees[1].id, "place" => 1, "points" => 3, "votes" => 1, "firsts" => 1, "share" => 100.0,
      )
      # jsonb reorders object keys; the app reads them by name.
      expect(category_result["rows"].map { |row| row.keys.sort }.uniq)
        .to eq([%w[firsts nomineeId place points share votes]])
      expect(category_result["rows"].drop(1).pluck("place")).to eq([nil, nil])
    end

    it "serves the live count for results published before snapshots existed" do
      voting.update!(results_published_at: Time.current)
      Votings::BallotSubmitter.call(voting: voting, user: user,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[0].id] } })

      get "/vote/gra-roku-2026"

      payload = JSON.parse(Nokogiri::HTML(response.body).at_css("#voting-app")["data-voting"])
      expect(payload["results"]["ballotsCount"]).to eq(1)
      expect(payload.dig("results", "categories", category.id.to_s, "rows", 0, "nomineeId")).to eq(nominees[0].id)
    end

    it "hides drafts from members but lets admins preview" do
      voting.update!(published: false)
      expect { get "/vote/gra-roku-2026" }.to raise_error(ActiveRecord::RecordNotFound)

      sign_in create(:user, :super_admin)
      get "/vote/gra-roku-2026"
      expect(response).to have_http_status(:ok)
    end
  end

  describe "top-level path" do
    it "serves a top-level voting at /:slug without edge caching" do
      voting.update!(top_level_path: true)
      get "/gra-roku-2026"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("voting-app")
      expect(response.headers["X-Accel-Expires"]).to be_nil
    end

    it "does not serve a voting at /:slug unless it is top-level" do
      voting
      expect { get "/gra-roku-2026" }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "hides a top-level draft from members but lets admins preview it at /:slug" do
      voting.update!(top_level_path: true, published: false)
      expect { get "/gra-roku-2026" }.to raise_error(ActiveRecord::RecordNotFound)

      sign_in user
      expect { get "/gra-roku-2026" }.to raise_error(ActiveRecord::RecordNotFound)

      sign_in create(:user, :super_admin)
      get "/gra-roku-2026"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("voting-app")
      expect(response.headers["X-Accel-Expires"]).to be_nil
    end
  end

  describe "GET /vote/:slug/ballot" do
    it "tells guests to sign in" do
      get "/vote/gra-roku-2026/ballot"
      expect(response.parsed_body).to include("signedIn" => false, "eligible" => false, "reason" => "sign_in")
    end

    it "returns the member's saved picks" do
      Votings::BallotSubmitter.call(voting: voting, user: user,
                                    selections: {
                                      category.id.to_s => { "nominee_ids" => [nominees[1].id, nominees[0].id] }
                                    })
      sign_in user
      get "/vote/gra-roku-2026/ballot"

      body = response.parsed_body
      expect(body["eligible"]).to be(true)
      expect(body.dig("ballot", "selections", category.id.to_s, "nominee_ids")).to eq([nominees[1].id, nominees[0].id])
      token = VotingBallot.find_by(user: user).share_token
      expect(body["shareUrl"]).to end_with("/vote/gra-roku-2026/u/#{user.username}/#{token}")
    end

    it "tells the member whether their picks show on their profile" do
      Votings::BallotSubmitter.call(voting: voting, user: user, show_on_profile: true,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[0].id] } })
      sign_in user
      get "/vote/gra-roku-2026/ballot"

      expect(response.parsed_body.dig("ballot", "showOnProfile")).to be(true)
    end

    it "gives a suspended member no share link" do
      Votings::BallotSubmitter.call(voting: voting, user: user,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[0].id] } })
      user.add_role(:suspended)
      sign_in user
      get "/vote/gra-roku-2026/ballot"

      body = response.parsed_body
      expect(body["ballot"]).to be_present
      expect(body["shareUrl"]).to be_nil
    end
  end

  describe "PUT /vote/:slug/ballot" do
    before { sign_in user }

    it "saves the ballot and queues the share image" do
      sidekiq_assert_enqueued_with(job: Votings::GenerateShareImageWorker) do
        put "/vote/gra-roku-2026/ballot",
            params: { selections: { category.id => { nominee_ids: [nominees[2].id] } } }, as: :json
      end
      expect(response).to have_http_status(:ok)
      expect(VotingBallot.find_by(voting: voting, user: user).choices.pluck(:voting_nominee_id)).to eq([nominees[2].id])
    end

    it "does not re-render the share image when the same picks are sent again" do
      selections = { category.id => { nominee_ids: [nominees[2].id] } }
      put "/vote/gra-roku-2026/ballot", params: { selections: selections }, as: :json
      submitted_at = VotingBallot.find_by(user: user).submitted_at

      sidekiq_assert_no_enqueued_jobs(only: Votings::GenerateShareImageWorker) do
        put "/vote/gra-roku-2026/ballot", params: { selections: selections }, as: :json
      end
      expect(response).to have_http_status(:ok)
      expect(VotingBallot.find_by(user: user).submitted_at).to eq(submitted_at)
    end

    it "returns validation errors" do
      put "/vote/gra-roku-2026/ballot", params: { selections: {} }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to eq("base" => ["empty"])
    end

    it "ignores nested arrays and hashes in a malformed payload instead of failing" do
      put "/vote/gra-roku-2026/ballot",
          params: { selections: { category.id => { nominee_ids: [[nominees[0].id]] } } }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to eq("base" => ["empty"])

      put "/vote/gra-roku-2026/ballot",
          params: { selections: { category.id => { nominee_ids: { a: nominees[0].id } } } }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      put "/vote/gra-roku-2026/ballot",
          params: { selections: { category.id => { nominee_ids: [nominees[1].id, [nominees[0].id], { a: 1 }] } } },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(VotingBallot.find_by(user: user).choices.pluck(:voting_nominee_id)).to eq([nominees[1].id])
    end

    it "refuses members who may not vote" do
      user.update_column(:score, -10)
      put "/vote/gra-roku-2026/ballot",
          params: { selections: { category.id => { nominee_ids: [nominees[0].id] } } }, as: :json
      expect(response.parsed_body["errors"]).to eq("base" => ["low_score"])
    end
  end

  describe "showing the picks on the member's profile" do
    let(:selections) { { category.id => { nominee_ids: [nominees[2].id] } } }
    let(:ballot) { VotingBallot.find_by(voting: voting, user: user) }

    before do
      voting.update!(profile_block_until: 1.month.from_now)
      sign_in user
    end

    def vote(**extra)
      put "/vote/gra-roku-2026/ballot", params: { selections: selections, **extra }, as: :json
    end

    it "stores the choice sent with the ballot and refreshes the profile" do
      sidekiq_assert_enqueued_with(job: Users::BustCacheWorker, args: [user.id]) do
        vote(show_on_profile: true)
      end
      expect(response.parsed_body.dig("ballot", "showOnProfile")).to be(true)
      expect(ballot.show_on_profile).to be(true)
    end

    it "keeps it off when the voter turned it off" do
      vote(show_on_profile: false)
      expect(ballot.show_on_profile).to be(false)
    end

    it "keeps the stored choice when the ballot comes without it" do
      vote(show_on_profile: true)
      put "/vote/gra-roku-2026/ballot",
          params: { selections: { category.id => { nominee_ids: [nominees[1].id] } } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(ballot.reload.show_on_profile).to be(true)
    end

    it "never turns it on for a ballot sent without it" do
      vote
      expect(ballot.show_on_profile).to be(false)
    end

    it "switches only the flag for the same picks: no new pictures, updated_at stays" do
      vote(show_on_profile: true)
      ballot.update_columns(updated_at: 1.hour.ago)
      updated_at = ballot.reload.updated_at

      sidekiq_assert_no_enqueued_jobs(only: Votings::GenerateShareImageWorker) do
        vote(show_on_profile: false)
      end
      expect(response).to have_http_status(:ok)
      expect(ballot.reload.show_on_profile).to be(false)
      expect(ballot.updated_at).to eq(updated_at)
    end

    it "does not refresh the profile while the voting has no block" do
      voting.update!(profile_block_until: nil)

      sidekiq_assert_no_enqueued_jobs(only: Users::BustCacheWorker) do
        vote(show_on_profile: true)
      end
      expect(ballot.show_on_profile).to be(true)
    end
  end

  describe "PATCH /vote/:slug/ballot/visibility" do
    let(:path) { "/vote/gra-roku-2026/ballot/visibility" }

    def submit_ballot(show_on_profile: true)
      Votings::BallotSubmitter.call(voting: voting, user: user, show_on_profile: show_on_profile,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[0].id] } }).ballot
    end

    it "requires signing in" do
      patch path, params: { show_on_profile: true }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it "404s without a ballot" do
      sign_in user
      patch path, params: { show_on_profile: true }, as: :json
      expect(response).to have_http_status(:not_found)
    end

    it "404s for a ballot that was never sent" do
      create(:voting_ballot, voting: voting, user: user, submitted_at: nil)
      sign_in user
      patch path, params: { show_on_profile: true }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(VotingBallot.find_by(user: user).show_on_profile).to be(false)
    end

    it "refuses a request without a yes or no" do
      submit_ballot
      sign_in user
      patch path, params: { show_on_profile: "maybe" }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "switches the flag while the voting is open, without touching the ballot" do
      ballot = submit_ballot(show_on_profile: true)
      ballot.update_columns(updated_at: 1.hour.ago)
      updated_at = ballot.reload.updated_at
      sign_in user

      sidekiq_assert_no_enqueued_jobs(only: Votings::GenerateShareImageWorker) do
        patch path, params: { show_on_profile: false }, as: :json
      end
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("showOnProfile" => false)
      expect(ballot.reload.show_on_profile).to be(false)
      expect(ballot.updated_at).to eq(updated_at)
    end

    it "works after the voting has closed and refreshes the profile while the block shows" do
      ballot = submit_ballot(show_on_profile: false)
      voting.update!(closes_at: 1.minute.ago, profile_block_until: 1.month.from_now)
      sign_in user

      sidekiq_assert_enqueued_with(job: Users::BustCacheWorker, args: [user.id]) do
        patch path, params: { show_on_profile: true }, as: :json
      end
      expect(response).to have_http_status(:ok)
      expect(ballot.reload.show_on_profile).to be(true)
    end
  end

  it "requires signing in to vote" do
    put "/vote/gra-roku-2026/ballot", params: { selections: {} }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  describe "share page" do
    let(:ballot) do
      Votings::BallotSubmitter.call(voting: voting, user: user,
                                    selections: { category.id.to_s => { "nominee_ids" => [nominees[0].id] } }).ballot
    end
    let(:share_path) { "/vote/gra-roku-2026/u/#{user.username}/#{ballot.share_token}" }

    it "shows the member's picks with the link preview as og:image" do
      get share_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(nominees[0].display_title)
      page = Nokogiri::HTML(response.body)
      og_image = page.at_css('meta[property="og:image"]')["content"]
      expect(og_image).to match(%r{#{Regexp.escape(share_path)}/preview\?v=\d+\z})
      expect(page.at_css('meta[name="twitter:image:src"]')["content"]).to eq(og_image)
      expect(page.at_css('meta[property="og:image:width"]')["content"]).to eq("1200")
      expect(page.at_css('meta[property="og:image:height"]')["content"]).to eq("630")
    end

    it "can't be found by guessing the username alone" do
      expect { get "/vote/gra-roku-2026/u/#{user.username}/#{'0' * ballot.share_token.size}" }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { get "/vote/gra-roku-2026/u/#{user.username}/#{'0' * ballot.share_token.size}/image" }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { get "/vote/gra-roku-2026/u/#{user.username}/#{'0' * ballot.share_token.size}/preview" }
        .to raise_error(ActiveRecord::RecordNotFound)
    end

    it "uses a different token for every ballot" do
      other = Votings::BallotSubmitter.call(voting: voting, user: create(:user),
                                            selections: { category.id.to_s => { "nominee_ids" => [nominees[1].id] } })
      expect(other.ballot.share_token).not_to eq(ballot.share_token)
      expect(ballot.valid_share_token?(other.ballot.share_token)).to be(false)
    end

    it "404s, image included, once the member is suspended" do
      share_path # the ballot is submitted before the suspension
      user.add_role(:suspended)

      expect { get share_path }.to raise_error(ActiveRecord::RecordNotFound)
      expect { get "#{share_path}/image" }.to raise_error(ActiveRecord::RecordNotFound)
      expect { get "#{share_path}/preview" }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "404s for members without a ballot" do
      expect { get "/vote/gra-roku-2026/u/#{create(:user).username}/#{ballot.share_token}" }
        .to raise_error(ActiveRecord::RecordNotFound)
    end

    it "generates the image on demand and redirects to it" do
      get "#{share_path}/image"
      expect(response).to have_http_status(:redirect)
      expect(ballot.reload.share_image).to be_present
      expect(response).to redirect_to(ballot.share_image.url)
    end

    it "generates the link preview on demand and redirects to it" do
      get "#{share_path}/preview"

      ballot.reload
      expect(ballot.share_preview_image).to be_present
      expect(response).to redirect_to(ballot.share_preview_image.url)
      expect(MiniMagick::Image.open(ballot.share_preview_image.path).dimensions).to eq([1200, 630])
    end

    context "when both pictures are stored" do
      let(:image_path) { Rails.root.join("spec/fixtures/files/800x600.png") }

      before do
        ballot.update!(share_image: Rack::Test::UploadedFile.new(image_path, "image/png"),
                       share_preview_image: Rack::Test::UploadedFile.new(image_path, "image/png"))
        allow(Votings::GenerateShareImage).to receive(:call)
      end

      it "serves the vote card at /image" do
        get "#{share_path}/image"

        expect(response).to redirect_to(ballot.reload.share_image.url)
        expect(Votings::GenerateShareImage).not_to have_received(:call)
      end

      it "serves the link preview at /preview" do
        get "#{share_path}/preview"

        expect(response).to redirect_to(ballot.reload.share_preview_image.url)
        expect(ballot.share_preview_image.url).not_to eq(ballot.share_image.url)
        expect(Votings::GenerateShareImage).not_to have_received(:call)
      end
    end

    # Pictures drawn before the link preview existed: only the card is stored.
    context "when only an old-style card is stored" do
      before do
        ballot.update!(share_image: Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/800x600.png"),
                                                                 "image/png"))
      end

      it "draws both pictures for /preview and redirects to the new preview" do
        old_card = ballot.reload.share_image.url

        get "#{share_path}/preview"

        ballot.reload
        expect(ballot.share_preview_image).to be_present
        expect(response).to redirect_to(ballot.share_preview_image.url)
        expect(ballot.share_image.url).not_to eq(old_card)
        expect(MiniMagick::Image.open(ballot.share_image.path).width).to eq(1080)
      end

      it "keeps serving the card at /image without drawing" do
        allow(Votings::GenerateShareImage).to receive(:call)

        get "#{share_path}/image"

        expect(response).to redirect_to(ballot.reload.share_image.url)
        expect(Votings::GenerateShareImage).not_to have_received(:call)
      end
    end

    context "when the image is still being drawn elsewhere" do
      before { allow(Votings::GenerateShareImage).to receive(:call).and_return(false) }

      it "sends crawlers to the generic image without caching the redirect" do
        get "#{share_path}/image"

        expect(response).to redirect_to(Settings::General.main_social_image.to_s)
        expect(response.headers["Cache-Control"]).to include("no-store")
      end

      it "asks the voting app to retry" do
        get "#{share_path}/image", params: { attempt: 0 }

        expect(response).to have_http_status(:service_unavailable)
        expect(response.headers["Retry-After"]).to eq("3")
      end

      it "does the same for the link preview" do
        get "#{share_path}/preview"

        expect(response).to redirect_to(Settings::General.main_social_image.to_s)
        expect(response.headers["Cache-Control"]).to include("no-store")

        get "#{share_path}/preview", params: { attempt: 0 }

        expect(response).to have_http_status(:service_unavailable)
        expect(response.headers["Retry-After"]).to eq("3")
      end
    end

    it "falls back instead of failing when rendering raises" do
      allow(Votings::GenerateShareImage).to receive(:call).and_raise(MiniMagick::Error)

      get "#{share_path}/image"
      expect(response).to redirect_to(Settings::General.main_social_image.to_s)

      get "#{share_path}/preview"
      expect(response).to redirect_to(Settings::General.main_social_image.to_s)
    end
  end
end
