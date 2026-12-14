require "rails_helper"

RSpec.describe "Admin::Games" do
  let(:admin) { create(:user, :super_admin) }

  before do
    sign_in admin
    allow(Igdb::Client).to receive(:configured?).and_return(false)
  end

  it "denies regular members" do
    sign_in create(:user)
    expect { get admin_games_path }.to raise_error(Pundit::NotAuthorizedError)
  end

  it "renders the catalog and the new game form" do
    create(:game, title: "Hades II")

    get admin_games_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Hades II", "Add a game")

    get new_admin_game_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Add to catalog")
  end

  it "adds a game by hand and finds it in the nominee search" do
    expect do
      post admin_games_path, params: { game: { title: "Obscure Jam Game", release_year: "2025" } }
    end.to change(Game, :count).by(1)
    expect(response).to redirect_to(admin_games_path)

    game = Game.last
    expect(game).to have_attributes(title: "Obscure Jam Game", release_year: 2025, igdb_id: nil)

    get admin_games_path
    expect(response.body).to include("manual")

    get search_admin_games_path(format: :json), params: { q: "jam game" }
    expect(response.parsed_body["local"].pluck("id")).to eq([game.id])
  end

  it "re-renders the form when the title is blank" do
    expect do
      post admin_games_path, params: { game: { title: "" } }
    end.not_to change(Game, :count)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "refuses a title that is already in the catalog" do
    existing = create(:game, title: "Hollow Knight")

    expect do
      post admin_games_path, params: { game: { title: "hollow KNIGHT" } }
    end.not_to change(Game, :count)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("already in the catalog", edit_admin_game_path(existing))
  end

  it "deletes a game that is not used as a nominee" do
    game = create(:game)

    expect { delete admin_game_path(game) }.to change(Game, :count).by(-1)
    expect(response).to redirect_to(admin_games_path)
  end

  it "keeps a game that is used as a nominee" do
    game = create(:game)
    create(:voting_nominee, game: game)

    expect { delete admin_game_path(game) }.not_to change(Game, :count)
    expect(response).to redirect_to(edit_admin_game_path(game))
    expect(flash[:alert]).to be_present

    get edit_admin_game_path(game)
    expect(response.body).to include("Used as a nominee in a voting")
    expect(response.body).not_to include("Delete from catalog")
  end

  it "shows the edit page of a hand-added game without IGDB actions" do
    game = create(:game, igdb_id: nil)

    get edit_admin_game_path(game)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Delete from catalog")
    expect(response.body).not_to include("Refresh from IGDB")
  end
end
