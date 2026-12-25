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
  LANG_CODES = MongoDB::LANG_CODES
  LANG_NAMES = LANG_CODES.zip(%w(англійська українська російська)).to_h
  TEAM_SLUGS = %w(/team /команда /наша-команда)
  ENGINEER_SLUGS = %w(/engineer /інженер /инженер)
  HOME_SLUGS = %w(/ /головна /главная)
end

config_file 'translations.yml'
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

  # Menu articles of one language, grouped by parentId (nil = top level).
  def nav_tree(lang)
    DB[:articles].find({ lang: LANG_CODES[lang] }, projection: { body: 0 })
                 .sort(_id: 1).to_a.group_by { |article| article[:parentId] }
  end

  def erb_with_locals(template, lang, locals = {})
    erb template, locals: { nav: nav_tree(lang),
                            lang: lang,
                            locale: settings.langs[lang] }.merge(locals)
  end

  # Flattens an engineer document to the fields of one language.
  def engineer_in(doc, lang)
    translation = doc[:translations][LANG_CODES[lang]]
    { image: doc[:image], birthday: doc[:birthday], name: translation[:name], slug: translation[:slug],
      specialty: translation[:specialty], resume: translation[:resume], description: translation[:description] }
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

HOME_SLUGS.each_with_index do |slug, lang|
  get slug do
    erb_with_locals :home, lang, sliders: DB[:sliders].find.sort(order: 1, _id: 1).to_a, title: settings.langs[lang][:main], nav_high: slug
  end
end

TEAM_SLUGS.each_with_index do |slug, lang|
  code = LANG_CODES[lang]

  get slug do
    erb_with_locals :team, lang, specialties: DB[:specialties].find.sort(_id: 1), slug: slug, title: settings.langs[lang][:header], nav_high: 'team'
  end

  get "#{slug}/:specialty" do
    specialty = DB[:specialties].find("slug.#{code}" => params[:specialty]).first
    redirect escape_path(slug) unless specialty
    engineers = DB[:engineers].find(specialtyId: specialty[:_id], "translations.#{code}" => { '$exists' => true })
                              .sort(order: 1, _id: 1).map { |doc| engineer_in(doc, lang) }
    erb_with_locals :specialty, lang, specialty: specialty,
                                      engineers: engineers,
                                      slug: ENGINEER_SLUGS[lang],
                                      title: specialty[:name][code],
                                      nav_high: 'team'
  end
end

ENGINEER_SLUGS.each_with_index do |slug, lang|
  get "#{slug}/:engineer" do
    doc = DB[:engineers].find("translations.#{LANG_CODES[lang]}.slug" => params[:engineer]).first
    redirect escape_path(TEAM_SLUGS[lang]) unless doc
    engineer = engineer_in(doc, lang)
    erb_with_locals :engineer, lang, engineer: engineer, slug: slug, title: engineer[:name], nav_high: 'team'
  end
end

get '/:slug' do
  article = DB[:articles].find(slug: params[:slug]).first
  if article
    erb_with_locals :article, LANG_CODES.index(article[:lang]), article: article, title: article[:title], nav_high: params[:slug]
  else
    redirect '/'
  end
end
