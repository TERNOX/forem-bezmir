module Giveaways
  # Different spellings of one mailbox become the same text: letter case, a "+tag",
  # and, where the provider ignores them (Gmail), dots. Only for comparing, never
  # for writing to it.
  module EmailNormalizer
    GMAIL_DOMAINS = %w[gmail.com googlemail.com].freeze

    module_function

    # @return [String, nil] nil when it is not an address
    def call(email)
      local, _, domain = email.to_s.strip.downcase.rpartition("@")
      return if local.empty? || domain.empty?

      # "+tag@example.com" has nothing in front of the tag, so it stays.
      name = local.split("+", 2).first.presence || local
      return "#{name}@#{domain}" unless domain.in?(GMAIL_DOMAINS)

      "#{name.delete('.').presence || name}@#{GMAIL_DOMAINS.first}"
    end
  end
end
