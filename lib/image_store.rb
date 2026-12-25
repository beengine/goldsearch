require 'aws-sigv4'
require 'net/http'
require 'securerandom'

# Public image bucket (Tigris, S3 API). Credentials come from the secrets set by `fly storage create`.
module ImageStore
  Error = Class.new(StandardError)

  MAX_BYTES = 8 * 1024 * 1024
  CACHE = 'public, max-age=31536000, immutable'.freeze
  EXTENSIONS = { 'image/webp' => 'webp', 'image/jpeg' => 'jpg', 'image/png' => 'png' }.freeze

  module_function

  # Stores image bytes under a new name and returns the public URL.
  def upload(bytes)
    raise Error, 'Файл порожній' if bytes.empty?
    raise Error, 'Файл завеликий' if bytes.bytesize > MAX_BYTES

    type = image_type(bytes) or raise Error, 'Підтримуються лише WebP, JPEG і PNG'
    put("#{SecureRandom.uuid}.#{EXTENSIONS[type]}", bytes, type)
  end

  def put(key, bytes, type)
    uri = URI("#{ENV.fetch('AWS_ENDPOINT_URL_S3')}/#{ENV.fetch('BUCKET_NAME')}/#{key}")
    headers = { 'content-type' => type, 'cache-control' => CACHE }
    signature = signer.sign_request(http_method: 'PUT', url: uri.to_s, headers: headers, body: bytes)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 5, read_timeout: 30) do |http|
      http.put(uri.path, bytes, headers.merge(signature.headers))
    end
    raise Error, "Сховище відповіло #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    "#{base_url}/#{key}"
  end

  # IMAGE_BASE_URL is the custom domain; the bucket's own address works without it.
  def base_url
    ENV.fetch('IMAGE_BASE_URL') { "https://#{ENV.fetch('BUCKET_NAME')}.t3.tigrisfiles.io" }
  end

  # Detected from content: the type sent by the browser is not trusted.
  def image_type(bytes)
    head = bytes.byteslice(0, 12).b
    return 'image/jpeg' if head.start_with?("\xFF\xD8\xFF".b)
    return 'image/png' if head.start_with?("\x89PNG\r\n\x1A\n".b)

    'image/webp' if head.start_with?('RIFF'.b) && head.end_with?('WEBP'.b)
  end

  def signer
    Aws::Sigv4::Signer.new(service: 's3', region: ENV.fetch('AWS_REGION', 'auto'), uri_escape_path: false,
                           access_key_id: ENV.fetch('AWS_ACCESS_KEY_ID'),
                           secret_access_key: ENV.fetch('AWS_SECRET_ACCESS_KEY'))
  end
end
