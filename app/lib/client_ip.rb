# The one answer to "which address is this visitor on" (fork-only).
#
# The site sits behind Cloudflare, so Rails' `request.remote_ip` is a Cloudflare edge shared by
# many visitors. Cloudflare names the visitor in CF-Connecting-IP, but any client can send that
# header too, so it counts only when the peer (the address that reached our own proxies) is
# inside Cloudflare's ranges. Everything else falls back to the peer, never to a value the
# visitor supplied.
#
# Runs inside Rack::Attack for every throttled path: memoised per request, never raises.
module ClientIp
  # Verified on 2026-12-24 against https://www.cloudflare.com/ips-v4 and /ips-v6.
  # A range missing here only means its visitors are seen as the edge address, never a block.
  CLOUDFLARE_RANGES = %w[
    173.245.48.0/20
    103.21.244.0/22
    103.22.200.0/22
    103.31.4.0/22
    141.101.64.0/18
    108.162.192.0/18
    190.93.240.0/20
    188.114.96.0/20
    197.234.240.0/22
    198.41.128.0/17
    162.158.0.0/15
    104.16.0.0/13
    104.24.0.0/14
    172.64.0.0/13
    131.0.72.0/22
    2400:cb00::/32
    2606:4700::/32
    2803:f800::/32
    2405:b500::/32
    2405:8100::/32
    2a06:98c0::/29
    2c0f:f248::/32
  ].map { |range| IPAddr.new(range) }.freeze

  ENV_KEY = "client_ip.resolved".freeze

  # One bare address: IPAddr alone would also take a netmask, a zone id or brackets.
  ADDRESS_FORMAT = /\A[0-9a-fA-F:.]{2,45}\z/

  def self.call(request)
    from_env(request.env)
  end

  def self.from_env(env)
    env[ENV_KEY] ||= resolve(env)
  end

  # What limits are counted by. One IPv6 subscriber holds a whole /64 and can take a new address
  # for every request, so IPv6 is counted by that network.
  def self.bucket(ip)
    address = parse(ip)
    return ip.to_s unless address

    address.ipv6? ? "#{address.mask(64)}/64" : address.to_s
  end

  def self.resolve(env)
    peer = parse(peer_address(env))
    visitor = parse(env["HTTP_CF_CONNECTING_IP"]) if peer && believe_header?(env, peer)
    (visitor || peer || env["REMOTE_ADDR"]).to_s
  rescue StandardError
    env["REMOTE_ADDR"].to_s
  end
  private_class_method :resolve

  # A Worker on anyone's Cloudflare account can call us from Cloudflare's ranges with a
  # CF-Connecting-IP of its choice; Cloudflare marks those requests with CF-Worker.
  def self.believe_header?(env, peer)
    !env.key?("HTTP_CF_WORKER") && CLOUDFLARE_RANGES.any? { |range| range.include?(peer) }
  end
  private_class_method :believe_header?

  # `request.remote_ip`, minus the visitor-supplied Client-IP header: Rails either raises on it
  # or, with no public address in X-Forwarded-For, believes it.
  def self.peer_address(env)
    request = ActionDispatch::Request.new(env.except("HTTP_CLIENT_IP"))
    ActionDispatch::RemoteIp::GetIp.new(request, false, ActionDispatch::RemoteIp::TRUSTED_PROXIES).to_s
  end
  private_class_method :peer_address

  def self.parse(value)
    IPAddr.new(value).native if value.is_a?(String) && value.match?(ADDRESS_FORMAT)
  rescue ArgumentError # also IPAddr::Error, and a header with broken encoding
    nil
  end
  private_class_method :parse
end
