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

  def by_lang(hash)
    LANG_CODES.to_h { |code| [code, hash.to_h[code].to_s.strip] }
  end

  def require_present!(attrs, labels)
    missing = labels.reject { |key, _| present_value?(attrs[key]) }.values
    raise ValidationError, "Заповніть: #{missing.join(', ')}" if missing.any?
  end

  def present_value?(value)
    case value
    when Hash then value.values.none? { |v| blank?(v) }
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

  def article_attrs(form)
    attrs = { lang: form[:lang].to_s, slug: form[:slug].to_s.strip, title: form[:title].to_s.strip,
              body: form[:body].to_s, parentId: oid(form[:parentId]) }
    raise ValidationError, 'Невідома мова' unless LANG_CODES.include?(attrs[:lang])
    require_present!(attrs, slug: 'адреса', title: 'заголовок')
    attrs
  end

  def specialty_attrs(form)
    attrs = { image: form[:image].to_s.strip, slug: by_lang(form[:slug]), name: by_lang(form[:name]) }
    require_present!(attrs, image: 'зображення', slug: 'адреса (всі мови)', name: 'назва (всі мови)')
    attrs
  end

  def engineer_attrs(form)
    attrs = { image: form[:image].to_s.strip, specialtyId: oid(form[:specialtyId]),
              birthday: form[:birthday].to_s.strip, order: form[:order].to_i }
    require_present!(attrs, specialtyId: 'спеціальність', birthday: 'рік народження')
    attrs.merge(birthday: attrs[:birthday].to_i)
  end

  def translation_attrs(form)
    attrs = %i[name slug specialty resume description].to_h { |key| [key, form[key].to_s] }
    attrs.merge!(name: attrs[:name].strip, slug: attrs[:slug].strip)
    require_present!(attrs, name: "ім'я", slug: 'адреса', specialty: 'спеціальність', resume: 'резюме')
    attrs
  end

  def slider_attrs(form)
    attrs = { images: Array(form[:images]).map(&:strip).reject(&:empty?), text: LANG_CODES.to_h { |code| [code, form.dig(:text, code).to_s] }, order: form[:order].to_i }
    require_present!(attrs, images: 'зображення', text: 'текст (всі мови)')
    attrs
  end

  def authenticate
    redirect '/admin/login' unless session[:login]
  end
end

namespace '/admin' do
  set :views, settings.root + '/views/admin'
  before  { authenticate unless request.path_info == '/admin/login' }

  get '/?' do
    erb :home, locals: { articles: DB[:articles].find({}, projection: { body: 0 }).sort(_id: 1).to_a,
                         engineers: DB[:engineers].find.sort(order: 1, _id: 1),
                         specialties: DB[:specialties].find.sort(_id: 1),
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
    article = DB[:articles].find(_id: oid(params[:id])).first
    article = if params[:dup]
                { body: article && article[:body], lang: params[:lang] }
              else
                article || { body: 'Текст сюди', lang: 'ua' }
              end
    erb :article, locals: { article: article, error: nil, articles: DB[:articles].find(parentId: nil).sort(_id: 1) }
  end

  post '/article' do
    begin
      save(:articles, params[:id], article_attrs(params[:article]))
      redirect '/admin'
    rescue ValidationError, Mongo::Error => e
      erb :article, locals: { error: e, article: params[:article].merge(_id: params[:id]),
                              articles: DB[:articles].find(parentId: nil).sort(_id: 1) }
    end
  end

  get '/specialty' do
    erb :specialty, locals: { specialty: DB[:specialties].find(_id: oid(params[:id])).first || {}, error: nil }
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
                             specialties: DB[:specialties].find.sort(_id: 1) }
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
                               specialties: DB[:specialties].find.sort(_id: 1) }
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
      DB[:engineers].update_one({ _id: engineer[:_id] },
                                { '$set' => { "translations.#{params[:lang]}" => translation_attrs(params[:engineer_translation]) } })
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
