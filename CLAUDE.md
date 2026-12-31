# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Goldsearch is a multilingual (English, Ukrainian, Russian, Spanish, French, Portuguese) Sinatra + MongoDB web application for a geological consulting company. It showcases team members, specialties, and articles about mineral resources (gold, oil & gas, water, salts). The application features a password-protected admin panel for content management.

## Architecture

### Application Structure

The application consists of three main components:

- **app.rb**: Main application logic with public-facing routes. Routes are generated for each language in `translations.yml`.
- **lib/seo.rb**: page descriptions, the picture for shared links and JSON-LD. Texts must not contain `<h1>` (the page has its own): the admin panel saves it as `<h2>`. Routes pass `description:`, `image:` and `json_ld:` to the layout.
- **lib/mongo_db.rb**: MongoDB connection, `LANG_CODES` (read from `translations.yml`) and index definitions.
- **admin_upload.rb**, **lib/image_store.rb**: image upload from the admin panel to the Tigris bucket.
- **admin.rb**: Admin panel namespace (`/admin`) for managing content (articles, engineers, specialties, sliders), see Admin Panel Patterns. Loaded by app.rb via `require './admin'`.
- **config.ru**: Rack configuration that runs the Sinatra application.

### Database Schema

MongoDB via the official `mongo` driver (full schema: `MONGODB_MIGRATION_SCHEMA.md`). `DB` is a `Mongo::Database`.

Every document has common fields plus `translations.<code>`; a missing key means there is no translation and the document is hidden in that language.

- **articles**: `parentId` (null = top level), `order`, translations `{title, slug, body}`
- **sliders**: `images` (array of URLs), `order`, translations `{text}`
- **specialties**: `image`, `order`, translations `{name, slug}`
- **engineers**: `specialtyId`, `image`, `birthday` (year), `order`, translations `{name, slug, specialty, resume, description}`

Translations of articles also have `seo` (`description`, `image`), which the admin panel fills on save (`SEO.meta`); a page computes it if the field is missing. After changing those rules, or an article outside the admin panel, remove the field in all languages (list every code from `translations.yml`): `db.articles.updateMany({}, {$unset: {"translations.en.seo": "", "translations.uk.seo": "", "translations.ru.seo": "", "translations.es.seo": "", "translations.fr.seo": "", "translations.pt.seo": ""}})`.

Descriptions of people use only the name, the specialty and the general site description: profile texts begin with phone numbers and personal details.

Documents are `BSON::Document`, which accepts symbol keys (`doc[:slug]`). Ids are `BSON::ObjectId`; admin forms pass them as strings and `oid()` converts them back.

### Multi-language Implementation

`translations.yml` lists the languages (`en`, `uk`, `ru`, `es`, `fr`, `pt`) and their UI strings. `code` is the URL prefix, the key of `translations` in the documents and the `hreflang` value. Routes and views use the position in that list as the `lang` index (0 = English, 1 = Ukrainian, 2 = Russian, 3 = Spanish, 4 = French, 5 = Portuguese).

#### Adding a language

1. Append an entry to the end of `translations.yml` (example at the top of the file).
2. Create its indexes: `bundle exec ruby -r./lib/mongo_db -e 'MongoDB.ensure_indexes(MongoDB.connect(uri: ENV.fetch("MONGODB_URI"), database: ENV.fetch("MONGODB_DB")))'`
3. Fill in the translations in the admin panel.

### View Helpers

- **erb_with_locals**: Standard helper that injects navigation data (`nav`), language index (`lang`), and locale strings (`locale`) into every template
- **page_path**, **static_paths**, **document_paths**: addresses of pages, see Route Patterns
- **human_age**: Calculates age from birth year and applies correct Slavic plural forms
- **highlight?**: Returns CSS classes for active navigation items

### Authentication

Simple session-based authentication in admin namespace. Password is stored in `PASSWORD` constant (from env var in production, hardcoded 'r' in development). The `authenticate` helper redirects to `/admin/login` if `session[:login]` is not set.

## Development Commands

### Setup

```bash
bundle install                    # Install Ruby dependencies
```

### Database

```bash
docker run -d --name goldsearch-mongo -p 127.0.0.1:27018:27017 mongo:7   # local MongoDB
```

