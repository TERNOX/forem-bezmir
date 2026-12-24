module Giveaways
  # Two titles are the same game when their keys are equal: letter case, spaces,
  # punctuation, ™ and accents don't matter, every word and number does.
  #
  #   "S.T.A.L.K.E.R. 2" and "STALKER 2", "God of War Ragnarök" and "God of War: Ragnarok"
  #   but not "Hades" and "Hades II"
  module TitleKey
    module_function

    # @return [String, nil] nil for a title without letters and digits: it equals nothing
    def call(title)
      # Trademark signs go first: compatibility forms would turn "™" into "TM".
      text = title.to_s.gsub(/[™®©℠]/, "").unicode_normalize(:nfkd)
      # Only from Latin letters: in Cyrillic "й" and "ї" are letters of their own.
      text = text.gsub(/(\p{Latin})\p{Mn}+/, '\1').unicode_normalize(:nfkc).downcase
      text.gsub("&", " and ")
        .gsub(/(?<=\d)[^\p{L}\p{N}]+(?=\d)/, "_") # "1.5" is not "15"
        .gsub(/[^\p{L}\p{N}_]+/, "").presence
    end
  end
end
