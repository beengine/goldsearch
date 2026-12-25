# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Goldsearch is a multilingual (English, Ukrainian, Russian) Sinatra + MongoDB web application for a geological consulting company. It showcases team members, specialties, and articles about mineral resources (gold, oil & gas, water, salts). The application features a password-protected admin panel for content management.

## Architecture

### Application Structure

The application consists of three main components:

- **app.rb**: Main application logic with public-facing routes. Defines multilingual slug constants (`HOME_SLUGS`, `TEAM_SLUGS`, `ENGINEER_SLUGS`) that map to language indices (0=English, 1=Ukrainian, 2=Russian). Routes are dynamically generated for each language.
- **lib/mongo_db.rb**: MongoDB connection, `LANG_CODES` (`en`, `ua`, `ru`) and index definitions.
- **admin.rb**: Admin panel namespace (`/admin`) for managing content (articles, engineers, specialties, sliders). Loaded by app.rb via `require './admin'`.
- **config.ru**: Rack configuration that sets up Rack::SassC middleware for SCSS compilation and runs the Sinatra application.

### Database Schema

MongoDB via the official `mongo` driver (full schema: `MONGODB_MIGRATION_SCHEMA.md`). `DB` is a `Mongo::Database`.

- **articles**: one document per language version: `lang` (`en`/`ua`/`ru`), `slug` (unique), `title`, `body`, `parentId`
- **sliders**: `text.{en,ua,ru}`, `images` (array of CDN URLs), `order`
- **specialties**: `image`, `name.{en,ua,ru}`, `slug.{en,ua,ru}`
- **engineers**: `specialtyId`, `image`, `birthday` (year), `order`, `translations.{en,ua,ru}` = `{name, slug, specialty, resume, description}`

Documents are `BSON::Document`, which accepts symbol keys (`doc[:slug]`). Ids are `BSON::ObjectId`; admin forms pass them as strings and `oid()` converts them back.

### Multi-language Implementation

Languages are represented by integer indices throughout the codebase:
- 0 = English (анлійська)
- 1 = Ukrainian (українська)
- 2 = Russian (російська)

The `translations.yml` file contains localized strings accessed via `settings.langs[lang]` in helpers; `locale[:code]` gives the document language key (`en`/`ua`/`ru`). Each language has its own URL slugs (e.g., `/team`, `/команда`, `/наша-команда`).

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
- `lib/add_db.rb`, `lib/add_order_*.rb`: old PostgreSQL scripts, kept until the production cutover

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

Routes use `each_with_index` to generate language-specific URLs:

```ruby
TEAM_SLUGS.each_with_index do |slug, lang|
  get slug do
    # lang index (0, 1, 2) corresponds to language
  end
end
```

### Database Queries

- Navigation menu: `nav_tree(lang)` groups the language's articles by `parentId` (`nav[nil]` = top level), without `body`
- Engineer listings: `engineer_in(doc, lang)` flattens an engineer and one translation for the views
- Admin panel: `save(collection, id, attrs)` inserts or `$set`-updates

### Admin Panel Patterns

Admin forms follow a consistent pattern:
1. GET route loads the document by `oid(params[:id])` or an empty hash
2. POST route builds a whitelisted attribute hash (`article_attrs`, `specialty_attrs`, ...), which raises `ValidationError` for missing fields
3. `save` inserts when there is no id, otherwise updates
4. `ValidationError` and `Mongo::Error` (e.g. duplicate slug) are shown in the form
5. Engineer translations are saved into `translations.<code>` of the engineer document

### Static Assets

- SCSS files in `public/scss/` compiled to `public/style.css` automatically
- Images stored in `public/images/` and on Uploadcare CDN
- Admin styles in `public/admin.css`
- Sitemap at `public/sitemap.xml`

## Configuration Files

- **fly.toml**: Fly.io deployment configuration (primary region: yyz, 512MB memory)
- **translations.yml**: Localized strings for UI elements, headers, and SEO descriptions
- **Gemfile**: Dependencies (Sinatra, mongo, Sass compilation, Thin server; `pg`/`sequel` only for the migration script)