Environment:
- `MONGODB_URI`: required in production; development defaults to `mongodb://localhost:27017`
- `MONGODB_DB`: database name; defaults to `goldsearch_dev` (development) and `goldsearch` (production)
- `SITE_URL`: domain for canonical, `hreflang` and the sitemap
- `SESSION_SECRET`: signs the admin session; must be the same on all machines in production
- Image upload settings: see `lib/image_store.rb`

### Running Locally

```bash
MONGODB_URI=mongodb://localhost:27018 rackup   # Start server (default port 9292)
rackup -p 3000                   # Start on specific port
```

In development the Sinatra reloader picks up code changes.

Styles are not compiled automatically. After editing `public/scss/style.scss` run this and commit the result:

```bash
npx sass --style=compressed public/scss/style.scss public/style.css
```

### Deployment

Application is configured for Fly.io deployment:
- Dockerized using multi-stage build (see Dockerfile)
- Runs on port 8080 in production
- Ruby 4.0 (`.ruby-version` for local work, `RUBY_VERSION` in the Dockerfile for production)

```bash
fly deploy                       # Deploy to Fly.io
```

## Key Implementation Details

### Route Patterns

Every language has the same routes: `/:lang`, `/:lang/team`, `/:lang/team/:slug`, `/:lang/engineer/:slug`, `/:lang/:slug` (articles, defined last). An unknown address is a real 404 (`views/not_found.erb`).

- Build links with `page_path(lang, *parts)`, which also encodes them.
- Pass `paths:` to `erb_with_locals` (`static_paths` or `document_paths`). The layout uses it for canonical, `hreflang` and the language switcher.
- `/` redirects (302) to the language picked in the switcher (`lang` cookie), else to the browser language, else to English. Other pages never redirect by language; they show a bar offering the browser language (`hint_lang`). The cookies are set by `public/lang.js`.
- `/sitemap.xml` is generated from the database. The domain comes from `SITE_URL` (default `https://www.gold-search.com`).
- Addresses from before the prefixes (`/команда`, `/salt`) are redirected with 301 by `lib/legacy_redirects.yml`. Keep that file: other sites may link to the old addresses.

### Database Queries

- Navigation menu: `nav_tree(lang)` groups the articles translated into the language by `parentId` (`nav[nil]` = top level), without `body`
- `translated(lang)` is the filter for documents that have the translation; `localize(doc, lang)` flattens a document and one translation for the views
- Admin panel: `save(doc, translations)` inserts or `$set`-updates

### Admin Panel Patterns

All four sections (`articles`, `team`, `specialties`, `home`) share the same routes and views. They are described by `SECTIONS` in `admin.rb`: collection, labels and translated fields.

- `/admin/:section` lists documents (`list.erb`, `row.erb`); `/admin/:section/new` and `/admin/:section/:id` show one form with a tab per language (`form.erb`). Behaviour is in `public/admin.js`.
- `common_attrs` builds the fields shared by all languages, `submitted_translations` the translated ones. Both take only known fields.
- The page sends only the languages that were changed, and `save` updates only those. Keep this: the text editor reformats the HTML of every text it opens.
- The text editor is TinyMCE (GPL, no key) from the jsDelivr CDN. Its version is `TINYMCE_URL` in `admin.rb`, its settings are in `startEditors` in `public/admin.js`.
- A language sent with every field empty is removed. A document must keep at least one language.
- `ValidationError` and `Mongo::Error` (e.g. duplicate slug) are shown in the form, on the tab with the problem.
- `POST /admin/:section/order` receives all ids of the section in their new order; new documents go last.
- `delete_obstacle` refuses to delete an article with nested articles or a specialty with people.
- ERB does not escape values: use `h` in the admin views.

### Static Assets

- SCSS files in `public/scss/` are compiled to `public/style.css` by hand, see Running Locally
- Images stored in `public/images/` and in the Tigris bucket (`https://img.gold-search.com`)
- Admin styles in `public/admin.css`

## Configuration Files

- **fly.toml**: Fly.io deployment configuration (primary region: yyz, 512MB memory)
- **translations.yml**: Localized strings for UI elements, headers, and SEO descriptions
- **Gemfile**: Dependencies (Sinatra, mongo, Puma server)
