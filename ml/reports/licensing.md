# Licensing and data provenance

Status: technical reading for an academic prototype, **not legal advice**. Before any commercial release
(paid app, subscription, ads, or a commercial partner), have the university's legal or ethics office review this.

## 1. Data actually used to train `model_v1.json`

| Field | Value |
|---|---|
| Dataset | FashionStylist V1, English annotation files only |
| Source | https://github.com/recsys-benchmark/FashionStylist |
| Version | commit `f834484cecaed20d08fea97be7781426063a7275`, files pinned by SHA-256 in `ml/configs/datasets.json` |
| Licence | **CC BY-NC 4.0**, read from the repository's `LICENSE` file on 2026-12-20 |
| Paper | arXiv:2604.09249. The arXiv page is CC BY-NC-SA 4.0; that covers the paper text, which this project does not reuse |
| Subsets used | Female (500 outfits) and Male (300 outfits). Child (200) is downloaded for the audit only and never trained on |
| Fields used | item category, title, style, colour, gender; outfit season and occasion (evaluation breakdowns only) |
| Not used | images, product URLs, Chinese annotation files, material, pattern, outline, detail |
| Attribution | FashionStylist Authors (2026). *FashionStylist: An Expert Knowledge-enhanced Multimodal Dataset for Fashion Understanding.* Licensed CC BY-NC 4.0. Changes: attributes normalized to Wardrobe+ vocabularies, outfits projected to the Wardrobe+ candidate shape, aggregated into pair tables. |

### What CC BY-NC 4.0 allows here
* **Allowed:** academic, non-commercial use, adaptation, and sharing adaptations with attribution and a licence link.
* **Not allowed:** commercial use of the data **or of adapted material derived from it**.

### Consequences for this repository
* The raw data is **not committed**. `ml/data/raw/` and `ml/data/processed/` are git-ignored; `python -m src.download_data`
  fetches the pinned files from the original source and verifies their hashes.
* `artifacts/parity_examples.json` contains **no dataset rows**. It is built from the project's own demo wardrobe
  (`assets/demo_wardrobe/demo_items.json`) and synthetic inputs.
* `artifacts/model_v1.json` holds compatibility tables and coefficients **computed from FashionStylist**. Do not assume the
  weights are free of the training data's licence. Treat this file as an adaptation under CC BY-NC 4.0:
  * it carries attribution, licence, `commercial_use_allowed: false` and `license_tag`-traceable provenance inside
    `training_dataset_description`;
  * it is suitable for the university prototype and demo;
  * it **must be replaced by a model retrained on owned or commercially licensed data before any commercial release**.

## 2. Sources considered but not used

These entries come from the attached research report; this phase did **not** re-verify them, except where noted.

| Source | Reported licence / access | Why not used now |
|---|---|---|
| Polyvore Outfits | Gated academic form; dataset card and form disagree (CC BY 4.0 vs academic/non-profit only) | Access not requested; not a blocker. A re-upload with an Apache/MIT label grants nothing reliable |
| SHIFT15M | CC BY-NC 4.0 (data) | No colour field; category pairs only |
| IQON3000, POG/iFashion, Maryland Polyvore | No licence stated | Unclear rights |
| H&M Kaggle data | Competition rules (non-commercial per a third party) | Shopping baskets are not outfits |
| Fashionpedia | Per-image licences | Street photos, would need an image pipeline; possible lead for a commercial-friendlier set |
| Zara, COS, H&M, Massimo Dutti | Site terms restrict copying and commercial use | **Not scraped.** No authorization requested or obtained |

## 3. Path to a commercially usable model

1. Collect outfits Wardrobe+ owns: a curated set composed by stylists under a work-for-hire agreement, and/or
   saved/worn outfits from users who gave **explicit, revocable consent** for training.
2. Write a loader that emits the same `items.jsonl` / `outfits.jsonl` schema as `src/preprocessing.py`
   (fields `category`, `color`, `style`, `subtype`, `license_tag`, ...). Today only the FashionStylist loader exists.
3. Add the source to `configs/datasets.json` with its licence and `commercial_use` flag, set `dataset` /
   `training_subsets` in `configs/pipeline.json`, and re-run `python -m src.run_pipeline`. Every derived row keeps its
   `license_tag`, so a source can be dropped and the model retrained.
4. Bump `model_version`, keep `schema_version` unless the feature contract changes, and re-run the parity check.

## 4. Other assets in this directory

* `configs/vocabulary.json`: written for this project (no third-party text).
* Python and Dart code: written for this project. Runtime dependencies (`numpy`, `scikit-learn`, `pytest`) are
  BSD/MIT-licensed and used offline only; nothing is added to the Flutter app.
