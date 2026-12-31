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
{ _id, parentId, order, translations: { uk: { title, slug, body, seo: { description, image } } } }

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

## Status

Production has used MongoDB Atlas (free M0 cluster, AWS us-east-1, database `goldsearch`) since 2026-12-25.
The data was copied from PostgreSQL by a one-time script, `lib/migrate_pg_to_mongo.rb`; it is in the git history.

- Remaining: remove the Fly Postgres app once a rollback is no longer needed.
- Keep `lib/legacy_redirects.yml`: every address from before the migration and its new one.

The free cluster has no automatic backups, so run `mongodump` regularly.
