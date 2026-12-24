# Fork-only: game key giveaways. Keys are made up.
FactoryBot.define do
  factory :giveaway do
    kind { "pool" }
    sequence(:title) { |n| "Giveaway #{n}" }
    # Whoever creates giveaways has a role for it (Giveaways::Access).
    created_by factory: %i[user super_moderator]

    trait :raffle do
      kind { "raffle" }
      closes_at { 1.week.from_now }
    end

    trait :with_key do
      after(:create) { |giveaway| create(:giveaway_unit, item: create(:giveaway_item, giveaway: giveaway)) }
    end

    trait :published do
      with_key
      after(:create) { |giveaway| giveaway.publish || raise(giveaway.errors.full_messages.to_sentence) }
    end
  end

  factory :giveaway_item do
    giveaway
    sequence(:title) { |n| "Prize #{n}" }

    trait :manual do
      delivery { "manual" }
      platform { "other" }
    end
  end

  factory :giveaway_unit do
    item factory: %i[giveaway_item]
    sequence(:code) { |n| format("TESTA-TESTB-%05d", n) }
  end

  factory :giveaway_participation do
    giveaway
    user
  end

  # The unit comes first: its prize and giveaway are the ones of the award.
  factory :giveaway_award do
    unit factory: %i[giveaway_unit]
    item { unit.item }
    giveaway { item.giveaway }
    user
    recipient_label { "@#{user.username}" if user }
    source { "pick" }
    status { "delivered" }

    after(:create) { |award| award.unit.update!(status: "assigned") unless award.revoked? }
  end
end
