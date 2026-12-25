# MongoDB schema

Every collection has the same shape: common fields plus `translations.<code>` with the text of one
language. A missing key means there is no translation, and the document is not shown in that language.
Language codes come from `translations.yml`.

```javascript
// specialties
{ _id, image, order, translations: { uk: { name, slug } } }

// engineers
{ _id, specialtyId, image, birthday, order,
  translations: { uk: { name, slug, specialty, resume, description } } }

// articles; parentId: null = top-level menu item
{ _id, parentId, order, translations: { uk: { title, slug, body } } }

// sliders; at least one image
{ _id, images: [url], order, translations: { uk: { text } } }
```

## Indexes

Defined in `lib/mongo_db.rb`, for every language:

- `translations.<code>.slug`: unique, partial (`specialties`, `engineers`, `articles`)
- `translations.<code>.name`: unique, partial (`specialties`)

Partial means that documents without the translation are not indexed, so they do not collide.
There is also `engineers {specialtyId, order}`.

Addresses contain the language (`/uk/солі`), so a slug may repeat in different languages.

## Migration from PostgreSQL

`lib/migrate_pg_to_mongo.rb` copies the data, creates the indexes and checks the counts.

- PostgreSQL has a separate `articles` row per language and no link between them. `ARTICLE_GROUPS`
  in the script matches the 24 rows into 9 articles by hand. The script stops before writing anything
  if an article is not listed, or if the versions of an article have different parents.
- PostgreSQL `ua` columns become the `uk` key, the correct language code.
- Spaces around slugs are removed and `золото-ru` becomes `золото`.
- The script writes `lib/legacy_redirects.yml`: every old address and its new one.

## Status

Production has used MongoDB Atlas (free M0 cluster, AWS us-east-1, database `goldsearch`) since 2026-12-25.
The migration script must not be run against it again: PostgreSQL no longer receives edits.

Remaining, once a rollback is no longer needed:

1. Remove `pg` and `sequel` from the Gemfile, the migration script and the Fly Postgres app.
2. Keep `lib/legacy_redirects.yml`.

The free cluster has no automatic backups, so run `mongodump` regularly.
