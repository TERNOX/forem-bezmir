# A member's account on a gaming platform, shown on their public profile.
#
# Only a validated identifier is ever stored (in +profiles.data+, under the platform's +attribute+), and links are
# always built here from that identifier: a URL typed by a member is parsed, never rendered.
class GamingAccount
  STEAM_URL = %r{\A(?:https?://)?(?:www\.)?steamcommunity\.com/(id|profiles)/([^/?#\s]+)(?:[/?#]\S*)?\z}i
  STEAM_ID64 = /\A7656\d{13}\z/
  # Individual accounts only: the base ID plus a 32-bit account number.
  STEAM_ID64_RANGE = (76_561_197_960_265_729..76_561_202_255_233_023)
  STEAM_VANITY = /\A[a-z0-9_-]{2,32}\z/

  PSN_URL = %r{\A(?:https?://)?(?:(?:www\.)?psnprofiles\.com|profile\.playstation\.com|my\.playstation\.com/profile)
               /([^/?#\s]+)/?(?:[?#]\S*)?\z}ix
  PSN_ID = /\A[a-z0-9_-]{3,16}\z/i

  XBOX_URL = %r{\A(?:https?://)?(?:
               (?:www\.)?xbox\.com(?:/[a-z-]{2,10})?/play/user(?:/|\?gamertag=)|
               play\.xbox\.com(?:/[a-z-]{2,10})?/user(?:/|\?gamertag=)|
               account\.xbox\.com(?:/[a-z-]{2,10})?/profile\?gamertag=
             )([^/?&]+)(?:[/?&]\S*)?\z}ix
  # Modern gamertags may use other alphabets, Cyrillic included.
  XBOX_GAMERTAG = /\A\p{L}[\p{L}\p{M}\p{N} ]{0,14}(?:#\d{1,6})?\z/

  NINTENDO_SEPARATORS = /[\s\p{Pd}_.:]/
  NINTENDO_CODE = /\A(?:SW)?(\d{4})(\d{4})(\d{4})\z/i

  MAX_INPUT_LENGTH = 300

  # Display order of the platforms, both in the settings and on the profile.
  ICONS = {
    steam_id: "steam",
    psn_id: "playstation",
    xbox_gamertag: "xbox",
    nintendo_friend_code: "nintendo-switch"
  }.freeze
  ATTRIBUTES = ICONS.keys.freeze

  class << self
    # @return [Array<GamingAccount>] the accounts filled in on this profile, in display order
    def for(profile)
      ATTRIBUTES.filter_map do |attribute|
        identifier = profile.public_send(attribute)
        new(attribute, identifier) if identifier.present?
      end
    end

    # @return [String, nil] the canonical identifier, or nil when the input isn't a valid account on that platform
    def normalize(attribute, input)
      value = clean(input)
      return if value.blank? || value.length > MAX_INPUT_LENGTH

      __send__(:"normalize_#{attribute}", value)
    end

    private

    def clean(input)
      input.to_s.scrub("").unicode_normalize(:nfkc).gsub(/\p{Cf}/, "").squish
    end

    # Vanity names are case-insensitive on Steam, so they are stored in lower case. A vanity name and a SteamID64 can
    # still belong to one account: telling that would take a request to Steam.
    def normalize_steam_id(value)
      kind, id = value.match(STEAM_URL)&.captures
      id = (id || value).downcase

      return (id if STEAM_ID64_RANGE.cover?(id.to_i)) if id.match?(STEAM_ID64)

      id if kind&.downcase != "profiles" && id.match?(STEAM_VANITY)
    end

    def normalize_psn_id(value)
      id = value[PSN_URL, 1] || value
      id if id.match?(PSN_ID)
    end

    def normalize_xbox_gamertag(value)
      from_url = value[XBOX_URL, 1]
      value = clean(CGI.unescape(from_url)) if from_url
      value = value.gsub(/\s*#\s*/, "#")

      value if value.match?(XBOX_GAMERTAG)
    end

    def normalize_nintendo_friend_code(value)
      digits = value.gsub(NINTENDO_SEPARATORS, "").match(NINTENDO_CODE)
      "SW-#{digits.captures.join('-')}" if digits
    end
  end

  attr_reader :attribute, :identifier

  def initialize(attribute, identifier)
    @attribute = attribute
    @identifier = identifier
  end

  def icon
    ICONS.fetch(attribute)
  end

  def platform_name
    Profile.human_attribute_name(attribute)
  end

  # A bare SteamID64 means nothing to a reader, so the platform name stands in for it.
  def label
    steam_id64? ? platform_name : identifier
  end

  # @return [String, nil] nil for Nintendo, which has no public profile pages
  def url
    id = ERB::Util.url_encode(identifier)

    case attribute
    when :steam_id then "https://steamcommunity.com/#{steam_id64? ? 'profiles' : 'id'}/#{id}"
    when :psn_id then "https://profile.playstation.com/#{id}"
    when :xbox_gamertag then "https://www.xbox.com/play/user/#{id}"
    end
  end

  private

  def steam_id64?
    attribute == :steam_id && identifier.match?(STEAM_ID64)
  end
end
