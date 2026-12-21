# Wardrobe+ Smart Generate v2: outfit compatibility model (offline ML)

This directory trains, evaluates and exports a small, explainable model that scores how well clothing items
go together. It uses only metadata the app already stores (category, colour, style, subcategory, name).
Training runs offline in Python. The result is one versioned JSON file (`artifacts/model_v1.json`, 62 KiB)
that plain Dart can evaluate on the phone, with no Gemini call, paid API, network, native plugin or Python.

**Status: prototype for review.** On the `feature/smart-generate-ml-integration` branch the model is wired into
Smart Generate and Quick Swap as described in `reports/integration_contract.md` (section 9), behind the
`LEARNED_COMPATIBILITY` flag (on by default; `--dart-define=LEARNED_COMPATIBILITY=false` restores the rule-only engine).

## Results (test split, measured)

| Scorer | Compatibility AUC [95% CI] | Pick the missing item (Quick Swap) [95% CI] |
|---|---|---|
| Constant / random (naive) | 0.500 | 25.0% |
| Current Wardrobe+ `OutfitEngine` (the real Dart code) | 0.498 [0.473, 0.524] | 25.6% [22.5, 29.0] |
| Simple category/colour/style rules | 0.541 [0.503, 0.585] | 26.7% [23.1, 30.7] |
| **Logistic regression, `model_v1.json`** | **0.705 [0.661, 0.744]** | **50.7% [44.4, 56.8]** |
| Hybrid: engine context terms + model (recommended app integration) | 0.665 [0.623, 0.706] | 47.5% [41.1, 53.7] |

* Paired difference, model minus current engine: **+0.207 AUC [+0.156, +0.254]**, **+25.1 points [+18.4, +31.6]**.
* Grouped 5-fold cross-validation agrees: model AUC 0.699 ± 0.019 against 0.510 ± 0.017 for the engine.
* Boosted trees were tried and **not kept**: validation AUC was 0.022 lower than logistic regression.
* Python and Dart produce identical scores on 274 parity examples (max difference 0.0, JIT and AOT).
  Dart scores 2,880 candidates in about 6 ms on a desktop CPU with per-item normalization cached.
* This measures **compatibility only**. Season, occasion and weather stay rule-based in `OutfitEngine`.

Full details: [`reports/evaluation.md`](reports/evaluation.md). Data findings: [`reports/dataset_audit.md`](reports/dataset_audit.md).

## Reproduce

Requires Python 3.11+ (tested on 3.14). The Dart SDK is optional: it enables the real-engine comparison and the
parity check, and comes with Flutter.

```powershell
cd ml
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python -m src.download_data     # pinned FashionStylist CSVs, SHA-256 verified
.venv\Scripts\python -m src.run_pipeline      # ~15-30 s: preprocess, split, train, evaluate, export, Dart parity
.venv\Scripts\python -m pytest                # 71 tests
```

On macOS/Linux use `.venv/bin/python`. All randomness is seeded (`configs/pipeline.json`, seed 42), so a re-run
reproduces the same split, model and metrics. Only the timestamp and timing figures change.

Dart reference only:

```powershell
cd ml/dart_reference
dart pub get --offline
dart run bin/parity_check.dart
```

## What the pipeline does

1. **Download** (`src/download_data.py`): FashionStylist V1 English CSVs at a pinned commit; hashes checked.
2. **Preprocess** (`src/preprocessing.py`, `src/normalization.py`): normalize colour (13 families), style (9),
   garment subtype (28) and category (the app's 6) with keyword tables in `configs/vocabulary.json`. Each outfit is
   projected to what Smart Generate builds (top+bottom+shoes or dress+shoes, optional outerwear), and duplicates are removed.
   Seasons are never invented: the source has none per item.
3. **Split** (`src/splitting.py`): 70/15/15 by outfit; outfits sharing an item are kept together; stratified by gender.
4. **Negatives** (`src/negatives.py`): same-category replacements only (`random_all`, `one_swap`, `hard_style`),
   always changing at least one attribute.
5. **Features** (`src/feature_engineering.py`, `src/scorer.py`): smoothed PMI pair tables for colour,
   category×colour, style and subtype, fit on training outfits only (out-of-fold for training rows), plus accent-colour,
   style-conflict and missing-value features (17 in total).
6. **Train** (`src/training.py`): standardized logistic regression; C and feature set chosen on validation;
   boosted trees compared under a pre-declared threshold.
7. **Evaluate** (`src/evaluation.py`, `src/baselines.py`): AUC, pick-the-missing-item, per negative type, gender,
   season and occasion, with outfit-level bootstrap CIs. Includes a title-novel subset, grouped CV, a style-missing
   stress test and a label-shuffle check. The current engine is scored by running the app's real Dart `OutfitEngine`
   (`dart_reference/bin/engine_eval.dart`).
8. **Export** (`src/export_model.py`): `model_v1.json`, `parity_examples.json`, `worked_example.json`, then the
   Dart parity check and latency benchmark.

## Layout

```
ml/
  README.md               this file
  requirements.txt        offline Python deps (not Flutter deps)
  configs/                datasets.json (sources, licences, hashes), pipeline.json, vocabulary.json
  data/README.md          data layout; raw/ and processed/ are git-ignored
  src/                    pipeline modules (see above); run_pipeline.py is the entry point
  tests/                  pytest suite (synthetic fixtures are labelled as such)
  artifacts/              model_v1.json, parity_examples.json, worked_example.json
  reports/                dataset_audit.md, evaluation.md, integration_contract.md, licensing.md, metrics.json,
                          dart_parity_{jit,aot}.json
  dart_reference/         standalone Dart package: scorer (lib/), parity + latency check, real-engine harness
```

## Verified vs. assumed

| Kind | Items |
|---|---|
| Executed and verified | dataset download and hashes; licence file text; counts (1,000 outfits / 4,637 items / 800 adult); preprocessing, split with 0 shared item IDs; training; test metrics above; Dart engine == Python port on 7,690 cases; Python == Dart scorer on 274 cases; model size; desktop latency |
| Measured but limited | per-season/occasion numbers (several groups < 15 test outfits); title-novel subset (18 outfits) |
| Assumptions | social -> formal occasion mapping; "outer visible layer" as the outfit's top; desktop latency transfers to phones within a small factor; offline AUC gains translate into outfits users prefer (needs the user study) |
| Not possible with this data | learning season or summer dressing (no item seasons; no women's spring/summer); commercial use (CC BY-NC 4.0) |

## Licensing in one paragraph

The training data is **CC BY-NC 4.0**. The model's tables and weights are derived from it, so `model_v1.json` is
for the academic prototype only and must be retrained on owned or licensed data before any commercial release.
Raw data is never committed; parity fixtures contain no dataset rows. See [`reports/licensing.md`](reports/licensing.md).
