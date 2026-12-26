# Copies all data from PostgreSQL into MongoDB (schema: MONGODB_MIGRATION_SCHEMA.md).
#
# Usage:
#   DATABASE_URL=postgres://localhost/gold_dev \
#   MONGODB_URI=mongodb://localhost:27017 MONGODB_DB=goldsearch_dev \
#   bundle exec ruby lib/migrate_pg_to_mongo.rb [--drop]
#
# Refuses to run if the target collections already hold data, unless --drop is
# given, in which case they are dropped and rebuilt from PostgreSQL.

require 'sequel'
require 'yaml'
require_relative 'mongo_db'

COLLECTIONS = %i[specialties articles engineers sliders].freeze
# PostgreSQL `lang` values 0, 1, 2.
PG_LANGS = %w[en uk ru].freeze
# Suffixes of the PostgreSQL language columns (name_ua) => document language keys.
PG_COLUMNS = { en: 'en', ua: 'uk', ru: 'ru' }.freeze
# Slugs that needed a suffix only because all languages shared the /:slug addresses.
RENAMED_SLUGS = { 'золото-ru' => 'золото' }.freeze

# Addresses of the PostgreSQL version, by `lang`.
OLD_HOMES = %w[/ /головна /главная].freeze
OLD_TEAMS = %w[/team /команда /наша-команда].freeze
OLD_ENGINEERS = %w[/engineer /інженер /инженер].freeze
LEGACY_REDIRECTS_FILE = File.expand_path('legacy_redirects.yml', __dir__)

# PostgreSQL has one articles row per language and nothing that links them, so the versions of
# an article are matched here by hand: [en id, ua id, ru id], nil = no such translation.
# The list order is the menu order.
ARTICLE_GROUPS = [
  [7, 1, 4],       # Gold prospecting
  [61, 2, 5],      #   Ore gold
  [nil, 3, 6],     #   Placer gold
  [22, 9, 8],      # Salt
  [21, 13, 19],    #   Technology
  [60, nil, nil],  #   Salt karst
  [64, 62, 63],    #   Concentration technologies
  [25, 11, 10],    # Water
  [26, 17, 12]     # Oil and gas
].freeze

pg = Sequel.connect(ENV.fetch('DATABASE_URL', 'postgres://localhost/gold_dev'))
mongo = MongoDB.connect(uri: ENV.fetch('MONGODB_URI'), database: ENV.fetch('MONGODB_DB'))
code = ->(lang) { PG_LANGS.fetch(lang) }
new_slug = ->(slug) { RENAMED_SLUGS.fetch(slug.strip, slug.strip) }
blank = ->(value) { value.nil? || value.to_s.strip.empty? }

# Check the article groups before touching MongoDB.
article_rows = pg[:articles].all.to_h { |a| [a[:id], a] }
group_of = ARTICLE_GROUPS.each_with_index.flat_map { |ids, i| ids.compact.map { |id| [id, i] } }.to_h
article_problems = []
unlisted = article_rows.keys - group_of.keys
article_problems << "not in ARTICLE_GROUPS: #{unlisted.map { |id| "#{id} (#{article_rows[id][:title]})" }.join(', ')}" if unlisted.any?
missing = group_of.keys - article_rows.keys
article_problems << "in ARTICLE_GROUPS but not in PostgreSQL: #{missing.join(', ')}" if missing.any?
article_parents = ARTICLE_GROUPS.map do |ids|
  rows = ids.map { |id| article_rows[id] }
  rows.each_with_index do |row, lang|
    article_problems << "article #{row[:id]} has lang #{row[:lang]}, expected #{lang}" if row && row[:lang] != lang
  end
  parents = rows.compact.map { |row| row[:parent_id] && group_of[row[:parent_id]] }.uniq
  article_problems << "articles #{ids.compact.join(', ')} have different parents" if parents.size > 1
  parents.first
end
abort "Articles do not match ARTICLE_GROUPS:\n  #{article_problems.join("\n  ")}" if article_problems.any?

non_empty = COLLECTIONS.select { |c| mongo[c].count_documents({}) > 0 }
if non_empty.any?
  abort "Target database #{mongo.name} already has data in: #{non_empty.join(', ')}. " \
        'Re-run with --drop to replace it.' unless ARGV.include?('--drop')
  COLLECTIONS.each { |c| mongo[c].drop }
  puts "Dropped #{COLLECTIONS.join(', ')} in #{mongo.name}"
end
MongoDB.ensure_indexes(mongo)

# 1. specialties
specialty_ids = {}
specialties = pg[:specialties].order(:id).each_with_index.map do |s, i|
  specialty_ids[s[:id]] = BSON::ObjectId.new
  {
    _id: specialty_ids[s[:id]],
    image: s[:image],
    order: i,
    translations: PG_COLUMNS.to_h { |c, key| [key, { name: s[:"name_#{c}"], slug: s[:"slug_#{c}"].strip }] }
  }
