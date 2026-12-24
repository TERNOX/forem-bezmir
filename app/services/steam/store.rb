# Fork-only: the public Steam store, read-only and without an API key. Requests
# go to the store host with a number or an escaped title, and pictures come only
# from Steam's own image hosts. Nothing about our members is ever sent.
module Steam
  class Store
    HOST = "https://store.steampowered.com".freeze
    IMAGE_HOST = /\.steamstatic\.com\z/
    IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze
    # Some games are sold (and shown) only in one of them, for example
    # "Fallout: New Vegas" is missing from the Ukrainian store.
    COUNTRIES = %w[us ua].freeze
    TIMEOUT = 10
    MAX_JSON_SIZE = 2.megabytes
    MAX_IMAGE_SIZE = 5.megabytes
    NETWORK_ERRORS = [
      HTTParty::Error, Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError,
      Net::ProtocolError, Net::HTTPBadResponse, Zlib::Error
    ].freeze

    # No usable answer now (network, rate limit, an error page): worth a retry.
    class Unavailable < StandardError; end

    App = Struct.new(:id, :title, :image_url, keyword_init: true)

    # @return [App, nil] nil when the store does not show such a product
    def app(app_id)
      COUNTRIES.each do |country|
        answer = get_json("/api/appdetails", appids: Integer(app_id), filters: "basic", l: "english", cc: country)
        entry = answer.values.first
        data = entry["data"] if entry.is_a?(Hash) && entry["success"]
        next unless data.is_a?(Hash) && data["name"].present?

        return App.new(id: Integer(app_id), title: data["name"].squish, image_url: data["header_image"].presence)
      end
      nil
    end

    # Titles in Cyrillic are only known to the Ukrainian store. The answer is a
    # loose search ("Hades" also finds "Hades II"): compare the titles.
    #
    # @return [Array<App>] without pictures
    def search(title)
      language, country = title.match?(/\p{Cyrillic}/) ? %w[ukrainian ua] : %w[english us]
      Array(get_json("/api/storesearch/", term: title, l: language, cc: country)["items"]).filter_map do |item|
        App.new(id: item["id"], title: item["name"].to_s.squish) if item["type"] == "app"
      end
    end

    # @return [Tempfile, nil] nil for an address outside Steam's image hosts
    def download_image(url)
      uri = URI.parse(url.to_s)
      return unless uri.is_a?(URI::HTTPS) && uri.host.to_s.match?(IMAGE_HOST)

      body = get(uri.to_s, limit: MAX_IMAGE_SIZE)
      extension = File.extname(uri.path).downcase.presence_in(IMAGE_EXTENSIONS) || ".jpg"
      Tempfile.new(["steam", extension], binmode: true).tap do |file|
        file.write(body)
        file.rewind
      end
    rescue URI::InvalidURIError
      nil
    end

    private

    def get_json(path, query)
      answer = JSON.parse(get("#{HOST}#{path}", query: query, limit: MAX_JSON_SIZE))
      # "null" is what Steam says when it is asked too often.
      raise Unavailable, "Steam gave no data" unless answer.is_a?(Hash)

      answer
    rescue JSON::ParserError
      raise Unavailable, "Steam did not answer with JSON"
    end

    # Reads the answer in parts, so that a huge one is dropped halfway.
    def get(url, limit:, query: nil)
      body = "".b
      response = HTTParty.get(url, query: query, timeout: TIMEOUT, follow_redirects: false,
                                   stream_body: true) do |part|
        body << part.b
        raise Unavailable, "Steam's answer is too big" if body.bytesize > limit
      end
      raise Unavailable, "Steam answered HTTP #{response.code}" unless response.code == 200

      body
    rescue *NETWORK_ERRORS => e
      raise Unavailable, "Steam request failed: #{e.class}"
    end
  end
end
