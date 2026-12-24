module Giveaways
  # Opens a draft, or a cancelled giveaway once more, to members. A second click on the
  # button finds it done and changes nothing.
  module Publish
    module_function

    # @return [String, nil] why it was not done
    def call(giveaway:, actor:)
      Giveaways.exclusively(giveaway, actor) do |current|
        next if current.published?
        next current.errors.full_messages.to_sentence unless current.publish

        Log.call("giveaway_published", giveaway: current, actor: actor)
        nil
      end
    end
  end
end
