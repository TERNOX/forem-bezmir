require "rails_helper"

# The rules live in Giveaways::Access; checked here through the policy.
RSpec.describe GiveawayPolicy, type: :policy do
  let(:own) { create(:giveaway, created_by: user) }
  let(:other) { create(:giveaway) }

  def access(user)
    { index: described_class.new(user, Giveaway).index?,
      own: described_class.new(user, own).manage?,
      other: described_class.new(user, other).manage?,
      administer: described_class.new(user, Giveaway).administer?,
      scope: described_class::Scope.new(user, Giveaway).resolve.where(id: [own.id, other.id]).order(:id).to_a }
  end

  shared_examples "full access" do
    it "manages everything" do
      expect(access(user)).to eq(index: true, own: true, other: true, administer: true, scope: [own, other])
    end
  end

  shared_examples "creator access" do
    it "manages only their own giveaways and no settings" do
      expect(access(user)).to eq(index: true, own: true, other: false, administer: false, scope: [own])
    end
  end

  shared_examples "no access" do
    it "manages nothing, not even giveaways created before" do
      expect(access(user)).to eq(index: false, own: false, other: false, administer: false, scope: [])
    end
  end

  %i[admin super_admin].each do |role|
    context "with #{role}" do
      let(:user) { create(:user, role) }

      it_behaves_like "full access"
    end
  end

  context "with super_moderator" do
    let(:user) { create(:user, :super_moderator) }

    it_behaves_like "creator access"
  end

  context "with tag_moderator" do
    let(:user) { create(:user, :tag_moderator) }

    it_behaves_like "creator access"
  end

  context "with the personal giveaway role" do
    let(:user) { create(:user, :single_resource_admin, resource: Giveaway) }

    it_behaves_like "creator access"
  end

  context "with trusted while the setting is off" do
    let(:user) { create(:user, :trusted) }

    it_behaves_like "no access"
  end

  context "with trusted while the setting is on" do
    let(:user) { create(:user, :trusted) }

    before { Settings::Giveaways.creator_roles = %w[trusted] }

    it_behaves_like "creator access"
  end

  context "with a moderator role that was unticked" do
    let(:user) { create(:user, :super_moderator) }

    before { Settings::Giveaways.creator_roles = %w[trusted] }

    it_behaves_like "no access"
  end

  context "with another resource role" do
    let(:user) { create(:user, :single_resource_admin, resource: Badge) }

    it_behaves_like "no access"
  end

  context "with a tech admin" do
    let(:user) { create(:user, :tech_admin) }

    it_behaves_like "no access"
  end

  context "without roles" do
    let(:user) { create(:user) }

    it_behaves_like "no access"
  end

  %i[suspended spam].each do |status|
    context "with #{status}, whatever other roles are left" do
      let(:user) { create(:user, :super_admin) }

      before do
        user.add_role(:super_moderator)
        user.add_role(status)
      end

      it_behaves_like "no access"
    end
  end

  it "ends with the role even when the row disappears without callbacks and roles were cached" do
    Settings::Giveaways.creator_roles = %w[trusted]
    user = create(:user, :trusted)
    expect(user.trusted?).to be(true)
    expect(user.roles.load.map(&:name)).to include("trusted")
    expect(Giveaways::Access.creator?(user)).to be(true)

    ActiveRecord::Base.connection.execute("DELETE FROM users_roles WHERE user_id = #{user.id}")

    expect(user.trusted?).to be(true) # the stale answer this feature must not use
    expect(Giveaways::Access.creator?(user)).to be(false)
  end

  it "gives nobody a giveaway whose creator is gone, except full access" do
    orphan = create(:giveaway, created_by: nil)
    moderator = create(:user, :super_moderator)
    expect(Giveaways::Access.manage?(moderator, orphan)).to be(false)
    expect(Giveaways::Access.scope(moderator)).to be_empty
    expect(Giveaways::Access.manage?(create(:user, :admin), orphan)).to be(true)
  end

  it "answers no for a visitor" do
    expect(Giveaways::Access.creator?(nil)).to be(false)
    expect(Giveaways::Access.scope(nil)).to be_empty
  end
end
