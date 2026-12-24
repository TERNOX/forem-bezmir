require "rails_helper"

RSpec.describe "Credits" do
  describe "GET /credits" do
    let(:user) { create(:user) }
    let(:org_member) { create(:user, :org_member) }
    let(:org_admin) { create(:user, :org_admin) }

    it "shows credits page" do
      sign_in user
      get "/credits"
      expect(response.body).to include("You have")
    end

    it "shows credits page if user belongs to an org" do
      org = org_member.organizations.first
      sign_in org_member
      get "/credits"
      expect(response.body).to include("You have")
      expect(response.body).not_to include(CGI.escapeHTML(org.name))
    end

    it "shows credits page if user belongs to an org and is org admin" do
      org = org_admin.organizations.first
      sign_in org_admin
      get "/credits"
      expect(response.body).to include(CGI.escapeHTML(org.name))
    end

    it "links to the page that sells credits only when payments are set up" do
      sign_in org_admin
      [["", false], ["pk_test", true]].each do |key, shown|
        allow(Settings::General).to receive(:stripe_publishable_key).and_return(key)
        get "/credits"
        links = Nokogiri::HTML(response.body).css("a[href^='/credits/purchase']")
        expect(links.size).to eq(shown ? 2 : 0)
      end
    end

    context "when the user has made purchases that will appear in the ledger" do
      let(:params) { { spent: true, spent_at: Time.current } }

      it "shows unattributed purchases" do
        purchase_params = { user: user }
        create(:credit, params.merge(purchase_params))

        sign_in user
        get credits_path

        expect(response.body).to include("Purchase history")
        expect(response.body).to include("Miscellaneous items")
      end

      context "with a game from a giveaway" do # rubocop:disable RSpec/NestedGroups
        let(:award) do
          item = create(:giveaway_item, title: "Hades & <b>friends</b>")
          create(:giveaway_award, unit: create(:giveaway_unit, item: item, code: "SECRE-TCODE-00001"), user: user)
        end
        let(:rows) { Nokogiri::HTML(response.body).css(".ledger tbody tr").map { |row| row.text.squish } }

        before do
          Credit.add_to(user, 5)
          Giveaways::Credits.spend(award, 3)
          sign_in user
        end

        it "shows the game and links to the giveaway when it has a page" do
          get credits_path
          expect(rows.sole).to start_with("Giveaway game Hades & <b>friends</b> 3 20")
          expect(response.body).not_to include(giveaway_path(award.giveaway.slug))
          expect(response.body).not_to match(/SECRE|00001/)

          allow(Settings::Giveaways).to receive(:enabled).and_return(true)
          award.giveaway.update_columns(published_at: 1.day.ago)
          get credits_path
          expect(response.body).to include(%(href="#{giveaway_path(award.giveaway.slug)}"))
        end

        it "works after the award is gone" do
          award.delete
          get credits_path
          expect(response).to have_http_status(:ok)
          expect(rows.sole).to start_with("Miscellaneous items 3")
        end

        it "has the plural forms Ukrainian needs" do
          texts = [1, 3, 5].map { |count| I18n.t("views.credits.status.user", count: count, locale: :uk) }
          expect(texts).to match([/1 особистий бал /, /3 особисті бали /, /5 особистих балів /])
        end
      end
    end
  end

  describe "POST credits" do
    let(:user) { create(:user) }
    let(:org_admin) { create(:user, :org_admin) }
    let(:admin_org_id) { org_admin.organizations.first.id }
    let(:stripe_helper) { StripeMock.create_test_helper }

    def charges(customer)
      Stripe::Charge.list(customer: customer.id)
    end

    before do
      StripeMock.start
      sign_in user
    end

    after do
      StripeMock.stop
    end

    it "creates unspent credits" do
      post "/credits", params: {
        credit: {
          number_to_purchase: 25
        },
        stripe_token: stripe_helper.generate_card_token
      }
      expect(user.credits.where(spent: false).size).to eq(25)
    end

    it "makes a valid Stripe charge" do
      post "/credits", params: {
        credit: {
          number_to_purchase: 20
        },
        stripe_token: stripe_helper.generate_card_token
      }
      customer = Payments::Customer.get(user.stripe_id_code)
      expect(charges(customer).first.amount).to eq 8000
    end

    context "when a user already has a card" do
      before do
        customer = Payments::Customer.create(email: user.email)
        user.update_column(:stripe_id_code, customer.id)
        customer.sources.create(source: stripe_helper.generate_card_token)
      end

      it "makes a valid Stripe charge" do
        customer = Payments::Customer.get(user.stripe_id_code)
        post "/credits", params: {
          credit: {
            number_to_purchase: 20
          },
          selected_card: customer.sources.first.id
        }
        expect(charges(customer).first.amount).to eq 8000
      end

      it "creates unspent credits" do
        customer = Payments::Customer.get(user.stripe_id_code)
        post "/credits", params: {
          credit: {
            number_to_purchase: 20
          },
          selected_card: customer.sources.first.id
        }
        expect(user.credits.where(spent: false).size).to eq(20)
      end

      it "charges a new card if given one" do
        post "/credits", params: {
          credit: {
            number_to_purchase: 20
          },
          stripe_token: stripe_helper.generate_card_token
        }
        customer = Payments::Customer.get(user.stripe_id_code)
        card_id = customer.sources.data.last.id
        expect(charges(customer).first.source.id).to eq card_id
      end
    end

    context "when purchasing as an organization" do
      before { sign_in org_admin }

      it "creates unspent credits for the organization" do
        post "/credits", params: {
          organization_id: admin_org_id,
          credit: {
            number_to_purchase: 20
          },
          stripe_token: stripe_helper.generate_card_token
        }
        expect(Credit.where(organization_id: admin_org_id, spent: false).size).to eq 20
      end

      it "makes a valid Stripe charge" do
        post "/credits", params: {
          organization_id: admin_org_id,
          credit: {
            number_to_purchase: 20
          },
          stripe_token: stripe_helper.generate_card_token
        }
        customer = Payments::Customer.get(org_admin.stripe_id_code)
        expect(charges(customer).first.amount).to eq 8000
      end

      it "does not create unspent credits for the current_user" do
        post "/credits", params: {
          organization_id: admin_org_id,
          credit: {
            number_to_purchase: 20
          },
          stripe_token: stripe_helper.generate_card_token
        }
        expect(org_admin.credits.where(spent: false).size).to eq 0
      end
    end

    context "when payment fails" do
      it "does not reward credits" do
        StripeMock.prepare_card_error(:card_declined, :new_charge)

        post "/credits", params: {
          credit: {
            number_to_purchase: 25
          },
          stripe_token: stripe_helper.generate_card_token
        }
        expect(user.credits.where(spent: false).size).to eq(0)
      end

      it "does not reward credits for orgs" do
        sign_in org_admin

        StripeMock.prepare_card_error(:card_declined, :new_charge)

        post "/credits", params: {
          organization_id: admin_org_id,
          credit: {
            number_to_purchase: 25
          },
          stripe_token: stripe_helper.generate_card_token
        }
        expect(Credit.where(organization_id: admin_org_id, spent: false).size).to eq(0)
      end
    end
  end
end
