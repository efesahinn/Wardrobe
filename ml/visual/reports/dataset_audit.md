# Dataset audit

Date: 2026-12-21. Environment: the cloud workspace described in
`compute_environment.md`. Everything marked **verified** was observed directly;
everything marked **pending** needs the data on a machine that can reach it, and
the command that computes it is given.

## 1. Polyvore Outfits (`mvasil/polyvore-outfits`)

### Access status: blocked in this environment

| Check | Result |
|---|---|
| Hugging Face token in this environment | **None.** `HF_TOKEN`, `HUGGING_FACE_HUB_TOKEN`, `HUGGINGFACE_TOKEN` are unset and there is no stored login (`results/hf_access_check.json`; booleans only, no token value is ever read out). |
| Network route to `huggingface.co` | **Blocked.** The workspace's outbound proxy refuses `huggingface.co`, `hf.co` and the LFS CDN (HTTP 403 on CONNECT). |
| Conclusion | The project owner's access grant applies to his Hugging Face account. It does not reach this environment, and there is no secure way to hand a token to it. **No Polyvore file was downloaded and no Polyvore result in this branch comes from real Polyvore data.** |

How to get access on a machine you control: `blockers_and_next_steps.md`.

### Verified structure (public Hugging Face file-listing API, read with a web-fetch tool; the listing is public even though downloads are gated)

| Path | Bytes | Notes |
|---|---|---|
| `README.md`, `categories.csv` | 6,868; 4,910 | card, fine to semantic category map |
| `polyvore_item_metadata.json` | 105,137,208 | per-item title, description, categories, category_id, semantic_category, related |
| `polyvore_outfit_titles.json` | 6,970,887 | per-outfit titles |
| `disjoint/{train,valid,test}.json` | 9,654,112 / 1,715,690 / 8,364,949 | outfits: set_id + items (item_id, index) |
| `disjoint/compatibility_{train,valid,test}.txt` | 2,140,466 / 380,523 / 1,837,218 | `label setid_index ...` |
| `disjoint/fill_in_blank_{train,valid,test}.json` | 2,898,038 / 513,216 / 2,536,094 | question, answers, blank_position |
| `disjoint/typespaces.p` | 1,466 | pickle; **never downloaded or loaded** |
| `data/disjoint/{train,validation,test}.parquet` | 680,584,657 / 138,855,820 / 659,098,449 | item images (schema not documented) |
| `nondisjoint/...` + `data/nondisjoint/*.parquet` | 2,663,315,049 in total | not needed for the first run |
| `maryland_polyvore_hardneg/` | small | compatibility and FITB files with harder negatives |

Download sizes for the plan in `blockers_and_next_steps.md`: metadata 112 MB,
disjoint questions 30 MB, disjoint images 1.48 GB, so **about 1.62 GB** for
the disjoint variant instead of the full 4.3 GB.

### The 12 audit items

| # | Item | Status | How it is computed (`python -m visualml.audit --images`) |
|---|---|---|---|
| 1 | Can the dataset be downloaded? | **Verified: not from here.** Expected to work on the owner's machine after `hf auth login`. | `python -m visualml.hf_access check` |
| 2 | Splits | **Verified files exist** for disjoint and nondisjoint train/valid/test. Counts pending. | per split: outfit rows, compatibility questions (positive/negative), FITB questions |
| 3 | Unique outfits (not rows) | **Pending.** The card says "434k rows", 68,306 outfits and 261,058 items; the row count is not explained, so rows must not be read as outfits. | `outfit_rows`, `unique_set_ids`, `duplicate_outfits_same_item_set` |
| 4 | Unique garments | **Pending.** | `unique_items`, `items_in_more_than_one_outfit`, item-id overlap between splits |
| 5 | Image availability | **Pending.** | items expected vs found in the parquet image store, missing ids |
| 6 | Image quality | **Pending.** | decoded, median size, images under 150 px, near-uniform images, share with a white border (product shots) |
| 7 | Gender distribution | **Pending.** Polyvore has no gender field. | keyword heuristic on outfit and item titles: men/women words, female-coded items (dress, skirt, heels, ...) |
| 8 | Menswear coverage | **Pending, expected to be low.** Polyvore was a mostly womenswear collage site; the app's demo wardrobe is adult menswear. | `likely_menswear` = men words, no women words, no female-coded items |
| 9 | Metadata | **Verified fields** (listed above). Coverage pending. | share of items with title, description, category_id, semantic_category |
| 10 | Missing / corrupted images | **Pending.** | decode failures, empty bytes; failed items are dropped and their outfits counted |
| 11 | Duplicates | **Pending.** | identical item sets; identical image bytes (SHA-256); near-duplicates (64-bit difference hash), within and across splits |
| 12 | Leakage-free splits | **Pending.** The disjoint split is documented as item-disjoint between train and test; the audit checks it rather than trusting it. | cross-split overlap of item ids, set ids, identical outfits, identical image bytes and identical dHash |

