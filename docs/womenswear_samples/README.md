# Womenswear visual style pilot

This is a **12-image review set**, not an app catalog or import. None of these files is registered in `pubspec.yaml` or stored under `assets/`. The remaining 88 womenswear images and the import feature are pending visual approval. The existing 88-item menswear demo catalog and all installed wardrobe data remain unchanged.

## Established approach

PR #30's additional menswear images were generated individually with the built-in image generation tool. They show one centered garment on a white or light neutral background, with no model, logo, or retailer source photo. The 68 added assets are 280 × 320 RGBA PNGs, named with a catalog number and garment description, and linked from `assets/demo_wardrobe/demo_items.json` by filename. Their combined asset size is approximately 5.4 MB. The importer uses stable `demo_XX` source IDs and managed photo storage to prevent duplicate imports.

These samples follow that visual approach. Each original was generated separately for the named item. The originals are in [`originals/`](originals/) and the 280 × 320 PNG review assets are in [`preview_280x320/`](preview_280x320/). Resizing uses high-quality downsampling and white padding where necessary; no garment appearance was altered. All 12 previews total approximately 0.93 MB. View the [numbered contact sheet](CONTACT_SHEET.png).

## Sample metadata

| # | Name | Category | Subcategory | Color | Intended style | Season |
|---|---|---|---|---|---|---|
| 01 | Ivory Satin Blouse | tops | Blouse | Ivory | Business | All seasons |
| 02 | White Fitted T-Shirt | tops | T-Shirt | White | Casual | All seasons |
| 03 | Cream Cable Knit Sweater | tops | Sweater | Cream | Casual | Winter |
| 04 | Mid Blue Straight Jeans | bottoms | Jeans | Mid Blue | Casual | All seasons |
| 05 | Charcoal Tailored Trousers | bottoms | Trousers | Charcoal | Business | All seasons |
| 06 | Black Pleated Midi Skirt | bottoms | Skirt | Black | Business | All seasons |
| 07 | Sage Cotton Shirt Dress | dresses | Shirt Dress | Sage | Casual | Summer |
| 08 | Burgundy Satin Evening Dress | dresses | Evening Dress | Burgundy | Formal | All seasons |
| 09 | Black Tailored Blazer | outerwear | Blazer | Black | Business | All seasons |
| 10 | Sand Belted Trench Coat | outerwear | Trench Coat | Sand | Business | Spring |
| 11 | White Leather Sneakers | shoes | Sneakers | White | Casual | All seasons |
| 12 | Black Leather Ankle Boots | shoes | Ankle Boots | Black | Business | Autumn |

The categories use existing `ClothingCategory` values. These are provisional sample metadata, not imported clothing records.

## Image generation method

Mode: built-in image generation, `product-mockup` use case. One call produced each original. The shared prompt asked for a single premium photorealistic women's fashion e-commerce product photo: centered full garment, white seamless background, realistic fabric and construction details, subtle studio shadow, consistent scale, no person, mannequin, hanger, text, logo, watermark, illustration, or visual distortion. Each item prompt specified its name, color, material, silhouette, and relevant construction details (for example: pleats for the skirt, double-breasted front and tie belt for the trench, pair of ankle boots with block heels). No source photograph or retailer image was used as a reference. The contact sheet is a layout of the resulting individual images, not a generated composite.

## Integration boundary

The current importer accepts `demo_XX` IDs in one bundled catalog. After approval, the 100-item women's collection will need a separate opt-in catalog and stable source ID namespace, with a small backwards-compatible importer extension. It must skip previously imported or user-edited items and leave men's demo items, personal clothing, favorites, wear history, SQLite migrations, Smart Generate v2, and the experimental v3 model alone. No such change is made in this pilot.
