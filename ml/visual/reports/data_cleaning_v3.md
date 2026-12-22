# Polyvore data cleaning and styling segments (v3)

Data: the Polyvore Outfits **disjoint** variant, downloaded by the project
owner (dataset revision `22cc0c748c293a598e1df561a76abe96273cb76a`). The
nondisjoint variant was not merged in: it shares outfits and garments with
the disjoint validation and test splits, and a check showed it would add only
about 15 clean menswear outfits.

Manifest (set ids per split, every exclusion with its reason):
`reports/splits/polyvore_disjoint_clean_v1.json`, splits digest
`7c12cd9b6c91355ae763a6495915e9a02d777653f999af453a088e4bf0fe4bd4`.
Reproduce: `python -m visualml.extract_features ...` where the images are, then
`python -m visualml.polyvore_v3 prepare --features ... --data ... --publish`.

## 1. One pass over the images

Every garment of every outfit that fits the app's outfit shape was decoded
once (`extract_features.py`, on the owner's machine, ONNX encoder, no
PyTorch): 70,444 item rows (train 32,936, valid 6,651, test 30,857),
**0 decode failures**. Per item: SHA-256 of the image bytes, a 64-bit
difference hash, a 16 × 16 thumbnail, the TinyCLIP embedding and the colour
vector.

## 2. Garment identity: duplicates vs hash collisions

| Evidence | Count |
|---|---|
| Rows whose item id also appears in another row (another split) | 1,501 |
| Rows whose image bytes are identical to another row | 1,555 (53 of these groups have different item ids) |
| Image pairs within 4 bits of difference hash (candidates) | 957,394 |
| … of which the hash is exactly equal | 85,120 pairs |
| **Verified near-duplicates** (thumbnail mean abs. diff ≤ 6 and embedding cosine ≥ 0.95) | **668 pairs** |
| Hash matches rejected as collisions | 955,333 pairs |
| Distinct garment identities after joining id + bytes + near-duplicates | 68,299 (from 70,444 rows) |

The difference hash alone is useless on Polyvore: product cut-outs on white
share their outline, so 85,120 pairs have an identical hash while showing
different garments. The thresholds were set by rendering random pairs from
each band of thumbnail difference and cosine and looking at them
(`cache/sheets/dedup_check.png`, not committed): pairs under the thresholds
were the same product photographed identically; pairs just above them were
similar but different products (two black leggings, two light-wash jeans).
A few visually indistinguishable plain basics may be grouped although they are
different products; that errs on the side of removing leakage.

Garment identities shared between splits (app-shape items):

| Splits | Identities | Of which the same item id |
|---|---|---|
| train & valid | 1,481 (+25 also in test) | 1,449 (+12) |
| train & test | 205 (+25) | 27 (+12) |
| valid & test | 36 | 1 |

So most train/test leakage is the same product under a different id
(identical or near-identical image), which an id check alone misses.

## 3. Exclusions and the clean splits

| Step | train | valid | test |
|---|---|---|---|
| Outfits in the variant | 16,995 | 3,000 | 15,145 |
| Fit the app's outfit shape | 13,350 | 2,394 | 11,006 |
| Duplicate outfit within the split | −6 | 0 | −4 |
| Same outfit as a training outfit | | −6 | |
| Shares a garment identity with training | | **−1,279** | −254 |
| Shares a garment identity with validation | | | −22 |
| Minority re-split: moved from test to validation | | +241 | −241 |
| Shares a garment with a moved outfit | | | −50 |
| **Clean** | **13,344** | **1,350** | **10,435** |

* The official validation split loses 53% of its app-shape outfits to
  leakage; without this step validation numbers would reward memorising
  training garments.
* The 254 test outfits that share a garment with training are kept aside as a
  "seen-garment" set, to measure how much leakage would inflate a score.
* Validation and test negatives and FITB distractors are drawn only from
  their own clean split, and a replacement is never the same garment identity
  as any garment of the outfit.
* **Minority re-split.** The official validation split has almost no
  menswear, mixed or neutral outfits after cleaning. Half of the clean test
  outfits of those segments (every second one in SHA-256 order of the set id)
  were moved to validation before any model was evaluated, so minority
  performance could be part of model selection. Test outfits sharing a
  garment with a moved outfit were removed.

## 4. Styling segments (garments, not people)

Labels come only from Polyvore's own garment taxonomy and garment types, never
from photographs (`segments.py`):

* **men's taxonomy**: the item's category path starts with "Men's Fashion", or
  its category id is in Polyvore's men's category tree;
* **women's taxonomy**: category path starts with "Women's Fashion" (30% of
  items carry a path);
* **women-only type** (inferred): an untagged garment whose category exists
  only on the women's side (dress, skirt, heels, pumps, blouse, swimsuit …);
* words such as "men's" / "women's" in titles are recorded but never used to
  assign a label.

| Segment | Rule | train | valid | test |
|---|---|---|---|---|
| Menswear, confirmed | every scored garment is men's taxonomy | 25 | 11 | 18 |
| Menswear, high confidence | some men's taxonomy, nothing women's | 7 | 7 | 11 |
| Mixed | men's and women's garments together | 121 | 79 | 47 |
| Neutral / unknown | no gendered garment evidence (e.g. plain tee, jeans, sneakers) | 194 | 192 | 158 |
| Womenswear, confirmed | every scored garment women's taxonomy | 2,758 | 167 | 1,534 |
| Womenswear, high confidence | women's taxonomy or women-only type | 10,239 | 894 | 8,667 |

**Polyvore is 97% womenswear by its own taxonomy.** There are 32 menswear
training outfits in total. No weighting scheme can make that a reliable
menswear training set; menswear results below are reported with their sample
sizes and should be read as indicative only.
