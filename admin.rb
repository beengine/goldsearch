class ValidationError < StandardError; end

helpers do
  def oid(value)
    BSON::ObjectId.from_string(value.to_s)
  rescue BSON::Error::InvalidObjectId
    nil
  end

  def blank?(value)
    value.nil? || value.to_s.empty?
  end

  # Builds `translations` from a form that shows all languages at once.
  # A language with every field empty is left out; a partly filled one is an error.
  def translations_attrs(form, labels)
    translations = LANG_CODES.to_h { |code| [code, labels.to_h { |key, _| [key, form.dig(:translations, code, key).to_s.strip] }] }
                             .reject { |_, fields| fields.values.all?(&:empty?) }
    raise ValidationError, 'Заповніть хоча б одну мову' if translations.empty?

    translations.each do |code, fields|
      require_present!(fields, labels.transform_values { |label| "#{label} (#{LANG_NAMES[code]})" })
    end
  end

  # Fields of the Ukrainian translation, or of any other one, to label a document in the admin panel.
  def label_translation(doc)
    translations = doc[:translations].to_h
    translations['ua'] || translations.values.first || {}
  end

  def next_order(collection)
    (DB[collection].find.sort(order: -1).limit(1).first&.[](:order) || -1) + 1
  end

  def save_translation(collection, id, code, attrs)
    DB[collection].update_one({ _id: id }, { '$set' => { "translations.#{code}" => attrs } })
  end

  def require_present!(attrs, labels)
    missing = labels.reject { |key, _| present_value?(attrs[key]) }.values
    raise ValidationError, "Заповніть: #{missing.join(', ')}" if missing.any?
  end

  def present_value?(value)
    case value
    when Array then value.any?
    else !blank?(value)
    end
  end

  # Inserts when id is empty or invalid, otherwise updates. Returns the document id.
  def save(collection, id, attrs)
    if (object_id = oid(id))
      DB[collection].update_one({ _id: object_id }, { '$set' => attrs })
      object_id
    else
      DB[collection].insert_one(attrs).inserted_id
    end
  end

  def article_attrs(form, id)
    attrs = { parentId: oid(form[:parentId]), order: form[:order].to_i }
    if attrs[:parentId]
      raise ValidationError, 'Стаття не може бути вкладена сама в себе' if attrs[:parentId] == id
      raise ValidationError, 'Стаття має вкладені статті, тому лишається в головному меню' if id && DB[:articles].find(parentId: id).any?
    end
    attrs
  end

  def article_translation_attrs(form, article, code)
    attrs = { title: form[:title].to_s.strip, slug: form[:slug].to_s.strip, body: form[:body].to_s }
    require_present!(attrs, title: 'заголовок', slug: 'адреса')
    raise ValidationError, "Адреса «#{attrs[:slug]}» вже зайнята" if article_slug_taken?(attrs[:slug], article, code)
    attrs
  end

  # Languages with the same article_prefix share the URL space, and a unique index covers only one language.
  def article_slug_taken?(slug, article, code)
    prefix = settings.langs[LANG_CODES.index(code)][:article_prefix].to_s
    codes = settings.langs.select { |locale| locale[:article_prefix].to_s == prefix }.map { |locale| locale[:code] }
    return true if (codes - [code]).any? { |other| article.dig(:translations, other, :slug) == slug }

    DB[:articles].find(_id: { '$ne' => article[:_id] }, '$or' => codes.map { |c| { "translations.#{c}.slug" => slug } }).any?
  end

  def specialty_attrs(form)
    attrs = { image: form[:image].to_s.strip, order: form[:order].to_i }
    require_present!(attrs, image: 'зображення')
    attrs.merge(translations: translations_attrs(form, slug: 'адреса', name: 'назва'))
  end

  def engineer_attrs(form)
    attrs = { image: form[:image].to_s.strip, specialtyId: oid(form[:specialtyId]),
              birthday: form[:birthday].to_s.strip, order: form[:order].to_i }
    require_present!(attrs, specialtyId: 'спеціальність', birthday: 'рік народження')
    attrs.merge(birthday: attrs[:birthday].to_i)
  end

  def engineer_translation_attrs(form)
    attrs = %i[name slug specialty resume description].to_h { |key| [key, form[key].to_s] }
    attrs.merge!(name: attrs[:name].strip, slug: attrs[:slug].strip)
    require_present!(attrs, name: "ім'я", slug: 'адреса', specialty: 'спеціальність', resume: 'резюме')
    attrs
  end

  def slider_attrs(form)
    attrs = { images: Array(form[:images]).map(&:strip).reject(&:empty?), order: form[:order].to_i }
    require_present!(attrs, images: 'зображення')
    attrs.merge(translations: translations_attrs(form, text: 'текст'))
  end

  def authenticate
    redirect '/admin/login' unless session[:login]
  end
end

