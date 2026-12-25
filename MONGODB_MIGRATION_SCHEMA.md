# MongoDB Migration Schema

## Overview

This document defines the final MongoDB schema for migrating from PostgreSQL. The migration uses:
- **Denormalized embedded documents** for translations and related data
- **New MongoDB ObjectIds** (not preserving PostgreSQL integer IDs)
- **No timestamp fields** (createdAt/updatedAt omitted)

---

## Collection Schemas

### 1. `specialties` Collection

**Migration Priority:** 1 (migrate first, no dependencies)

```javascript
{
  _id: ObjectId("..."),           // New MongoDB ObjectId
  image: String,                   // CDN URL
  name: {
    en: String,                    // English name
    ua: String,                    // Ukrainian name
    ru: String                     // Russian name
  },
  slug: {
    en: String,                    // English slug (unique)
    ua: String,                    // Ukrainian slug (unique)
    ru: String                     // Russian slug (unique)
  }
}
```

**Indexes:**
```javascript
db.specialties.createIndex({"slug.en": 1}, {unique: true})
db.specialties.createIndex({"slug.ua": 1}, {unique: true})
db.specialties.createIndex({"slug.ru": 1}, {unique: true})
db.specialties.createIndex({"name.en": 1}, {unique: true})
db.specialties.createIndex({"name.ua": 1}, {unique: true})
db.specialties.createIndex({"name.ru": 1}, {unique: true})
```

**Source Data:**
- PostgreSQL table: `specialties`
- Row count: 6

---

### 2. `articles` Collection

**Migration Priority:** 2 (migrate second, no dependencies)

**Implemented as one document per language version** (not grouped into concepts).
The PostgreSQL data is not symmetric across languages (e.g. `salt-potassium-karst`
and `ore-gold` exist only in English, `розсипне-золото` has no English version,
the gold sub-pages hang off different parents per language), so there is no reliable
way to group rows into concepts. Each language keeps its own menu tree, as before.

```javascript
{
  _id: ObjectId("..."),
  lang: "en" | "ua" | "ru",
  slug: String,                    // unique across all languages
  title: String,
  body: String,                    // HTML, nullable
  parentId: ObjectId | null        // parent article (same language), null = top-level menu item
}
```

**Indexes:**
```javascript
db.articles.createIndex({slug: 1}, {unique: true})
db.articles.createIndex({lang: 1, parentId: 1})
```

Menu order = `_id` order. The migration generates ObjectIds in PostgreSQL `id` order,
so the existing order is kept and new articles go to the end, as before.

---

### 3. `engineers` Collection

**Migration Priority:** 3 (migrate third, depends on specialties)

```javascript
{
  _id: ObjectId("..."),           // New MongoDB ObjectId
  specialtyId: ObjectId,          // Reference to specialties._id
  image: String,                  // CDN URL (nullable)
  birthday: Number,               // Birth year
  order: Number,                  // Display order (default: 0)
  translations: {
    en: {
      name: String,
      slug: String,
      specialty: String,           // Localized specialty text
      resume: String,
      description: String          // nullable
    },
    ua: {
      name: String,
      slug: String,
      specialty: String,
      resume: String,
      description: String          // nullable
    },
    ru: {
      name: String,
      slug: String,
      specialty: String,
      resume: String,
      description: String          // nullable
    }
  }
}
```

**Indexes:**
```javascript
db.engineers.createIndex({"translations.en.slug": 1})
db.engineers.createIndex({"translations.ua.slug": 1})
db.engineers.createIndex({"translations.ru.slug": 1})
db.engineers.createIndex({specialtyId: 1, order: 1})
```

**Source Data:**
- PostgreSQL tables: `engineers` + `engineer_translations` (JOIN)
- Row count: 9 engineers × 3 translations each = 27 translation rows

**Migration Logic:**
1. For each row in `engineers` table:
   - Create new MongoDB document
   - Map `specialty_id` (PostgreSQL int) → `specialtyId` (MongoDB ObjectId)
   - (The planned denormalized `specialty` names object was dropped: no page reads it,
     and it would have to be kept in sync on every specialty rename.)
2. Join with `engineer_translations` on `engineer_id`
3. Group translations by `lang` (0=en, 1=ua, 2=ru)
4. Populate `translations.en`, `translations.ua`, `translations.ru`

---

### 4. `sliders` Collection

**Migration Priority:** 4 (migrate fourth, no dependencies)

```javascript
{
  _id: ObjectId("..."),           // New MongoDB ObjectId
  text: {
    en: String,                    // English text
    ua: String,                    // Ukrainian text
    ru: String                     // Russian text
  },
  images: [String],               // Array of CDN URLs (filtered nulls)
  order: Number                   // Display order (default: 0)
}
```

