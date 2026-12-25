# Prints SQL that replaces Uploadcare URLs with bucket URLs, in one transaction that rolls back if a count is off.
# Usage: ruby lib/photos/replace_urls.rb MANIFEST BASE_URL [LOST_UUID=REPLACEMENT_UUID ...] > replace.sql
require 'json'

COLUMNS = { 'articles' => %w[body], 'engineer_translations' => %w[desc], 'engineers' => %w[image],
            'specialties' => %w[image], 'sliders' => %w[image_1 image_2 image_3 image_4 image_5] }.freeze

entries = JSON.parse(File.read(ARGV.fetch(0)))
base = ARGV.fetch(1).chomp('/')
abort 'BASE_URL must start with https://' unless base.start_with?('https://')
replacements = ARGV.drop(2).to_h { |pair| pair.split('=') }
files = entries.select { |e| e['status'] == 'ok' }.to_h { |e| [e['uuid'], File.basename(e['file'])] }

pairs = entries.filter_map do |e|
  file = files[e['uuid']] || files[replacements[e['uuid']]]
  [e['url'], "#{base}/#{file}"] if file
end
kept = entries.size - pairs.size
warn "#{pairs.size} URLs to replace, #{kept} left on Uploadcare"

quote = ->(text) { "'#{text.gsub("'", "''")}'" }
count = COLUMNS.flat_map { |table, columns| columns.map { |c| %(SELECT "#{c}" AS t FROM #{table}) } }.join(' UNION ALL ')

puts '\set ON_ERROR_STOP on', 'BEGIN;'
puts 'CREATE TEMP TABLE photo_urls (old text, new text) ON COMMIT DROP;'
puts "INSERT INTO photo_urls VALUES\n#{pairs.map { |pair| "(#{pair.map(&quote).join(', ')})" }.join(",\n")};"
puts 'DO $$', 'DECLARE r record; n int;', 'BEGIN', '  FOR r IN SELECT * FROM photo_urls LOOP'
COLUMNS.each do |table, columns|
  columns.each do |c|
    puts %(    UPDATE #{table} SET "#{c}" = replace("#{c}", r.old, r.new) WHERE strpos("#{c}", r.old) > 0;)
  end
end
puts '  END LOOP;'
puts "  SELECT count(*) INTO n FROM (#{count}) x, regexp_matches(x.t, 'ucarecdn\\.com', 'g');"
puts "  IF n <> #{kept} THEN RAISE EXCEPTION 'expected #{kept} Uploadcare URLs left, found %', n; END IF;"
puts "  SELECT count(*) INTO n FROM (#{count}) x, regexp_matches(x.t, #{quote.call(base.gsub('.', '\.'))}, 'g');"
puts "  IF n <> #{pairs.size} THEN RAISE EXCEPTION 'expected #{pairs.size} new URLs, found %', n; END IF;"
puts 'END $$;', 'COMMIT;'
