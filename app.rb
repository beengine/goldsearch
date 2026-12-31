require 'sinatra'
require 'sinatra/reloader' if development?
require 'sinatra/namespace'
require 'sinatra/config_file'
require 'digest'
require 'erb'
require 'json'
require_relative 'lib/mongo_db'
require_relative 'lib/seo'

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
SITE_URL = ENV.fetch('SITE_URL', 'https://www.gold-search.com')
# Addresses used before the /:lang/ prefixes => current ones.
LEGACY_REDIRECTS = YAML.load_file(File.expand_path('lib/legacy_redirects.yml', __dir__)).freeze
enable :sessions
# The same key on every machine; without it each process makes its own and logs out users of the others.
set :session_secret, ENV['SESSION_SECRET'] if ENV['SESSION_SECRET']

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

  # The language the visitor picked in the switcher, or nil.
  def chosen_lang
    LANG_CODES.index(request.cookies['lang'])
  end

  # The first site language in the browser's Accept-Language list, or nil.
  def browser_lang
    Rack::Utils.q_values(request.env['HTTP_ACCEPT_LANGUAGE'])
               .select { |_, quality| quality.positive? }
               .sort_by.with_index { |(_, quality), i| [-quality, i] }
               .each do |tag, _|
      lang = LANG_CODES.index(tag.to_s.downcase[/\A[a-z]+/])
      return lang if lang
    end
    nil
  end

  # Language to offer on a page opened in another one. Nothing is offered after the visitor
  # has picked a language or closed the bar, or if the page has no such translation.
  def hint_lang(lang, paths)
    return if chosen_lang || request.cookies['lang_hint'] == 'off'

    offered = browser_lang
    offered if offered != lang && paths[offered]
  end

  # "/" picks the language itself, so it is the default version of the home page.
  def default_path(paths)
    paths == static_paths ? '/' : paths[0]
  end

  # paths: language index => address of the same page in that language, for canonical, hreflang
  # and the language switcher.
  def erb_with_locals(template, lang, locals = {})
    headers 'Vary' => 'Accept-Language, Cookie'
    erb template, locals: { nav: nav_tree(lang),
                            lang: lang,
                            locale: settings.langs[lang],
                            paths: {},
                            description: settings.langs[lang][:description] }.merge(locals)
  end

  # page_path(1, 'team', 'геологи') => "/uk/team/%D0%B3..."
  def page_path(lang, *parts)
    '/' + [LANG_CODES[lang], *parts].map { |part| ERB::Util.url_encode(part) }.join('/')
  end

  # Addresses of a page that exists in every language.
  def static_paths(*parts)
    LANG_CODES.each_index.to_h { |lang| [lang, page_path(lang, *parts)] }
  end

  # Addresses of a document's page, only for the languages it is translated into.
  def document_paths(doc, *parts)
    LANG_CODES.each_index.select { |lang| doc[:translations][LANG_CODES[lang]] }
              .to_h { |lang| [lang, page_path(lang, *parts, doc[:translations][LANG_CODES[lang]][:slug])] }
  end

  # Address of a file in public/ that changes with its content, so browsers never use an old copy.
  def asset_path(name)
    "/#{name}?v=#{Digest::MD5.file(File.join(settings.public_folder, name)).hexdigest[0, 8]}"
  end

  def highlight?(x, y)
    return unless x == y

    'pt-3 border-t-4'
  end
end

require './admin'
require './admin_upload'