end
mongo[:specialties].insert_many(specialties) if specialties.any?

# 2. articles: one document per article with embedded translations.
article_ids = ARTICLE_GROUPS.map { BSON::ObjectId.new }
articles = ARTICLE_GROUPS.each_with_index.map do |ids, i|
  langs = ids.compact.to_h do |id|
    a = article_rows[id]
    [code.(a[:lang]), { title: a[:title], slug: new_slug.(a[:slug]), body: a[:body] }]
  end
  { _id: article_ids[i], parentId: article_parents[i] && article_ids[article_parents[i]], order: i, translations: langs }
end
mongo[:articles].insert_many(articles) if articles.any?

# 3. engineers with embedded translations
translations = pg[:engineer_translations].order(:id).all.group_by { |t| t[:engineer_id] }
engineers = pg[:engineers].order(:id).map do |e|
  specialty_id = specialty_ids[e[:specialty_id]]
  warn "engineers##{e[:id]}: specialty #{e[:specialty_id]} not found" unless specialty_id
  langs = translations.fetch(e[:id], []).to_h do |t|
    [code.(t[:lang]), { name: t[:name], slug: t[:slug].strip, specialty: t[:specialty], resume: t[:resume], description: t[:desc] }]
  end
  { _id: BSON::ObjectId.new, specialtyId: specialty_id, image: e[:image], birthday: e[:birthday], order: e[:order] || 0, translations: langs }
end
mongo[:engineers].insert_many(engineers) if engineers.any?

# 4. sliders
sliders = pg[:sliders].order(:id).map do |s|
  {
    _id: BSON::ObjectId.new,
    images: (1..5).map { |i| s[:"image_#{i}"] }.reject(&blank),
    order: s[:order] || 0,
    translations: PG_COLUMNS.to_h { |c, key| [key, { text: s[:"text_#{c}"] }] }
  }
end
mongo[:sliders].insert_many(sliders) if sliders.any?

# Validation
expected = {
  specialties: pg[:specialties].count,
  articles: ARTICLE_GROUPS.size,
  engineers: pg[:engineers].count,
  sliders: pg[:sliders].count
}
problems = []
expected.each do |collection, count|
  actual = mongo[collection].count_documents({})
  puts format('%-12s expected=%-3d mongo=%-3d', collection, count, actual)
  problems << "#{collection}: expected #{count}, got #{actual}" unless actual == count
end
{ articles: :articles, engineers: :engineer_translations }.each do |collection, table|
  rows = pg[table].count
  actual = mongo[collection].find.sum { |doc| doc[:translations].size }
  puts format('%-12s postgres rows=%-3d mongo translations=%-3d', collection, rows, actual)
  problems << "#{collection}: expected #{rows} translations, got #{actual}" unless actual == rows
end
problems << 'engineer with missing specialty' if mongo[:engineers].count_documents(specialtyId: nil) > 0

# Old address => new address, used by app.rb for permanent redirects.
redirects = {}
PG_LANGS.each_with_index do |key, lang|
  # "/" is not listed: app.rb sends it to the visitor's language.
  redirects[OLD_HOMES[lang]] = "/#{key}" unless OLD_HOMES[lang] == '/'
  redirects[OLD_TEAMS[lang]] = "/#{key}/team"
end
pg[:specialties].order(:id).each do |s|
  PG_COLUMNS.each_with_index do |(column, key), lang|
    slug = s[:"slug_#{column}"].strip
    redirects["#{OLD_TEAMS[lang]}/#{slug}"] = "/#{key}/team/#{slug}"
  end
end
pg[:engineer_translations].order(:id).each do |t|
  redirects["#{OLD_ENGINEERS[t[:lang]]}/#{t[:slug].strip}"] = "/#{code.(t[:lang])}/engineer/#{t[:slug].strip}"
end
pg[:articles].order(:id).each do |a|
  redirects["/#{a[:slug].strip}"] = "/#{code.(a[:lang])}/#{new_slug.(a[:slug])}"
end
expected_redirects = 5 + pg[:specialties].count * 3 + pg[:engineer_translations].count + pg[:articles].count
problems << "expected #{expected_redirects} redirects, got #{redirects.size}" unless redirects.size == expected_redirects

if problems.any?
  abort "Migration finished with problems:\n  #{problems.join("\n  ")}"
else
  File.write(LEGACY_REDIRECTS_FILE, "# Generated by lib/migrate_pg_to_mongo.rb. Commit it before the deploy.\n#{redirects.to_yaml(line_width: -1)}")
  puts "#{redirects.size} redirects written to #{LEGACY_REDIRECTS_FILE}"
  puts "OK: migrated into #{mongo.name}"
end
