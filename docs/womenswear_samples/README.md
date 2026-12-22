# Womenswear demo collection

The first 12 images in this collection were approved in PR #33 and are preserved unchanged. The complete collection contains **100 distinct items**: 28 tops, 24 bottoms, 12 dresses, 16 outerwear pieces, 16 pairs of shoes, and 4 accessories. The existing 88-item menswear demo catalog remains separate and unchanged.

## Established approach

PR #30's additional menswear images were generated individually with the built-in image generation tool. They show one centered garment on a white or light neutral background, with no model, logo, or retailer source photo. The 68 added assets are 280 × 320 RGBA PNGs, named with a catalog number and garment description, and linked from `assets/demo_wardrobe/demo_items.json` by filename. Their combined asset size is approximately 5.4 MB. The importer uses stable `demo_XX` source IDs and managed photo storage to prevent duplicate imports.

The women's images follow that visual approach. Each original was generated separately for its named item. All 100 originals are in [`originals/`](originals/). The first 12 approved review previews remain in [`preview_280x320/`](preview_280x320/) and their [original contact sheet](CONTACT_SHEET.png) is unchanged. The app assets are in [`assets/demo_wardrobe_women/`](../../assets/demo_wardrobe_women/) at 280 × 320. The approved previews were copied byte-for-byte; the other 88 were resized with high-quality downsampling and white padding where needed. The 100 app images total approximately **8.66 MB** before APK compression.

Review the numbered contact sheets by category: [Tops](CONTACT_SHEET_TOPS.png), [Bottoms](CONTACT_SHEET_BOTTOMS.png), [Dresses](CONTACT_SHEET_DRESSES.png), [Outerwear](CONTACT_SHEET_OUTERWEAR.png), [Shoes](CONTACT_SHEET_SHOES.png), and [Accessories](CONTACT_SHEET_ACCESSORIES.png).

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

The categories use existing `ClothingCategory` values. The black pleated skirt is marked `Formal` in the full catalog. The complete metadata is in [`demo_items.json`](../../assets/demo_wardrobe_women/demo_items.json); this table records the first 12 approved items.

## Image generation method

Mode: built-in image generation, `product-mockup` use case. One call produced each original. The shared prompt asked for a single premium photorealistic women's fashion e-commerce product photo: centered full garment, white seamless background, realistic fabric and construction details, subtle studio shadow, consistent scale, no person, mannequin, hanger, text, logo, watermark, illustration, or visual distortion. Each prompt specified the item's name, category/subcategory, and exact color. No source photograph or retailer image was used as a reference. The contact sheets are layouts of the resulting individual images, not generated composites.

## Safe import

Profile has a separate **Import Women's Demo Wardrobe** action. The original **Import Demo Wardrobe** action still imports the men’s collection. Women's entries use stable `women_001`–`women_100` catalog IDs and persisted `demo:women_XXX` source IDs, so repeat imports skip existing and user-edited entries. A failed item is retried on the next explicit import without duplicating successful items. Import uses the same SQLite repository and managed photo storage as personal clothing. Nothing is imported automatically or removed from an installed wardrobe. No SQLite migration, Smart Generate scoring, ML model, Gemini service, or Worker code was changed.

The plan source is [`catalog_plan.txt`](catalog_plan.txt), and [`build_full_catalog.py`](build_full_catalog.py) creates the app previews, JSON, and contact sheets from the originals. Validation checks 100 unique originals, 100 matching 280 × 320 PNG assets, metadata counts, duplicate prevention, restart persistence, partial failure retry, and preservation of existing clothing and journal entries.
