# Raised for a form that cannot be saved. `lang` is the language tab with the problem, if any.
class ValidationError < StandardError
  attr_reader :lang

  def initialize(message, lang = nil)
    super(message)
    @lang = lang
  end
end

# /:lang/team and /:lang/engineer/... are other pages.
RESERVED_ARTICLE_SLUGS = %w[team engineer].freeze

# Languages in the order of the admin panel's tabs: Ukrainian first.
ADMIN_LANGS = (LANG_CODES & ['uk']) + (LANG_CODES - ['uk'])
NATIVE_NAMES = settings.langs.to_h { |locale| [locale[:code], locale[:native_name]] }.freeze

# Text editor of the :html fields. To update it, change the versions here.
TINYMCE_URL = 'https://cdn.jsdelivr.net/npm/tinymce@8.12.0'
TINYMCE_LANGUAGE_URL = 'https://cdn.jsdelivr.net/npm/tinymce-i18n@26.12.21/langs8/uk.js'

# Sections of the admin panel; the key is the address (/admin/team).
# fields: translated fields in form order, the first one names the document in lists.
#   type is :line, :slug, :text (several lines) or :html (editor).
# path: parts of the public address before the slug, nil if documents have no page of their own.
SECTIONS = {
  'articles' => {
    collection: :articles, menu: 'Статті', new: 'Нова стаття', path: [],
    delete: 'Стаття зникне із сайту всіма мовами.',
    fields: { title: { label: 'Заголовок', type: :line, required: true },
              slug: { label: 'Адреса сторінки', type: :slug, required: true },
              body: { label: 'Текст', type: :html } }
  },
  'team' => {
    collection: :engineers, menu: 'Команда', new: 'Додати людину', path: ['engineer'],
    delete: 'Сторінка людини зникне із сайту всіма мовами.',
    fields: { name: { label: "Ім'я", type: :line, required: true },
              slug: { label: 'Адреса сторінки', type: :slug, required: true },
              specialty: { label: 'Спеціальність', type: :line, required: true },
              resume: { label: 'Резюме', type: :text, required: true },
              description: { label: 'Детальний опис', type: :html } }
  },
  'specialties' => {
    collection: :specialties, menu: 'Спеціальності', new: 'Нова спеціальність', path: ['team'],
    delete: 'Спеціальність зникне із сайту всіма мовами.',
    fields: { name: { label: 'Назва', type: :line, required: true },
              slug: { label: 'Адреса сторінки', type: :slug, required: true } }
  },
  'home' => {
    collection: :sliders, menu: 'Головна', new: 'Новий блок', path: nil,
    delete: 'Блок зникне з головної сторінки всіма мовами.',
    fields: { text: { label: 'Текст', type: :text, required: true } }
  }
}.freeze