**Indexes:**
```javascript
db.sliders.createIndex({order: 1})
```

**Source Data:**
- PostgreSQL table: `sliders`
- Row count: 8

**Migration Logic:**
1. Map `text_en`, `text_ua`, `text_ru` → `text.en`, `text.ua`, `text.ru`
2. Combine `image_1`, `image_2`, `image_3`, `image_4`, `image_5` → `images` array
3. Filter out null/empty image values

---

## Migration Order

**IMPORTANT:** Migrate collections in this order to handle foreign key dependencies:

1. **specialties** (no dependencies)
2. **articles** (self-referencing via `parentId`, requires two-pass migration)
3. **engineers** (depends on specialties for `specialtyId` mapping)
4. **sliders** (no dependencies)

---

## ID Mapping Strategy

Since PostgreSQL integer IDs are being replaced with MongoDB ObjectIds, maintain temporary mapping during migration:

```javascript
// In-memory mapping during migration
const idMaps = {
  specialties: new Map(),  // Map<pgId: number, mongoId: ObjectId>
  articles: new Map(),     // Map<pgId: number, mongoId: ObjectId>
  engineers: new Map()     // Map<pgId: number, mongoId: ObjectId>
}

// Example usage:
// After inserting specialty with PG id=1
idMaps.specialties.set(1, newMongoObjectId)

// When inserting engineer with specialty_id=1
const specialtyMongoId = idMaps.specialties.get(engineer.specialty_id)
```

---

## Articles Grouping Strategy

The `articles` table currently has 24 rows (separate rows per language). Need to group into ~8 article concepts:

**Approach:**
1. Query all articles: `SELECT * FROM articles ORDER BY id`
2. Group by semantic meaning (manual review or heuristic-based)
3. For articles with same parent structure, group those with matching parent relationships

**Two-Pass Migration for Articles:**
1. **First pass:** Create all article documents with `parentId: null` initially
2. **Second pass:** Update `parentId` references using the ID mapping

---

## Data Validation Rules

After migration, validate:

1. **Row counts match:**
   - `specialties`: 6 documents
   - `articles`: ~8 documents (24 PG rows → ~8 grouped concepts)
   - `engineers`: 9 documents
   - `sliders`: 8 documents

2. **All foreign keys resolved:**
   - `engineers.specialtyId` exists in `specialties._id`
   - `articles.parentId` exists in `articles._id` or is null
   - `engineers.specialty` names match corresponding `specialties.name`

3. **Unique indexes enforced:**
   - All slug fields are unique within their language
   - All specialty names are unique within their language

4. **No null violations:**
   - Required fields are populated
   - Nullable fields handled correctly (body, description, images, etc.)

---

## Application Code Changes Required

After migration, update Ruby application code:

1. **Replace Sequel with Mongo Ruby Driver:**
   ```ruby
   # Old (Sequel)
   DB = Sequel.connect(ENV['DATABASE_URL'])

   # New (Mongo)
   require 'mongo'
   client = Mongo::Client.new(ENV['MONGODB_URI'])
   DB = client.database
   ```

2. **Update queries to use embedded document paths:**
   ```ruby
   # Old
   DB[:articles].where(lang: lang)

   # New
   lang_code = ['en', 'ua', 'ru'][lang]
   DB[:articles].find({}, {
     projection: {
       "slug.#{lang_code}": 1,
       "translations.#{lang_code}": 1,
       parentId: 1
     }
   })
   ```

3. **Update joins to use denormalized data:**
   ```ruby
   # Old
   DB[:engineers].join(:specialties, id: :specialty_id)

   # New (no join needed, specialty already embedded)
   DB[:engineers].find()
   # Access via: engineer['specialty']['en']
   ```

4. **Update admin panel insert/update logic:**
   - Handle nested document structure
   - Update all three language fields simultaneously
   - Handle array fields for images in sliders

---

## Status

Implemented:
- `lib/mongo_db.rb`: connection and indexes
- `lib/migrate_pg_to_mongo.rb`: copies PostgreSQL → MongoDB, creates indexes, checks counts and references
- `app.rb`, `admin.rb`, views: read and write MongoDB

Verified locally: all 75 public pages render the same HTML as the PostgreSQL version,
and every admin form saves without changing the data.

Remaining:
1. Run the migration against the MongoDB that production will use
2. `fly secrets set MONGODB_URI=... MONGODB_DB=goldsearch`, then deploy
3. After the cutover: remove `pg`/`sequel` from the Gemfile, `lib/add_*.rb` and the Fly Postgres database
