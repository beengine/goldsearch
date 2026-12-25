require 'sinatra'
require 'sinatra/reloader' if development?
require 'sinatra/namespace'
require 'sinatra/config_file'
require 'erb'
require 'json'
require_relative 'lib/mongo_db'

configure do
  if development?
    DB = MongoDB.connect(uri: ENV.fetch('MONGODB_URI', 'mongodb://localhost:27017'),
                         database: ENV.fetch('MONGODB_DB', 'goldsearch_dev'))
    PASSWORD = 'r'
  else
    DB = MongoDB.connect(uri: ENV.fetch('MONGODB_URI'), database: ENV.fetch('MONGODB_DB', 'goldsearch'))
    PASSWORD = ENV["PASSWORD"]
  end
end

config_file 'translations.yml'
LANG_CODES = MongoDB::LANG_CODES
LANG_NAMES = settings.langs.to_h { |locale| [locale[:code], locale[:name]] }
enable :sessions

helpers do
  def human_age(birthday, lang)
    age = Time.new.year - birthday
    if age % 10 == 1
      "#{age} #{settings.langs[lang][:year]}"
    elsif (age - 1) % 10 < 4
      "#{age} #{settings.langs[lang][:years]}"
    else
      "#{age} #{settings.langs[lang][:yearss]}"
    end
  end

  def translated(lang)
    { "translations.#{LANG_CODES[lang]}" => { '$exists' => true } }
  end

  # Flattens a document to its common fields plus the fields of one language.
  def localize(doc, lang)
    doc.except('translations').merge(doc[:translations][LANG_CODES[lang]])
  end

  # Menu articles of one language, grouped by parentId (nil = top level).
  def nav_tree(lang)
    fields = %w[title slug].to_h { |field| ["translations.#{LANG_CODES[lang]}.#{field}", 1] }
    DB[:articles].find(translated(lang), projection: { parentId: 1 }.merge(fields))
                 .sort(order: 1, _id: 1).map { |doc| localize(doc, lang) }
                 .group_by { |article| article[:parentId] }
  end

  def erb_with_locals(template, lang, locals = {})
    erb template, locals: { nav: nav_tree(lang),
                            lang: lang,
                            locale: settings.langs[lang] }.merge(locals)
  end

  def escape_path(path)
    path.split('/', -1).map { |part| ERB::Util.url_encode(part) }.join('/')
  end

  def highlight?(x, y)
    return unless x == y

    'pt-3 border-t-4'
  end
end

require './admin'
require './admin_upload'

get '/sitemap.xml' do
  send_file 'public/sitemap.xml'
end

get '/robots.txt' do
  send_file 'public/robots.txt'
end

settings.langs.each_with_index do |locale, lang|
  code = locale[:code]
  team_link = locale[:team_link]

  get locale[:home_link] do
    sliders = DB[:sliders].find(translated(lang)).sort(order: 1, _id: 1).map { |doc| localize(doc, lang) }
    erb_with_locals :home, lang, sliders: sliders, title: locale[:main], nav_high: locale[:home_link]
  end

  get team_link do
    specialties = DB[:specialties].find(translated(lang)).sort(order: 1, _id: 1).map { |doc| localize(doc, lang) }
    erb_with_locals :team, lang, specialties: specialties, slug: team_link, title: locale[:header], nav_high: 'team'
  end

  get "#{team_link}/:specialty" do
    doc = DB[:specialties].find("translations.#{code}.slug" => params[:specialty]).first
    redirect escape_path(team_link) unless doc
    specialty = localize(doc, lang)
    engineers = DB[:engineers].find(translated(lang).merge(specialtyId: doc[:_id]))
                              .sort(order: 1, _id: 1).map { |engineer| localize(engineer, lang) }
    erb_with_locals :specialty, lang, specialty: specialty,
                                      engineers: engineers,
                                      slug: locale[:engineer_link],
                                      title: specialty[:name],
                                      nav_high: 'team'
  end

  get "#{locale[:engineer_link]}/:engineer" do
    doc = DB[:engineers].find("translations.#{code}.slug" => params[:engineer]).first
    redirect escape_path(team_link) unless doc
    engineer = localize(doc, lang)
    erb_with_locals :engineer, lang, engineer: engineer, title: engineer[:name], nav_high: 'team'
  end
end

# Article routes come last: "/:slug" would also match the fixed pages above.
# Languages that share a prefix share the route, so the slug decides the language.
settings.langs.each_index.group_by { |lang| settings.langs[lang][:article_prefix].to_s }.each do |prefix, langs|
  get "#{prefix}/:slug" do
    slug = params[:slug]
    doc = DB[:articles].find('$or' => langs.map { |lang| { "translations.#{LANG_CODES[lang]}.slug" => slug } }).first
    redirect escape_path(settings.langs[langs.first][:home_link]) unless doc
    lang = langs.find { |index| doc.dig(:translations, LANG_CODES[index], :slug) == slug }
    article = localize(doc, lang)
    erb_with_locals :article, lang, article: article, title: article[:title], nav_high: slug
  end
end
