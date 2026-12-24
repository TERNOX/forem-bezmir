module Giveaways
  # Encrypts game keys at rest and fingerprints them for duplicate checks.
  #
  # Both secrets are derived from SECRET_KEY_BASE: rotating it makes every
  # stored key unreadable, so export unused keys first. The derivation is spelled
  # out here instead of using Rails.application.key_generator, whose digest is an
  # app-wide setting (config/application.rb pins SHA1 for cookies) that may
  # change one day; stored keys must not depend on it.
  module Cipher
    # The stored value can't be decrypted (secret rotated, or damaged data).
    class UnreadableError < StandardError; end

    VERSION_PREFIX = "v1:".freeze
    ITERATIONS = 1000
    # Zero-width characters that come along with a paste.
    INVISIBLE = /[\u200B-\u200D\u2060\uFEFF]/

    module_function

    def encrypt(text)
      VERSION_PREFIX + encryptor.encrypt_and_sign(text)
    end

    def decrypt(stored)
      encryptor.decrypt_and_verify(stored.to_s.delete_prefix(VERSION_PREFIX))
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      raise UnreadableError, "The stored value can't be decrypted"
    end

    # Same digest for the same key whatever its case and spacing.
    def digest(code)
      OpenSSL::HMAC.hexdigest("SHA256", secret("giveaways-unit-digest-v1"), normalize(code))
    end

    def normalize(code)
      code.gsub(INVISIBLE, "").gsub(/[[:space:]]/, "").upcase
    end

    def encryptor
      @encryptor ||= ActiveSupport::MessageEncryptor.new(
        secret("giveaways-unit-code-v1"), cipher: "aes-256-gcm", serializer: JSON
      )
    end

    def secret(purpose)
      @secrets ||= {}
      @secrets[purpose] ||= ActiveSupport::KeyGenerator.new(
        Rails.application.secret_key_base, iterations: ITERATIONS, hash_digest_class: OpenSSL::Digest::SHA256
      ).generate_key(purpose, 32)
    end
  end
end
