require 'mongo'
require 'yaml'

Mongo::Logger.logger.level = Logger::WARN

# Shared MongoDB setup for the app and the migration script.
module MongoDB
  # Codes of all site languages, e.g. ["en", "uk", "ru"]. They are the keys of `translations`
  # in every document; the position in the list is the `lang` index used in routes and views.
  LANG_CODES = YAML.load_file(File.expand_path('../translations.yml', __dir__))
                   .fetch('langs').map { |locale| locale.fetch('code') }.freeze

  # Translation fields that must be unique within a language.
  UNIQUE_FIELDS = { articles: %w[slug], specialties: %w[slug name], engineers: %w[slug] }.freeze

  def self.connect(uri:, database:)
    Mongo::Client.new(uri, database: database).database
  end

  # Idempotent. Run it after adding a language.
  # The unique indexes are partial, so documents without a translation do not collide.
  def self.ensure_indexes(db)
    LANG_CODES.each do |code|
      UNIQUE_FIELDS.each do |collection, fields|
        fields.each do |field|
          path = "translations.#{code}.#{field}"
          db[collection].indexes.create_one({ path => 1 }, unique: true,
                                                           partial_filter_expression: { path => { '$exists' => true } })
        end
      end
    end
    db[:engineers].indexes.create_one({ specialtyId: 1, order: 1 })
  end
end