namespace '/admin' do
  set :views, settings.root + '/views/admin'
  before  { authenticate unless request.path_info == '/admin/login' }

  get '/?' do
    erb :home, locals: { articles: DB[:articles].find({}, projection: LANG_CODES.to_h { |c| ["translations.#{c}.body", 0] }).sort(order: 1, _id: 1).to_a,
                         engineers: DB[:engineers].find.sort(order: 1, _id: 1),
                         specialties: DB[:specialties].find.sort(order: 1, _id: 1),
                         sliders: DB[:sliders].find.sort(order: 1, _id: 1) }
  end

  get '/login' do
    redirect '/admin' if session[:login]
    erb :login
  end

  post '/login' do
    session[:login] = true if params[:password] == PASSWORD
    redirect '/admin'
  end

  get '/logout' do
    session[:login] = false
    redirect '/'
  end

  get '/article' do
    article = DB[:articles].find(_id: oid(params[:id])).first || { order: next_order(:articles) }
    erb :article, locals: { article: article, error: nil, parents: DB[:articles].find(parentId: nil).sort(order: 1, _id: 1) }
  end

  post '/article' do
    begin
      id = oid(params[:id])
      attrs = article_attrs(params[:article], id)
      attrs[:translations] = {} unless id
      redirect "/admin/article?id=#{save(:articles, id, attrs)}"
    rescue ValidationError, Mongo::Error => e
      existing = DB[:articles].find(_id: id).first || {}
      erb :article, locals: { error: e,
                              article: params[:article].merge(_id: existing[:_id], translations: existing[:translations]),
                              parents: DB[:articles].find(parentId: nil).sort(order: 1, _id: 1) }
    end
  end

  get '/article_translation' do
    article = DB[:articles].find(_id: oid(params[:article_id])).first
    halt 404, 'Статтю не знайдено' unless article && LANG_CODES.include?(params[:lang])
    erb :article_translation, locals: { article: article, lang: params[:lang], error: nil,
                                        translation: article.dig(:translations, params[:lang]) || {} }
  end

  post '/article_translation' do
    article = DB[:articles].find(_id: oid(params[:article_id])).first
    halt 404, 'Статтю не знайдено' unless article && LANG_CODES.include?(params[:lang])
    begin
      save_translation(:articles, article[:_id], params[:lang],
                       article_translation_attrs(params[:article_translation], article, params[:lang]))
      redirect "/admin/article?id=#{article[:_id]}"
    rescue ValidationError, Mongo::Error => e
      erb :article_translation, locals: { article: article, lang: params[:lang], error: e,
                                          translation: params[:article_translation] }
    end
  end

  get '/specialty' do
    erb :specialty, locals: { specialty: DB[:specialties].find(_id: oid(params[:id])).first || { order: next_order(:specialties) }, error: nil }
  end

  post '/specialty' do
    begin
      save(:specialties, params[:id], specialty_attrs(params[:specialty]))
      redirect '/admin'
    rescue ValidationError, Mongo::Error => e
      erb :specialty, locals: { error: e, specialty: params[:specialty].merge(_id: params[:id]) }
    end
  end

  get '/engineer' do
    erb :engineer, locals: { engineer: DB[:engineers].find(_id: oid(params[:id])).first || {},
                             error: nil,
                             specialties: DB[:specialties].find.sort(order: 1, _id: 1) }
  end

  post '/engineer' do
    begin
      attrs = engineer_attrs(params[:engineer])
      attrs[:translations] = {} unless oid(params[:id])
      id = save(:engineers, params[:id], attrs)
      redirect "/admin/engineer?id=#{id}"
    rescue ValidationError, Mongo::Error => e
      existing = DB[:engineers].find(_id: oid(params[:id])).first || {}
      erb :engineer, locals: { error: e,
                               engineer: params[:engineer].merge(_id: existing[:_id], translations: existing[:translations]),
                               specialties: DB[:specialties].find.sort(order: 1, _id: 1) }
    end
  end

  get '/engineer_translation' do
    engineer = DB[:engineers].find(_id: oid(params[:engineer_id])).first
    halt 404, 'Інженера не знайдено' unless engineer && LANG_CODES.include?(params[:lang])
    erb :engineer_translation, locals: { engineer: engineer, lang: params[:lang], error: nil,
                                         translation: engineer[:translations]&.[](params[:lang]) || {} }
  end

  post '/engineer_translation' do
    engineer = DB[:engineers].find(_id: oid(params[:engineer_id])).first
    halt 404, 'Інженера не знайдено' unless engineer && LANG_CODES.include?(params[:lang])
    begin
      save_translation(:engineers, engineer[:_id], params[:lang], engineer_translation_attrs(params[:engineer_translation]))
      redirect "/admin/engineer?id=#{engineer[:_id]}"
    rescue ValidationError, Mongo::Error => e
      erb :engineer_translation, locals: { engineer: engineer, lang: params[:lang], error: e,
                                           translation: params[:engineer_translation] }
    end
  end

  get '/slider' do
    erb :slider, locals: { slider: DB[:sliders].find(_id: oid(params[:id])).first || {}, error: nil }
  end

  post '/slider' do
    begin
      save(:sliders, params[:id], slider_attrs(params[:slider]))
      redirect "/admin"
    rescue ValidationError, Mongo::Error => e
      erb :slider, locals: { error: e, slider: params[:slider].merge(_id: params[:id]) }
    end
  end
end
