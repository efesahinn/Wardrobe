# Expanded demo wardrobe

The bundled catalog contains 88 items: the original 20 plus 68 new entries
(22 tops, 17 bottoms, 11 outerwear, 12 shoes, and 6 accessories). Each new
entry retains its stable `demo_21`–`demo_91` ID, English name, category, subcategory,
color, style, season, and a distinct PNG asset. The new colors, styles, and
subcategories use terms recognized by the bundled model where applicable.

The 68 new images are AI-generated photorealistic studio product images,
created specifically for this catalog with the built-in image generation tool.
No retailer photographs, logos, or third-party image assets were copied.
Each image depicts its named garment or accessory on a white or light neutral
background. The generated originals were resized to 280 × 320 PNGs for the app;
the 68 new assets total approximately 5.4 MB before APK compression. The
[contact sheet](DEMO_WARDROBE_CONTACT_SHEET.png) contains every new image
with its catalog number and name for visual review.

Import is initiated only by the existing **Import Demo Wardrobe** button in
Profile. Existing source IDs are skipped, so an installation with the original
20 demo entries receives only the 68 new ones. Edited demo entries, personal
items, favorites, and wear history remain unchanged. The total on any device
depends on its own personal items; no database reset or forced item count is
performed. Removing an item from the bundled catalog does not delete a copy
already imported into a user's wardrobe.

Catalog IDs `demo_66` (Gray Wool Coat), `demo_67` (Brown Wool Coat), and
`demo_73` (Black Blazer) were excluded because their images depict distinctly
women's fitted or belted silhouettes. Their unused image assets were removed.
Gender-neutral garments remain in the catalog. The gaps in stable IDs are
intentional.

## Desktop benchmark

`dart run bin/benchmark_smart_generate.dart` uses 88 catalog entries plus 12
synthetic personal items, the bundled model v1.0.0, winter weather, and a
Casual request. On this Windows development machine (28 logical processors),
five warm runs took 139, 144, 146, 149, and 172 ms; median **146 ms**.
This measures synchronous recommendation generation only, excluding asset
loading, image decoding, UI rendering, and device storage. It is not an Android
device performance claim.
