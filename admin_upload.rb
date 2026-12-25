require 'json'
require_relative 'lib/image_store'

# Receives raw image bytes from public/image_upload/uploader.js, returns {"url": ...} or {"error": ...}.
post '/admin/upload' do
  content_type :json
  halt 401, { error: 'Увійдіть знову' }.to_json unless session[:login]
  halt 413, { error: 'Файл завеликий' }.to_json if request.content_length.to_i > ImageStore::MAX_BYTES

  begin
    { url: ImageStore.upload(request.body.read) }.to_json
  rescue ImageStore::Error => e
    halt 422, { error: e.message }.to_json
  rescue KeyError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
    logger.error "Image upload failed: #{e.class}: #{e.message}"
    halt 502, { error: 'Сховище фото недоступне' }.to_json
  end
end
