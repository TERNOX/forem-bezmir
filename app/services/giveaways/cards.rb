module Giveaways
  # Prizes and awards as JSON for the member's pages. An award says only that
  # there is a key, never what it is.
  module Cards
    module_function

    def prize(item)
      { itemId: item.id, title: item.title, imageUrl: item.image_url, placeholderTone: item.placeholder_tone,
        platform: item.platform, note: item.note, delivery: item.delivery, storeUrl: item.store_link }
    end

    def award(award)
      item = award.item
      prize(item).merge(id: award.id, status: award.status, winnerPrompt: item.winner_prompt,
                        winnerNote: award.winner_note)
    end
  end
end
