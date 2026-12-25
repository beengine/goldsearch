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
require_relative 'mongo_db'

COLLECTIONS = %i[specialties articles engineers sliders].freeze

pg = Sequel.connect(ENV.fetch('DATABASE_URL', 'postgres://localhost/gold_dev'))
mongo = MongoDB.connect(uri: ENV.fetch('MONGODB_URI'), database: ENV.fetch('MONGODB_DB'))
code = ->(lang) { MongoDB::LANG_CODES.fetch(lang) }
blank = ->(value) { value.nil? || value.to_s.strip.empty? }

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
specialties = pg[:specialties].order(:id).map do |s|
  specialty_ids[s[:id]] = BSON::ObjectId.new
  {
    _id: specialty_ids[s[:id]],
    image: s[:image],
    name: { en: s[:name_en], ua: s[:name_ua], ru: s[:name_ru] },
    slug: { en: s[:slug_en], ua: s[:slug_ua], ru: s[:slug_ru] }
  }
end
mongo[:specialties].insert_many(specialties) if specialties.any?

# 2. articles: one document per language version, as in PostgreSQL.
# ObjectIds are generated in PostgreSQL id order, so sorting by _id keeps the menu order.
article_rows = pg[:articles].order(:id).all
article_ids = article_rows.to_h { |a| [a[:id], BSON::ObjectId.new] }
articles = article_rows.map do |a|
  parent = a[:parent_id] && article_ids[a[:parent_id]]
  warn "articles##{a[:id]}: parent #{a[:parent_id]} not found, moved to top level" if a[:parent_id] && !parent
  { _id: article_ids[a[:id]], lang: code.(a[:lang]), slug: a[:slug], title: a[:title], body: a[:body], parentId: parent }
end
mongo[:articles].insert_many(articles) if articles.any?

# 3. engineers with embedded translations
translations = pg[:engineer_translations].order(:id).all.group_by { |t| t[:engineer_id] }
engineers = pg[:engineers].order(:id).map do |e|
  specialty_id = specialty_ids[e[:specialty_id]]
  warn "engineers##{e[:id]}: specialty #{e[:specialty_id]} not found" unless specialty_id
  langs = translations.fetch(e[:id], []).to_h do |t|
    [code.(t[:lang]), { name: t[:name], slug: t[:slug], specialty: t[:specialty], resume: t[:resume], description: t[:desc] }]
  end
  { _id: BSON::ObjectId.new, specialtyId: specialty_id, image: e[:image], birthday: e[:birthday], order: e[:order] || 0, translations: langs }
end
mongo[:engineers].insert_many(engineers) if engineers.any?

# 4. sliders
sliders = pg[:sliders].order(:id).map do |s|
  {
    _id: BSON::ObjectId.new,
    text: { en: s[:text_en], ua: s[:text_ua], ru: s[:text_ru] },
    images: (1..5).map { |i| s[:"image_#{i}"] }.reject(&blank),
    order: s[:order] || 0
  }
end
mongo[:sliders].insert_many(sliders) if sliders.any?

# Validation
expected = {
  specialties: pg[:specialties].count,
  articles: pg[:articles].count,
  engineers: pg[:engineers].count,
  sliders: pg[:sliders].count
}
problems = []
expected.each do |collection, count|
  actual = mongo[collection].count_documents({})
  puts format('%-12s postgres=%-3d mongo=%-3d', collection, count, actual)
  problems << "#{collection}: expected #{count}, got #{actual}" unless actual == count
end
translation_count = mongo[:engineers].find.sum { |e| e[:translations].size }
puts format('%-12s postgres=%-3d mongo=%-3d', 'translations', pg[:engineer_translations].count, translation_count)
problems << 'engineer translations count mismatch' unless translation_count == pg[:engineer_translations].count
problems << 'engineer with missing specialty' if mongo[:engineers].count_documents(specialtyId: nil) > 0

if problems.any?
  abort "Migration finished with problems:\n  #{problems.join("\n  ")}"
else
  puts "OK: migrated into #{mongo.name}"
end
