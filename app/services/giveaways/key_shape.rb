module Giveaways
  # Does a pasted cell look like a key? Knows the shapes of the stores (Steam, GOG,
  # Epic, Xbox, PlayStation, Nintendo, Ubisoft), numbers of gift cards and links where
  # something is redeemed, in any letter case. Only a guess: whoever pastes a cell that
  # does not look like one is asked about it (KeyImporter), nothing is refused here.
  module KeyShape
    LINK = %r{\A[a-z][a-z\d+.-]*://}i
    # humblebundle.com/gift?key=…, gog.com/redeem/…, registerkey?key=…, redeem.microsoft.com/…
    REDEEM_LINK = %r{
      [/?&](?:redeem|gifts?|ackgift|giftcode|registerkey|activate|claim|keys?|codes?|token|download)[/?&=\#.].{4,}
    }ix
    UUID = /\A\h{8}(?:-\h{4}){3}-\h{12}\z/
    # "PlayStation5", "Deluxe2024": a word with a number behind it.
    WORD_AND_NUMBER = /\A[a-z]+\d{1,4}\z/i
    # The shortest codes people buy have 12 characters; a bit less, to be safe.
    MIN_SOLID = 10
    MIN_GROUPED = 12

    module_function

    def key?(text)
      return text.match?(REDEEM_LINK) if text.match?(LINK)
      return true if text.match?(UUID)

      groups = text.split(/[-[:space:]]+/, -1)
      return false unless groups.all? { |group| group.match?(/\A[a-z0-9]+\z/i) }

      solid_with_ending?(groups) || grouped?(groups, spaces: text.match?(/[[:space:]]/))
    end

    # Hides what may be a key in a text that is going to be shown: "…CCC1 (EU)".
    def mask(text)
      return "…#{text.last(4)}" if key?(text)

      text.gsub(/[a-z0-9]+(?:-[a-z0-9]+)*/i) { |word| key?(word) ? "…#{word.last(4)}" : word }
    end

    # One piece: "B0ABCDEF12345678", also with a short part behind it, as old Steam
    # keys have ("237ABCDGHJLPRST 23").
    def solid_with_ending?(groups)
      groups.any? { |group| solid?(group) } && groups.all? { |group| group.match?(/\d/) }
    end

    # A word has no digits in the middle, so letters alone are never sure.
    def solid?(group)
      group.length >= MIN_SOLID && group.match?(/\d/) && !group.match?(WORD_AND_NUMBER)
    end

    # "AAAAA-BBBBB-CCCCC", "1234 5678 9012", and Ubisoft's "AAA-BBBB-CCCC-DDDD-EEEE". A
    # key that lost its last character has groups of different lengths.
    def grouped?(groups, spaces:)
      return false unless even?(groups.map(&:length))

      text = groups.join
      return true if text.match?(/\A\d+\z/) || groups.any? { |group| group.match?(/[a-z]\d|\d[a-z]/i) }

      # Letters alone: between spaces they are words ("Full Game 2024"), and small ones
      # may be ("half-life-alyx") unless the groups are as long as Steam's.
      !spaces && (text == text.upcase || (text == text.downcase && groups.last.length == 5))
    end

    def even?(lengths)
      return false if lengths.size < 3 || lengths.sum < MIN_GROUPED || lengths.last < 4
      return true if lengths.uniq.one?

      lengths.size > 3 && lengths.first == 3 && lengths.drop(1).uniq == [4]
    end
  end
end
