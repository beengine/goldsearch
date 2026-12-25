# Uploads the processed photos to the bucket and checks each public copy against manifest.json. Safe to re-run.
# Usage: ruby lib/photos/upload.rb PHOTOS_DIR   (needs the AWS_* and BUCKET_NAME variables)
require 'json'
require 'digest'
require_relative '../image_store'

dir = ARGV.fetch(0)
jobs = Queue.new
JSON.parse(File.read(File.join(dir, 'manifest.json'))).each { |entry| jobs << entry if entry['status'] == 'ok' }
jobs.close
results = Queue.new

8.times.map do
  Thread.new do
    while (entry = jobs.pop)
      key = File.basename(entry['file'])
      begin
        bytes = File.binread(File.join(dir, entry['file']))
        url = ImageStore.put(key, bytes, ImageStore.image_type(bytes))
        response = Net::HTTP.get_response(URI(url))
        ok = response.code == '200' && Digest::SHA256.hexdigest(response.body) == entry['sha256']
        results << [ok, key, "#{response.code} #{response['content-type']} #{response['cache-control']}"]
      rescue StandardError => e
        results << [false, key, "#{e.class}: #{e.message}"]
      end
    end
  end
end.each(&:join)

results = Array.new(results.size) { results.pop }
failed = results.reject(&:first)
puts "uploaded and verified: #{results.size - failed.size}, failed: #{failed.size}"
puts results.map(&:last).tally
failed.each { |_, key, reason| puts "#{key}: #{reason}" }
exit 1 if failed.any?