The other quality questions in the task are answered by the same report:

* **Styling quality and completeness**: share of outfits that project onto the
  app's shape (top + bottom or all-body, plus shoes, optional outerwear) and
  the exclusion reasons (`no_shoes`, `no_top`, `no_bottom`, `all_body_with_bottom`).
* **Category balance**: semantic-category counts and distinct fine categories per split.
* **Casual / formal and seasonal coverage**: keyword flags on titles
  (formal, casual, winter, summer, spring, autumn). These are weak signals;
  Polyvore has no occasion or season labels.
* **Visual consistency**: white-border share and size distribution
  (Polyvore items are mostly product cut-outs on white, unlike user photos).
* **Deterministic visual sample**: a contact sheet of 24 test outfits chosen by
  SHA-256 of the set id is written to `cache/audit/` for a human look. It is
  not committed, because the photographs belong to third parties.

### Can a high-quality subset be built?

Yes, with these filters, all applied by code that already exists:
the disjoint split (item-disjoint test), app-shape projection, drop outfits
whose images fail to decode, drop exact and near-duplicate images that cross
splits, and report the keyword-menswear subset separately. Whether that subset
is large enough for menswear is the open question: if `likely_menswear` is in
the low hundreds, menswear results will need the owner's own photographed
looks (plan in `architecture_decision.md`).

### Code tested on a synthetic fixture

`tests/synthetic_polyvore.py` writes a tiny dataset in the same layout (JSON,
TXT, parquet with an image struct column) using coloured shapes. The loader,
schema detection, projection, audit (including a deliberately corrupt image),
embedding cache and the full experiment run on it in the test suite. These
tests prove the code runs; they say nothing about fashion.

## 2. EVALUATION3 and O4U (AiDLab, PolyU)

| | EVALUATION3 | O4U |
|---|---|---|
| Access | SharePoint link; fetching it is refused from here (robots policy for the fetch tool, host blocked for the shell). Some AiDLab sets need a password requested by email. | Same |
| Content (from the AiDLab README) | 34,479 outfits from Maryland Polyvore and FashionVC, human labels Good / Normal / Bad with reasons (colour, print, material, silhouette, design) and attributes for top, bottom, bag, shoes | Outfits with fashion-cognition annotations (BMVC 2022) |
| Terms | Academic usage only | Academic usage only |
| Use in the plan | The only source here with graded human quality labels: useful as a second test set ("does the score separate Good from Bad?") | Optional; only if EVALUATION3 is not obtainable |

Neither was downloaded or inspected; nothing in this branch depends on them.

## 3. Data actually used in this branch

| Data | What was used | Size | Leakage controls |
|---|---|---|---|
| FashionStylist (annotations only) | Adult outfits from the existing `ml/` pipeline: 692 usable (Female 426, Male 266) of 800 adult looks after projection and de-duplication; the 200 Child looks are excluded | train 484 / val 104 / test 104 outfits, seed 42, identical to `ml/` | outfit-level split; item ids never shared across splits (the legacy audit stops the run otherwise); negatives and FITB distractors only from the same split |
| clothing-dataset (CC0) | 4,433 adult photos of 13 garment types | 13 classes | 5-fold cross-validation grouped by contributor, so no person's photos are in both train and test folds |
| Demo wardrobe | 88 product-style images (menswear), read-only | | zero-shot only; nothing is trained on them |
