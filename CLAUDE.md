# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Goldsearch is a multilingual (English, Ukrainian, Russian) Sinatra + MongoDB web application for a geological consulting company. It showcases team members, specialties, and articles about mineral resources (gold, oil & gas, water, salts). The application features a password-protected admin panel for content management.

## Architecture

### Application Structure

The application consists of three main components:

- **app.rb**: Main application logic with public-facing routes. Routes are generated for each language in `translations.yml`.
- **lib/mongo_db.rb**: MongoDB connection, `LANG_CODES` (read from `translations.yml`) and index definitions.
- **admin_upload.rb**, **lib/image_store.rb**: image upload from the admin panel to the Tigris bucket.
- **admin.rb**: Admin panel namespace (`/admin`) for managing content (articles, engineers, specialties, sliders). Loaded by app.rb via `require './admin'`.
- **config.ru**: Rack configuration that sets up Rack::SassC middleware for SCSS compilation and runs the Sinatra application.

### Database Schema

MongoDB via the official `mongo` driver (full schema: `MONGODB_MIGRATION_SCHEMA.md`). `DB` is a `Mongo::Database`.

Every document has common fields plus `translations.<code>`; a missing key means there is no translation and the document is hidden in that language.

- **articles**: `parentId` (null = top level), `order`, translations `{title, slug, body}`
- **sliders**: `images` (array of URLs), `order`, translations `{text}`
- **specialties**: `image`, `order`, translations `{name, slug}`
- **engineers**: `specialtyId`, `image`, `birthday` (year), `order`, translations `{name, slug, specialty, resume, description}`

Documents are `BSON::Document`, which accepts symbol keys (`doc[:slug]`). Ids are `BSON::ObjectId`; admin forms pass them as strings and `oid()` converts them back.

### Multi-language Implementation

`translations.yml` lists the languages: UI strings, the document key (`code`) and the URLs (`home_link`, `team_link`, `engineer_link`, `article_prefix`). Routes and views use the position in that list as the `lang` index (0 = English, 1 = Ukrainian, 2 = Russian).

These three languages keep their original URLs without a prefix (`/team`, `/команда`, `/наша-команда`, articles at `/:slug`). New languages use a prefix (`/pl/team`, `/pl/:slug`).

#### Adding a language

1. Append an entry to the end of `translations.yml` (example at the top of the file).
2. Create its indexes: `bundle exec ruby -r./lib/mongo_db -e 'MongoDB.ensure_indexes(MongoDB.connect(uri: ENV.fetch("MONGODB_URI"), database: ENV.fetch("MONGODB_DB")))'`
3. Fill in the translations in the admin panel.

### View Helpers

- **erb_with_locals**: Standard helper that injects navigation data (`nav`), language index (`lang`), and locale strings (`locale`) into every template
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
MONGODB_URI=mongodb://localhost:27018 MONGODB_DB=goldsearch_dev \
  bundle exec ruby lib/migrate_pg_to_mongo.rb [--drop]    # copy data from PostgreSQL (DATABASE_URL, default gold_dev)
```

Environment:
- `MONGODB_URI`: required in production; development defaults to `mongodb://localhost:27017`
- `MONGODB_DB`: database name; defaults to `goldsearch_dev` (development) and `goldsearch` (production)
- Image upload settings: see `lib/image_store.rb`

### Running Locally

```bash
MONGODB_URI=mongodb://localhost:27018 rackup   # Start server (default port 9292)
rackup -p 3000                   # Start on specific port
```

Development environment enables:
- Sinatra reloader for auto-reloading changes
- SCSS compilation via Rack::SassC middleware with source maps

### Deployment

Application is configured for Fly.io deployment:
- Dockerized using multi-stage build (see Dockerfile)
- Runs on port 8080 in production
- Ruby 3.3.0 (specified in .ruby-version and Dockerfile)

```bash
fly deploy                       # Deploy to Fly.io
```

## Key Implementation Details

### Route Patterns

Routes are generated in a loop over `settings.langs`. Article routes are defined last, one per `article_prefix`, because `/:slug` would also match the other pages. Languages that share a prefix share one route, and the slug decides the language.

### Database Queries

- Navigation menu: `nav_tree(lang)` groups the articles translated into the language by `parentId` (`nav[nil]` = top level), without `body`
- `translated(lang)` is the filter for documents that have the translation; `localize(doc, lang)` flattens a document and one translation for the views
- Admin panel: `save(collection, id, attrs)` inserts or `$set`-updates

### Admin Panel Patterns

Admin forms follow a consistent pattern:
1. GET route loads the document by `oid(params[:id])` or an empty hash
2. POST route builds a whitelisted attribute hash (`article_attrs`, `specialty_attrs`, ...), which raises `ValidationError` for missing fields
3. `save` inserts when there is no id, otherwise updates
4. `ValidationError` and `Mongo::Error` (e.g. duplicate slug) are shown in the form
5. Articles and engineers have a separate form per translation; specialties and sliders edit all languages in one form, where an empty language is left out

### Static Assets

- SCSS files in `public/scss/` compiled to `public/style.css` automatically
- Images stored in `public/images/` and in the Tigris bucket (`https://img.gold-search.com`)
- Admin styles in `public/admin.css`
- Sitemap at `public/sitemap.xml`

## Configuration Files

- **fly.toml**: Fly.io deployment configuration (primary region: yyz, 512MB memory)
- **translations.yml**: Localized strings for UI elements, headers, and SEO descriptions
- **Gemfile**: Dependencies (Sinatra, mongo, Sass compilation, Thin server; `pg`/`sequel` only for the migration script)
