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

- [ ] **Перевірка: власник переглядає обрізані фото.**

## Етап B: сховище (потрібен дозвіл власника)

- [ ] 6. Створити публічний bucket (`fly storage create --public`). Команда може змінити secrets застосунку.
- [ ] 7. Власник додає в GoDaddy CNAME `img` → `<bucket>.t3.tigrisbucket.io`; підключити домен до bucket.
- [ ] 8. Залити файли з `Cache-Control: public, max-age=31536000, immutable`; перевірити, що всі віддають 200.

## Етап C: заміна URL (потрібен дозвіл власника)

- [ ] 9. Дамп production Postgres; перевірити, що він відновлюється локально.
- [ ] 10. Замінити URL в одній транзакції за `manifest.json`, спершу dry run на локальній копії.
- [ ] 11. Обійти всі сторінки із sitemap: жодного `ucarecdn.com`, жодного битого фото.

## Етап D: адмінка

- [ ] 12. Замінити віджет Uploadcare у формах інженера, спеціальності, слайдера і в CKEditor:
  файл → обрізка в браузері (16:9 або 3:4) → Sinatra → Tigris.
- [ ] 13. Прибрати скрипти й ключ Uploadcare з `views/admin/layout.erb`. Акаунт не видаляти ще місяць.

До завершення етапу D нові фото через адмінку не додавати.

## Відкат

Відновити старі URL з дампа. Поки ліміт Uploadcare діє, старі URL із трансформаціями не працюватимуть.
