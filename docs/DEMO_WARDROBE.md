# Expanded demo wardrobe

The bundled catalog contains 91 items: the original 20 plus 71 new entries
(22 tops, 17 bottoms, 14 outerwear, 12 shoes, and 6 accessories). Each new
entry has a stable `demo_21`–`demo_91` ID, English name, category, subcategory,
color, style, season, and a distinct PNG asset. The new colors, styles, and
subcategories use terms recognized by the bundled model where applicable.

The 71 new images are AI-generated photorealistic studio product images,
created specifically for this catalog with the built-in image generation tool.
No retailer photographs, logos, or third-party image assets were copied.
Each image depicts its named garment or accessory on a white or light neutral
background. The generated originals were resized to 280 × 320 PNGs for the app;
the 71 new assets total approximately 5.7 MB before APK compression. The
[contact sheet](DEMO_WARDROBE_CONTACT_SHEET.png) contains every new image
with its catalog number and name for visual review.

Import is initiated only by the existing **Import Demo Wardrobe** button in
Profile. Existing source IDs are skipped, so an installation with the original
20 demo entries receives only the 71 new ones. Edited demo entries, personal
items, favorites, and wear history remain unchanged. The total on any device
depends on its own personal items; no database reset or forced item count is
performed.

## Desktop benchmark

`dart run bin/benchmark_smart_generate.dart` uses 91 catalog entries plus 9
synthetic personal items, the bundled model v1.0.0, winter weather, and a
Casual request. On this Windows development machine (28 logical processors),
five warm runs took 124, 124, 131, 137, and 163 ms; median **131 ms**.
This measures synchronous recommendation generation only, excluding asset
loading, image decoding, UI rendering, and device storage. It is not an Android
device performance claim.