helpers do
  def h(value)
    ERB::Util.html_escape(value)
  end

  def oid(value)
    BSON::ObjectId.from_string(value.to_s)
  rescue BSON::Error::InvalidObjectId
    nil
  end

  def authenticate
    redirect '/admin/login' unless session[:login]
  end

  def section
    SECTIONS[params[:section]] || halt(404, 'Сторінку не знайдено')
  end

  def collection
    DB[section[:collection]]
  end

  def find_document
    collection.find(_id: oid(params[:id])).first || halt(404, 'Документ не знайдено')
  end

  # Documents in site order, without the long texts.
  def list(name)
    long = SECTIONS.values.find { |s| s[:collection] == name }[:fields].select { |_, field| field[:type] == :html }.keys
    hidden = LANG_CODES.product(long).to_h { |code, field| ["translations.#{code}.#{field}", 0] }
    DB[name].find({}, projection: hidden).sort(order: 1, _id: 1).to_a
  end

  # Name of a document in the admin panel: Ukrainian, or any other language.
  def label(doc, field = section[:fields].keys.first)
    translations = doc[:translations].to_h
    text = (translations['uk'] || translations.values.first || {})[field].to_s.strip
    text.empty? ? 'Без назви' : text
  end

  def shorten(text, length)
    text.length > length ? "#{text.slice(0, length).sub(/\s+\S*\z/, '')}…" : text
  end

  # Address of the document's page on the site, or nil if it is not translated into the language.
  def public_path(doc, code)
    saved = doc[:_id] && doc.dig(:translations, code)
    return unless saved

    lang = LANG_CODES.index(code)
    section[:path] ? page_path(lang, *section[:path], saved[:slug]) : page_path(lang)
  end

  def next_order
    (collection.find.sort(order: -1).limit(1).first&.[](:order) || -1) + 1
  end

  # Fields shared by all languages.
  def common_attrs(doc)
    case section[:collection]
    when :articles then { parentId: article_parent(doc) }
    when :specialties then { image: required_image }
    when :sliders
      images = Array(params[:images]).map(&:strip).reject(&:empty?)
      raise ValidationError, 'Додайте хоча б одне фото' if images.empty?

      { images: images }
    when :engineers
      specialty = DB[:specialties].find(_id: oid(params[:specialtyId])).first
      raise ValidationError, 'Виберіть спеціальність' unless specialty
      raise ValidationError, 'Вкажіть рік народження' unless params[:birthday].to_s.match?(/\A\s*(19|20)\d\d\s*\z/)

      { image: params[:image].to_s.strip, specialtyId: specialty[:_id], birthday: params[:birthday].to_i }
    end
  end

  def required_image
    image = params[:image].to_s.strip
    raise ValidationError, 'Додайте фото' if image.empty?

    image
  end

  # The menu has two levels.
  def article_parent(doc)
    return if params[:parentId].to_s.empty?

    parent = DB[:articles].find(_id: oid(params[:parentId]), parentId: nil).first
    raise ValidationError, 'Такого розділу меню немає' unless parent
    raise ValidationError, 'Стаття не може бути вкладена сама в себе' if parent[:_id] == doc[:_id]
    if doc[:_id] && DB[:articles].find(parentId: doc[:_id]).first
      raise ValidationError, 'Стаття має вкладені статті, тому лишається в головному меню'
    end

    parent[:_id]
  end

  # Translations sent by the form: the page sends only the languages that were changed.
  # A language with every field empty becomes nil, which removes the translation.
  def submitted_translations
    form = params[:translations].is_a?(Hash) ? params[:translations] : {}
    (ADMIN_LANGS & form.keys).to_h do |code|
      fields = section[:fields].to_h do |key, field|
        value = form[code][key].to_s
        [key, field[:type] == :html ? SEO.demote_headings(value) : value.strip]
      end
      [code, fields.values.all? { |value| value.strip.empty? } ? nil : fields]
    end
  end

  def validate_translations!(translations)
    translations.compact.each do |code, fields|
      missing = section[:fields].select { |key, field| field[:required] && fields[key].empty? }.values
      if missing.any?
        raise ValidationError.new("#{NATIVE_NAMES[code]}: заповніть «#{missing.map { |field| field[:label] }.join('», «')}»", code)
      end
      if section[:collection] == :articles && RESERVED_ARTICLE_SLUGS.include?(fields[:slug])
        raise ValidationError.new("Адреса «#{fields[:slug]}» зарезервована", code)
      end
      raise ValidationError.new('Адреса не може містити «/»', code) if fields[:slug].to_s.include?('/')
    end
  end

  # Articles keep what their pages need from the long text, see SEO.meta.
  def with_seo(translations)
    return translations unless section[:collection] == :articles

    translations.transform_values { |fields| fields && fields.merge('seo' => SEO.meta(fields)) }
  end

  # Inserts a new document (no _id) or updates only the changed parts. Returns the id.
  def save(doc, translations)
    attrs = common_attrs(doc)
    validate_translations!(translations)
    translations = with_seo(translations)
    left = doc[:translations].to_h.merge(translations).compact
    raise ValidationError, 'Заповніть хоча б одну мову' if left.empty?
    return collection.insert_one(attrs.merge(order: next_order, translations: left)).inserted_id unless doc[:_id]

    removed, changed = translations.partition { |_, fields| fields.nil? }.map(&:to_h)
    update = { '$set' => attrs.merge(changed.transform_keys { |code| "translations.#{code}" }) }
    update['$unset'] = removed.to_h { |code, _| ["translations.#{code}", ''] } if removed.any?
    collection.update_one({ _id: doc[:_id] }, update)
    doc[:_id]
  end

  # [message, language tab]
  def error_details(error)
    return [error.message, error.lang] if error.is_a?(ValidationError)

    if error.is_a?(Mongo::Error::OperationFailure) && error.code == 11000
      code = error.message[/translations\.(\w+)\./, 1]
      return ["#{NATIVE_NAMES[code]}: така адреса або назва вже є", code]
    end
    logger.error "Admin save failed: #{error.class}: #{error.message}"
    ['Не вдалося зберегти: база даних недоступна. Спробуйте ще раз', nil]
  end

  # Why the document cannot be deleted, or nil.
  def delete_obstacle(doc)
    case section[:collection]
    when :articles
      'Спершу перенесіть або видаліть вкладені статті.' if DB[:articles].find(parentId: doc[:_id]).first
    when :specialties
      'Спершу перенесіть людей з цієї спеціальності до іншої.' if DB[:engineers].find(specialtyId: doc[:_id]).first
    end
  end

  # changed: languages whose fields differ from the database (after a failed save).
  def show_form(doc, lang: nil, error: nil, changed: [])
    lang = [lang, 'uk'].find { |code| LANG_CODES.include?(code) } || LANG_CODES.first
    erb :form, locals: { doc: doc, lang: lang, error: error, changed: changed,
                         obstacle: doc[:_id] && delete_obstacle(doc) }
  end
