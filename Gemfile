source 'https://rubygems.org'
gem 'sinatra'
gem 'sinatra-contrib'
gem 'mongo'
gem 'sassc'
gem 'rack-sassc'
gem 'thin'
gem 'pry', group: :development

# Only needed by lib/migrate_pg_to_mongo.rb; remove after production cutover.
group :migration do
  gem 'pg', '1.5.5'
  gem 'sequel'
end
