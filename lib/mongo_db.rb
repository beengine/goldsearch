require 'mongo'

Mongo::Logger.logger.level = Logger::WARN

# Shared MongoDB setup for the app and the migration script.
module MongoDB
  # Language index (0, 1, 2) used in routes maps to these codes in documents.
  LANG_CODES = %w[en ua ru].freeze

  def self.connect(uri:, database:)
    Mongo::Client.new(uri, database: database).database
  end

  # Idempotent: safe to run on every deploy or migration.
  def self.ensure_indexes(db)
    LANG_CODES.each do |code|
      db[:specialties].indexes.create_one({ "slug.#{code}" => 1 }, unique: true)
      db[:specialties].indexes.create_one({ "name.#{code}" => 1 }, unique: true)
      db[:engineers].indexes.create_one({ "translations.#{code}.slug" => 1 })
    end
    db[:articles].indexes.create_one({ slug: 1 }, unique: true)
    db[:articles].indexes.create_one({ lang: 1, parentId: 1 })
    db[:engineers].indexes.create_one({ specialtyId: 1, order: 1 })
    db[:sliders].indexes.create_one({ order: 1 })
  end
end