before do
  path = Rack::Utils.unescape_path(request.path_info).force_encoding(Encoding::UTF_8)
  if path.valid_encoding? && (target = LEGACY_REDIRECTS[path.strip.chomp('/')])
    target = target.split('/', -1).map { |part| ERB::Util.url_encode(part) }.join('/')
    target += "?#{request.query_string}" unless request.query_string.empty?
    redirect target, 301
  end

  # "/en/team/" => "/en/team". Only under a language prefix, so the target stays on this site.
  if request.path_info =~ %r{\A/(?:#{LANG_CODES.join('|')})(?:/[^/]+)*/\z}
    target = request.path_info.chomp('/')
    target += "?#{request.query_string}" unless request.query_string.empty?
    redirect target, 301
  end
end

# Temporary, unlike the legacy redirects: the target depends on the visitor.
get '/' do
  headers 'Vary' => 'Accept-Language, Cookie', 'Cache-Control' => 'no-store'
  redirect page_path(chosen_lang || browser_lang || 0), 302
end

get '/sitemap.xml' do
  content_type :xml
  slugs = LANG_CODES.to_h { |code| ["translations.#{code}.slug", 1] }
  pages = [static_paths, static_paths('team')]
  { specialties: ['team'], engineers: ['engineer'], articles: [] }.each do |collection, parts|
    DB[collection].find({}, projection: slugs).sort(order: 1, _id: 1).each { |doc| pages << document_paths(doc, *parts) }
  end
  erb :sitemap, layout: false, locals: { pages: pages }
end

LANG_CODES.each_with_index do |code, lang|
  locale = settings.langs[lang]

  get "/#{code}" do
    sliders = DB[:sliders].find(translated(lang)).sort(order: 1, _id: 1).map { |doc| localize(doc, lang) }
    erb_with_locals :home, lang, sliders: sliders, title: locale[:main], nav_high: :home, paths: static_paths
  end

  get "/#{code}/team" do
    specialties = DB[:specialties].find(translated(lang)).sort(order: 1, _id: 1).map { |doc| localize(doc, lang) }
    names = specialties.map { |specialty| specialty[:name] }.join(', ')
    erb_with_locals :team, lang, specialties: specialties, title: locale[:header], nav_high: :team, paths: static_paths('team'),
                                 description: SEO.truncate("#{locale[:header]}: #{names}. #{locale[:description]}")
  end

  get "/#{code}/team/:specialty" do
    doc = DB[:specialties].find("translations.#{code}.slug" => params[:specialty]).first
    halt 404 unless doc
    specialty = localize(doc, lang)
    engineers = DB[:engineers].find(translated(lang).merge(specialtyId: doc[:_id]))
                              .sort(order: 1, _id: 1).map { |engineer| localize(engineer, lang) }
    names = engineers.map { |engineer| engineer[:name] }.join(', ')
    erb_with_locals :specialty, lang, specialty: specialty, engineers: engineers, title: specialty[:name],
                                      nav_high: :team, paths: document_paths(doc, 'team'),
                                      description: SEO.truncate("#{specialty[:name]}: #{names}. #{locale[:description]}")
  end

  get "/#{code}/engineer/:engineer" do
    doc = DB[:engineers].find("translations.#{code}.slug" => params[:engineer]).first
    halt 404 unless doc
    engineer = localize(doc, lang)
    paths = document_paths(doc, 'engineer')
    title = "#{engineer[:name]}, #{engineer[:specialty]}"
    # Not from the profile text: it begins with phone numbers and other personal details.
    description = SEO.truncate("#{title}. #{locale[:description]}")
    erb_with_locals :engineer, lang, engineer: engineer, title: title,
                                     nav_high: :team, paths: paths, description: description
  end

  # Last, because it would also match /team.
  get "/#{code}/:slug" do
    doc = DB[:articles].find("translations.#{code}.slug" => params[:slug]).first
    halt 404 unless doc
    article = localize(doc, lang)
    paths = document_paths(doc)
    meta = article[:seo] || SEO.meta(article)
    description = meta['description'] || SEO.truncate("#{article[:title]}. #{locale[:description]}")
    erb_with_locals :article, lang, article: article, title: article[:title],
                                    nav_high: article[:slug], paths: paths, description: description
  end
end

not_found do
  # Admin routes send their own 404 text.
  next response.body if request.path_info.start_with?('/admin')

  lang = LANG_CODES.index(request.path_info.split('/')[1]) || 0
  erb_with_locals :not_found, lang, title: settings.langs[lang][:not_found], nav_high: nil
end
