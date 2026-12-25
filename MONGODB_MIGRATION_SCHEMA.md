# MongoDB schema

Every collection has the same shape: common fields plus `translations.<code>` with the text of one
language. A missing key means there is no translation, and the document is not shown in that language.
Language codes come from `translations.yml`.

```javascript
// specialties
{ _id, image, order, translations: { ua: { name, slug } } }

// engineers
{ _id, specialtyId, image, birthday, order,
  translations: { ua: { name, slug, specialty, resume, description } } }

// articles; parentId: null = top-level menu item
{ _id, parentId, order, translations: { ua: { title, slug, body } } }

// sliders; at least one image
{ _id, images: [url], order, translations: { ua: { text } } }
```

## Indexes

Defined in `lib/mongo_db.rb`, for every language:

- `translations.<code>.slug`: unique, partial (`specialties`, `engineers`, `articles`)
- `translations.<code>.name`: unique, partial (`specialties`)

Partial means that documents without the translation are not indexed, so they do not collide.
There is also `engineers {specialtyId, order}`.

A unique index works within one language only. English, Ukrainian and Russian articles share the
`/:slug` URLs, so the admin panel also checks the slug against the other languages with the same
`article_prefix`.

## Migration from PostgreSQL

`lib/migrate_pg_to_mongo.rb` copies the data, creates the indexes and checks the counts.

- PostgreSQL has a separate `articles` row per language and no link between them. `ARTICLE_GROUPS`
  in the script matches the 24 rows into 9 articles by hand. The script stops before writing anything
  if an article is not listed, or if the versions of an article have different parents.
- Spaces around slugs are removed. This changes one URL: `технології-збагачення-солей` had a trailing
  space, so the menu link to it did not work.

## Remaining steps

1. Run the migration against the MongoDB that production will use.
2. `fly secrets set MONGODB_URI=... MONGODB_DB=goldsearch`, then deploy.
3. After the cutover, remove `pg` and `sequel` from the Gemfile, the migration script and the Fly Postgres app.
