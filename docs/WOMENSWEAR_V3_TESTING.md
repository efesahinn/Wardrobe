# Womenswear demo and Smart Generate v3 integration test

This branch combines Draft PR #33 and Draft PR #34 for testing. Neither source PR is merged into `feature/digital-wardrobe`.

## In the app

1. Open this integration branch in Android Studio. Keep the locally installed, gitignored `.onnx` files in `assets/ml/v3/`; do not commit them.
2. Launch Wardrobe+ without clearing app data. In **Profile**, tap **Import Women's Demo Wardrobe**. It imports only the 100 entries in `assets/demo_wardrobe_women/demo_items.json`. Repeat import skips already present entries; retry after a partial failure adds only missing ones.
3. In Profile, turn on **Women's demo test wardrobe**. Wardrobe, Outfits, and the Profile item count now use only items whose persisted source ID is `demo:women_001`–`demo:women_100`. Existing men's demo items and personal clothing remain in SQLite but are hidden from these test views. The switch is session-only and starts off on the next app launch.
4. Open **Wardrobe** and verify the count is **100**. Open **Outfits**, choose Casual, Business, Formal, or Sport and tap **Generate Outfits**. Turn on **Experimental: visual ranking (v3)** to compare v3 with the v2 result. Turning it off uses v2. If the model cannot load or times out, the existing v2 fallback remains available with its notice.
5. Turn off **Women's demo test wardrobe** in Profile to return to the complete wardrobe. No records are deleted or migrated.

The test view is read-only: Wardrobe add/edit/delete and Outfits' AI Stylist, Favorites, and I Wore This actions are hidden. Profile favorites, wear history and insights are hidden while the filter is active; they return when it is off. This prevents a trial run from writing to the existing journal. Quick Swap still works within the selected women-only item list.

## Data boundary

The women and men catalog IDs are independent and stable. The optional import adds women's records to the existing SQLite wardrobe through the established repository and managed-photo path; it does not create a separate physical database. The test switch filters those saved records in memory before they reach the Wardrobe or Outfits screens. Smart Generate v2 builds candidates only from this filtered list, and v3 receives only those v2 candidates and the same filtered wardrobe. No model, scoring, SQLite migration, or existing journal record is changed.

## Validation and limits

Automated tests check the exact 100-item catalog, idempotent import after restart, partial-failure retry, preservation of existing clothes and journal records, valid outfits in all four occasions, and filtering at the Outfits/v3 boundary. The v3 women's catalog test reads the actual bundled PNGs but uses a fake visual runtime to exercise the re-ranking contract; it is not a measurement of the ONNX model's fashion quality.

The catalog has no `Sport`-labelled top or shoes (only two Sport bottoms and one Sport outerwear). Sport combinations are structurally valid, but their style match may be weaker. Formal diversity is also limited: three Formal dresses, one skirt, and one pair of Formal shoes, with no Formal-labelled top. These are catalog coverage observations, not reasons to change Smart Generate scoring in this integration branch.
