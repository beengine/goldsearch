# План: перенесення фото з Uploadcare у Tigris

## Чому

Ліміт Uploadcare вичерпано: CDN віддає `403 Transformations are not allowed for this project`.
На 2026-12-25 не працюють 82 з 89 URL фото на сайті. Перевірені оригінали (`https://ucarecdn.com/<uuid>/`) ще доступні.

## Рішення

- Трансформації статичні, тож застосовуємо їх один раз і зберігаємо готові файли.
- Сховище: Tigris (S3 API), адреса `https://img.gold-search.com/<uuid>.webp`.
- URL спершу замінюємо в production Postgres, щоб сайт запрацював до переходу на MongoDB.

## Етап A: підготовка (production лише читаємо)

- [x] 1. Зібрати всі URL Uploadcare з production Postgres: `specialties.image`, `engineers.image`,
  `sliders.image_1..5`, `articles.body`, `engineer_translations.desc`.
  Перевірити й інші текстові колонки.
- [x] 2. Завантажити оригінали в `~/self/goldsearch-photos/originals/` (поза git). Записати розмір і SHA-256.
- [x] 3. Обробити в `~/self/goldsearch-photos/processed/`: поворот за EXIF, обрізка за координатами з URL,
  зменшення без збільшення, WebP. Ширина: слайдер і картки до 800 px, статті до 1600 px.
- [x] 4. `manifest.json`: старий URL → uuid, місце використання, crop, файл, розміри, статус.
- [x] 5. Сторінка перегляду `~/self/goldsearch-photos/preview.html`: результат і оригінал поруч.

  Підсумок: 89 URL (89 uuid), готові 88. Не завантажився один: `99315114-dafd-4189-adf8-8baed82f8fb1`
  (404, `articles.body` id 9, «солі»). Імовірна заміна: `45a7b836-50a4-479d-823d-a56cd4b35fef`
  (та сама стаття англійською, той самий розмір 700x220); вирішує власник до кроку 10.
  Скрипти: `lib/photos/extract_urls.sql`, `download.py`, `process.py`.

- [x] **Перевірка: власник переглядає обрізані фото.**

Порядок далі: **B → D → C**. Старий віджет Uploadcare, імовірно, спробує перезалити фото з новою адресою,
тому новий завантажувач має вийти раніше, ніж зміняться URL.

## Етап B: сховище

- [x] 6. Публічний bucket `goldsearch-images`; ключі додані в secrets застосунку `goldsearch`.
- [x] 8. Залито 88 фото (`lib/photos/upload.rb`), публічні копії збігаються з локальними за SHA-256.
- [x] 7. Власник додає в GoDaddy CNAME `img` → `goldsearch-images.t3.tigrisbucket.io`. Потім:
  `fly storage update goldsearch-images --custom-domain img.gold-search.com`
  і `fly secrets set IMAGE_BASE_URL=https://img.gold-search.com -a goldsearch`.

## Етап D: адмінка

- [x] 12. Новий завантажувач: `public/image_upload/` (обрізка в браузері, кнопка CKEditor),
  `admin_upload.rb`, `lib/image_store.rb`. Перевірено локально на копії production.
- [x] 13. Віджет і ключ Uploadcare прибрано з коду. Акаунт не видаляти ще місяць.
- [x] 14. Задеплоїти (потрібен дозвіл власника).
- [ ] 15. Перенести завантажувач у гілку `mongodb-migration`.

## Етап C: заміна URL (потрібен дозвіл власника)

- [x] 9. Свіжий дамп production Postgres.
- [x] 10. `lib/photos/replace_urls.rb` генерує SQL однією транзакцією; перевірено на локальній копії.
  Втрачене фото: `99315114-...=45a7b836-...`, якщо власник погодить заміну.
- [x] 11. Обійти всі сторінки із sitemap: жодного `ucarecdn.com`, жодного битого фото.

Підсумок 2026-12-25: замінено 89 URL, 75 адрес сайту і 88 фото віддають 200, `ucarecdn.com` на сайті немає.
Замість втраченого `99315114-...` стоїть `45a7b836-...` (рішення власника).

## Відкат

Дамп до заміни: `~/self/goldsearch-photos/db/gold_search_prod-before-replace.dump`.
Попередній образ: `registry.fly.io/goldsearch:deployment-01J5G11A84R9PBX3TPDJDGRTVJ`.


Відновити старі URL з дампа. Поки ліміт Uploadcare діє, старі URL із трансформаціями не працюватимуть.
