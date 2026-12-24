module Giveaways
  # From which device and address a request came, as keyed hashes. They can only be
  # compared with each other: the address can't be read back, and without the
  # site's secret nobody can tell which hash an address has.
  #
  # The device is a random number in a signed cookie, so it can't be made up. It
  # counts only when the browser sends it back: without cookies, or right after
  # they were cleared, there is no device. The evidence is weaker then, that's all.
  class Fingerprint
    COOKIE = :giveaway_device
    DEVICE_FORMAT = /\A\h{8}(-\h{4}){3}-\h{12}\z/

    attr_reader :device_hash, :ip_hash

    def self.of(request)
      # IPv6 by its /64 network: that is one subscriber.
      new(device: device_in(request), address: ClientIp.bucket(ClientIp.call(request)))
    end

    # Gives the browser its number, unless it has one.
    def self.mark_device(request)
      return if device_in(request)

      request.cookie_jar.signed[COOKIE] = {
        value: SecureRandom.uuid, expires: 1.year, httponly: true, same_site: :lax, secure: request.ssl?
      }
    end

    # The same for two spellings of one mailbox.
    def self.email_hash(email)
      address = EmailNormalizer.call(email)
      hash_of("email", address) if address
    end

    def self.hash_of(kind, value)
      OpenSSL::HMAC.hexdigest("SHA256", Cipher.secret("giveaways-fingerprint-v1"), "#{kind}:#{value}")
    end

    def self.device_in(request)
      device = request.cookie_jar.signed[COOKIE]
      device if device.is_a?(String) && device.match?(DEVICE_FORMAT)
    end
    private_class_method :device_in

    def initialize(device: nil, address: nil)
      @device_hash = self.class.hash_of("device", device) if device.present?
      @ip_hash = self.class.hash_of("ip", address) if address.present?
    end

    # For the log and error reports.
    def inspect
      "#<#{self.class.name}>"
    end
  end
end