end

namespace '/admin' do
  set :views, settings.root + '/views/admin'
  before do
    headers 'Cache-Control' => 'no-store'
    authenticate unless request.path_info == '/admin/login'
  end

  get '/?' do
    redirect '/admin/articles'
  end

  get '/login' do
    redirect '/admin' if session[:login]
    erb :login, locals: { error: nil }
  end

  post '/login' do
    if params[:password] == PASSWORD
      session[:login] = true
      redirect '/admin'
    end
    erb :login, locals: { error: 'Неправильний пароль' }
  end

  get '/logout' do
    session[:login] = false
    redirect '/'
  end

  get '/:section' do
    erb :list, locals: { docs: list(section[:collection]) }
  end

  # Body: {"ids": [...]}, all documents of the section in their new order.
  post '/:section/order' do
    content_type :json
    ids = begin
      Array(JSON.parse(request.body.read)['ids']).map { |id| oid(id) }
    rescue JSON::ParserError, TypeError, NoMethodError
      halt 400, { error: 'Неправильний запит' }.to_json
    end
    unless ids.sort_by(&:to_s) == collection.find({}, projection: { _id: 1 }).map { |doc| doc[:_id] }.sort_by(&:to_s)
      halt 409, { error: 'Список змінився, оновіть сторінку' }.to_json
    end
    collection.bulk_write(ids.each_with_index.map do |id, order|
      { update_one: { filter: { _id: id }, update: { '$set' => { order: order } } } }
    end)
    { ok: true }.to_json
  end

  get '/:section/new' do
    section
    show_form(BSON::Document.new(translations: {}), lang: params[:lang])
  end

  get '/:section/:id' do
    show_form(find_document, lang: params[:lang])
  end

  post '/:section/:id' do
    doc = params[:id] == 'new' ? BSON::Document.new(translations: {}) : find_document
    translations = submitted_translations
    begin
      id = save(doc, translations)
      session[:notice] = 'Збережено'
      redirect "/admin/#{params[:section]}/#{id}?lang=#{ADMIN_LANGS.include?(params[:lang]) ? params[:lang] : 'uk'}"
    rescue ValidationError, Mongo::Error => e
      message, lang = error_details(e)
      form = params.slice('image', 'birthday', 'images').merge('specialtyId' => oid(params[:specialtyId]), 'parentId' => oid(params[:parentId]))
      filled = doc.merge(form).merge(translations: doc[:translations].to_h.merge(translations.transform_values { |fields| fields || {} }))
      status 422
      show_form(filled, lang: lang || params[:lang], error: message, changed: translations.keys)
    end
  end

  post '/:section/:id/delete' do
    doc = find_document
    if (obstacle = delete_obstacle(doc))
      session[:notice] = obstacle
      redirect "/admin/#{params[:section]}/#{doc[:_id]}"
    end
    collection.delete_one(_id: doc[:_id])
    session[:notice] = "Видалено: #{shorten(label(doc), 60)}"
    redirect "/admin/#{params[:section]}"
  end
end
