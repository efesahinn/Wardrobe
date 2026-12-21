# Application architecture

Wardrobe+ is a feature-first Flutter app. Home presents daily context and an outfit action.
SQLite and the app's photo directory are the local source of truth.
Optional online clothing analysis uses a Cloudflare Worker and Gemini.

## Project structure

```text
lib/
  main.dart                 # Flutter entry point
  app.dart                  # MaterialApp and dependency forwarding
  core/
    routing/                # Route names, route table, and AppShell
    theme/                  # Material 3 theme
    widgets/                # Shared UI such as EmptyState
  features/home/            # Weather, schedule, and outfit action
  features/wardrobe/
    domain/                 # ClothingItem, metadata rules, and service contracts
    data/                   # SQLite, managed photos, local quality, and HTTP analysis
    presentation/           # Wardrobe, add/edit, details, metadata review, and photo picker
test/                       # Flutter unit and widget tests
worker/
  src/index.js              # Cloudflare Worker and Gemini client
  wrangler.toml             # Worker configuration and rate limiter binding
  test/                     # Node tests with mocked Gemini responses
```

Weather, calendar, and outfit recommendations have their own feature directories.
Other feature directories contain placeholder screens or ownership notes. The
domain layer is pure Dart. Data implements the domain contracts. Presentation
handles screen state and navigation, and receives repository and analysis
dependencies from the app shell. The app uses local widget state and built-in
Material routes.

## Navigation

The root route builds `AppShell`, which owns the AppBar, SafeArea, and navigation
bar. An `IndexedStack` keeps Home, Outfits, Wardrobe, and Profile mounted so tab
switching preserves filter and scroll position. Home is the default tab. If a
photo is recovered at startup while Home is active, the shell selects Wardrobe
so the recovery action is visible.

Favorites opens from Outfits and Wear History opens from Profile. Those routes
and the clothing detail, add/edit, and review routes use the root Navigator.
Returning from a route reveals the same shell. Home's Generate Outfit action
selects Outfits and requests recommendations. Profile, Favorites, and Wear
History remain placeholders. Authentication, Smart Quick Swap, favorites
storage, and wear logging remain planned.

## Digital Wardrobe and SQLite

`AppShell` creates one `SqliteWardrobeRepository` and one configured
`ClothingAnalysisService` for its lifetime. Tests can inject alternatives,
including the in-memory repository and a sample analysis provider.

`AppShell` shares one wardrobe read between Outfits and Wardrobe. The screens get
a fresh snapshot when the relevant add or detail route closes. Wardrobe shows
live category counts and defaults to the last four entries in insertion order,
newest first. Category cards and All Items filter the photo grid. Wardrobe keeps
its filter and scroll position. The form validates category-based sizes, and the repository validates and
normalizes metadata before writing. Editing returns the saved record to the
detail page. Deletion requires confirmation.

SQLite stores a stable item ID, name, category, color, season, optional size,
subcategory and style, and an optional local photo reference. A newly selected
photo is copied into the app's managed photo directory when saved. Replacement or
deletion cleans up the old managed file after the database write succeeds. The
file store checks the resolved path before deleting, and the repository handles
cleanup failures separately from the database result. Missing or unreadable
photos show a placeholder.

## Photo intake and analysis

1. Camera and gallery selection use `image_picker` with bounded dimensions and
   without requesting full photo metadata. On Android, `retrieveLostData()`
   checks for an interrupted selection after restart. A recovered photo opens
   the normal add form when the user chooses to review it.
2. Local image quality checks provide guidance on resolution, lighting, and
   sharpness. A warning can be accepted, retried where applicable, or canceled.
3. When live analysis is configured, the app asks for upload consent. It
   displays progress during the request and prevents another selection until the
   flow returns. Users can choose manual entry or continue manually after a failure.
4. The Worker checks the demo credential, request rate, body size, image type,
   and image signature before sending the image to Gemini. The Gemini key stays
   in the Worker environment. The request uses `store: false`.
5. The Worker and Flutter validate `category`, `subcategory`, `color`,
   `style`, and `season`. Category and season use the shared wardrobe vocabulary.
   Color must be nonempty, and subcategory and style
   can be empty strings on the wire. Size is entered manually. The review screen
   lets the user edit metadata before confirming it, and editing an existing
   item requires explicitly applying suggestions to replace its metadata.

See [Live Clothing Analysis](LIVE_CLOTHING_ANALYSIS.md) for build-time
configuration, Worker secrets, privacy details, and failure behavior.

## Responsive layout and tests

`ClothingPageLayout` is shared by details, the add/edit form, and metadata
review. It limits content width and keeps actions near the bottom when content
fits. Longer forms scroll with every field mounted for validation. Photo
previews preserve the image aspect ratio within a bounded frame. Layout tests
cover small and wide screens, landscape, keyboard insets, and large text scales.

Run these checks from the project root.

```sh
flutter analyze --no-pub
flutter test --no-pub
npm --prefix worker test
```

Flutter tests cover navigation, Home's outfit action, Wardrobe counts and recent item ordering,
CRUD, SQLite reopening and managed photos,
metadata validation, photo quality, consent, and recovery. Widget tests inject
photo and analysis callbacks. Worker tests mock Gemini and cover authorization,
rate limiting, image validation, the metadata contract, and structured
diagnostics.
