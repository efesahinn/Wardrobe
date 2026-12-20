# Integration contract: `model_v1.json` in Flutter (Smart Generate v2)

Audience: whoever (Codex or a developer) wires the trained model into the app after review.
This contract describes the model that `ml/src/run_pipeline.py` actually exported:
`schema_version = "wardrobe-compat/1"`, `model_version = "1.0.0"`, `model_type = "logistic_regression"`,
17 features. If any of those change, this document must change with them.

Ready-made pieces:

| File | Use |
|---|---|
| `ml/artifacts/model_v1.json` | the model (62 KiB, 17 KiB gzipped). Copy to `assets/ml/model_v1.json` when integrating |
| `ml/dart_reference/lib/compatibility_scorer.dart` | dependency-free Dart scorer that already passes parity. Copy it into `lib/` unchanged |
| `ml/artifacts/parity_examples.json` | 274 input/expected-output pairs (demo wardrobe, synthetic, edge and error cases) |
| `ml/artifacts/worked_example.json` | one score computed step by step |
| `ml/dart_reference/bin/parity_check.dart` | reference parity and latency check (`dart run bin/parity_check.dart`) |

Nothing in this contract requires a network call, Gemini, a paid API, a native plugin or a Python runtime.

---

## 1. Required model inputs

One call scores **one candidate outfit**: a list of items. Per item, the model reads only these existing
`ClothingItem` fields:

| Model input | Source in the app | Required |
|---|---|---|
| `category` | `item.category.name` (`tops`, `bottoms`, `dresses`, `outerwear`, `shoes`, `accessories`) | yes |
| `color` | `item.color` (free text) | no (empty means unknown) |
| `style` | `item.style` (free text, nullable) | no |
| `subcategory` | `item.subcategory` (free text, nullable) | no |
| `name` | `item.name` (used only when `subcategory` gives no garment type) | no |

Not used: `id`, `season`, `size`, `imageReference`, `sourceId`, images, gender, body data.
The request context (occasion, season, weather, preferred styles) is **not** a model input. It stays in
`OutfitEngine` rules (section 9).

## 2. Expected outputs

`CompatibilityModel.score(List<CompatibilityItem>)` returns `CompatibilityResult?`:

| Field | Type | Meaning |
|---|---|---|
| `score` | `double` in (0, 1) | compatibility, higher = better |
| `logit` | `double` | log-odds; use for blending (section 9) |
| `features` | `List<double>` | values in `feature_order` (for debugging and "why" text) |
| `items` | `List<NormalizedItem>` | the scored items after normalization, in canonical order |

It returns `null` when no item belongs to a scored category (for example only accessories, or an empty list).

## 3. Feature normalization (must be reproduced exactly)

All tables live in `model_v1.json -> normalization_vocabulary`.

**3.1 Text normalization** (`text_normalization: "ascii_lowercase_then_non_alnum_to_space"`):
1. Lowercase ASCII `A-Z` only; leave every other character unchanged.
2. Replace every run of characters outside `[a-z0-9]` with a single space (non-ASCII letters therefore act as separators).
3. Trim, then pad with one space at each end. Empty or null input becomes `" "`.

**3.2 Keyword lookup** for `color`, `style` and `subtype`. Each table has `values`, `phrases` (`[phrase, value]`
pairs, already normalized), `match` and `low_priority_values`:
1. For each phrase in table order, find its first occurrence of `" " + phrase + " "` in the padded text.
2. `match: "first"` (color, style): the match with the smallest start index wins.
   `match: "last"` (subtype): the match with the largest end index wins (the English head noun: "shirt jacket" is a jacket).
3. Ties: the longer phrase wins, then the earlier table entry.
4. Values in `low_priority_values` (style: `casual`) are used only if no other value matched anywhere.
5. No match gives `"unknown"`.

**3.3 Item normalization**: `color = lookup(color)`, `style = lookup(style)`,
`subtype = lookup(subcategory)`, falling back to `lookup(name)` if that is unknown.
Normalization depends only on the item, so **cache it per item** and invalidate when the item is edited.

**3.4 Outfit preparation**: drop items whose category is not in `scored_categories`
(`tops, bottoms, dresses, outerwear, shoes`; accessories are ignored). Then **stably sort** the rest by the
position of their category in `scored_categories`. The caller's item order therefore never changes the score.

**3.5 Features** (`feature_order`, 17 values; full definitions in `feature_definitions`). Pairs are
`(i, j)` with `i < j` over the ordered items. A table value is `matrix[index(a)][index(b)]` from
`compatibility_tables.<name>` (symmetric).

| # | Feature | Computation |
|---|---|---|
| 1-2 | `color_pmi_mean`, `color_pmi_min` | mean / min of `color` table over pairs with both colors known |
| 3-4 | `slot_color_pmi_mean`, `slot_color_pmi_min` | same with keys `"<category>\|<color>"` in `slot_color` |
| 5-6 | `style_pmi_mean`, `style_pmi_min` | `style` table, pairs with both styles known |
| 7-8 | `subtype_pmi_mean`, `subtype_pmi_min` | `subtype` table, pairs with both subtypes known |
| 9 | `accent_color_count` | distinct known colors not in `neutral_colors` |
| 10 | `distinct_color_count` | distinct known colors |
| 11 | `distinct_style_count` | distinct known styles |
| 12 | `style_conflict_rate` | pairs whose styles are both known and differ, divided by all pairs (0 if fewer than 2 items) |
| 13-15 | `unknown_color_rate`, `unknown_style_rate`, `unknown_subtype_rate` | unknown count divided by item count |
| 16 | `has_outerwear` | 1.0 if any item is `outerwear` |
| 17 | `is_dress_outfit` | 1.0 if any item is `dresses` |

Mean = running sum in pair order divided by count; when no pair qualifies, both mean and min are `0.0`.

**3.6 Logistic regression** (`model_parameters`):
```
z_i   = (x_i - feature_means[i]) / feature_scales[i]
logit = intercept + Σ_i coefficients[i] * z_i      (accumulate in feature_order)
score = logit >= 0 ? 1 / (1 + exp(-logit)) : exp(logit) / (1 + exp(logit))
```

## 4. Score range and interpretation

* `score` lies strictly in (0, 1) and `logit` is unbounded. On the 180 demo-wardrobe outfits in the parity file the logit ranges
  from about -0.34 to 1.79.
* The model was trained with balanced class weights against **synthetic** mismatched outfits. The score is a
  **relative ranking signal**, not a calibrated probability. Compare candidates; do not show "85% match" to users.
* Offline quality (test split, 95% CI): AUC 0.705 [0.661, 0.744]; pick-the-missing-item 50.7% [44.4, 56.8]
  (25% = chance). The current engine on the same examples scores 0.498 and 25.6%. See `evaluation.md`.

## 5. Missing-value behaviour

| Situation | Behaviour |
|---|---|
| empty / unrecognised / non-ASCII color | `unknown`; skipped in color tables; raises `unknown_color_rate` |
| null / empty / unrecognised style | `unknown`; skipped in style table; never counts as a conflict |
| no garment type in subcategory or name | `unknown`; skipped in subtype table |
| no pair with both values known | table mean and min are `0.0` (neutral) |
| category `accessories` | ignored |
| no scored item | `null`; caller falls back (section 10) |

Missing style costs accuracy (test AUC drops to 0.610 with every style removed) but never fails. Encourage
filling in style, for example through the existing AI intake review.

## 6. Candidate outfit requirements

* Score only candidates that `isCompleteOutfit` accepts: exactly one `shoes`, at most one `outerwear`, and either
  one `tops` + one `bottoms` or one `dresses`. These are the shapes the model was trained and evaluated on (3-4 items).
* Hard rules stay rules and run **before** scoring: completeness, and any weather, season or occasion exclusions.
  The model cannot judge season: the training data has no item seasons and no women's spring or summer looks.
* Known blind spot: with season-less demo items, the model can rank shorts with a coat or boots highly. The existing season
  and weather terms (and any future hard rule) must handle this.

## 7. Model loading and version validation

1. Load once, lazily: `rootBundle.loadString('assets/ml/model_v1.json')`, then decode and build
   `CompatibilityModel.fromJson` (in `compute()` / an isolate if startup jank is visible; AOT load measured
   at 0.8 ms on desktop).
2. `fromJson` already throws `FormatException` unless:
   `schema_version == "wardrobe-compat/1"`, `model_type == "logistic_regression"`, every `feature_order` name is
   known, parameter vectors match `feature_order` in length, every scale is finite and non-zero, and every
   table is square.
3. Log `model_version` with generated outfits so feedback can be traced to a model.
4. A future model with the same `schema_version` must load with **no code change**. A new
   `schema_version` means a new scorer implementation and new parity fixtures.

## 8. Error handling

* Any exception while loading the asset or parsing the model: log it once, keep `model = null`, use the rule engine.
* Any exception, `null` result, or non-finite `logit` while scoring a candidate: score that candidate with the
  existing rule path. Never let the model crash Smart Generate or Quick Swap.
* No retries and no network: the asset is local.

## 9. How to integrate (recommended design)

Keep `OutfitEngine`'s public API (`recommend`, `rankAlternatives`, `OutfitRecommendation.score: int`, top-3,
de-duplication, outerwear logic) unchanged. Add an optional dependency:

```dart
const OutfitEngine({this.compatibility}); // CompatibilityModel? compatibility
```

Inside `_scorePieces`, keep every item-level term (season, occasion/style, preferred styles, weather) and the
outerwear bonus. Replace **only** the pairwise colour term:

```dart
// before: for each pair  score += _colorScore(a.color, b.color);
final result = compatibility?.scoreNormalized(normalizedPieces);
if (result != null && result.logit.isFinite) {
  score += (lambda * result.logit).round();   // lambda = model_metadata.recommended_hybrid_lambda (16)
} else {
  // unchanged fallback: original _colorScore pair sum
}
```

* `lambda = 16` was chosen on the validation split from a grid capped at 16. That cap is a product choice: one logit unit
  (≈16 points) outweighs one occasion match (+8). On test, this hybrid scores AUC 0.665 [0.623, 0.706] and 47.5%
  pick-missing, against 0.498 and 25.6% for the current engine.
* Normalize each wardrobe item once per `recommend` call (`Map<String id, NormalizedItem>`), then call
  `scoreNormalized`. Measured on desktop: 2,880 candidates in 5.9 ms (AOT) with cached normalization, 166 ms
  without caching.
* Gate it behind a flag (for example `useLearnedCompatibility`) so the demo can switch engines.
* Optional later improvement: `recommend` currently chooses outerwear with `_itemScore` alone. Letting the model
  pick among outerwear options means scoring every base with each outerwear option. Measure before shipping.

## 10. Fallback to the existing OutfitEngine

| Condition | Result |
|---|---|
| asset missing, invalid JSON, wrong schema | `compatibility == null`; behaviour identical to today's engine |
| scoring a candidate fails | that candidate uses `_colorScore` (today's rule) |
| feature flag off | today's engine |

Existing unit tests of `OutfitEngine` must still pass with `compatibility: null`.

## 11. Quick Swap scoring

`rankAlternatives` already calls `_scorePieces` for each same-category replacement, so it picks up the model
through section 9 without new code. Requirements:

* Candidates are only owned items of the same category, as today.
* The score must not depend on item order. The scorer sorts by category, and `parity_examples.json` includes
  `edge_reordered` to prove it.
* Ties keep today's id tie-break.
* Offline proxy: pick-the-missing-item is exactly this task: 50.7% for the model, 25.6% for the current engine
  (25% = random).

## 12. Python-vs-Dart parity tests (required before merging)

1. Copy the model asset as above. The Flutter test reads `ml/artifacts/parity_examples.json` in place (no second copy)
   and asserts that `assets/ml/model_v1.json` and the app's scorer are identical to the `ml/` versions.
2. Add a Flutter unit test that, for every example:
   * builds `CompatibilityItem`s from `items` (keys `category`, `color`, `style`, `subcategory`, `name`);
   * if `expected.error` exists, asserts `score(...) == null`;
   * otherwise asserts the normalized items equal `expected.normalized` exactly, and every feature,
     `logit` and `score` is within `tolerance` (`1e-9`) of the expected value.
3. Add tests that a wrong `schema_version` throws `FormatException` and that the engine falls back to rules.
4. Reference run (already passing): `cd ml/dart_reference && dart run bin/parity_check.dart`. It reports 274 checked,
   0 failures, and a max difference of 0.0 under both the Dart VM and an AOT build.
5. When the model is retrained, regenerate both JSON files with the pipeline and re-run the tests. Never edit them by hand.

## 13. Minimal worked example

From `artifacts/worked_example.json`. The demo items Navy Coat, White Shirt, Beige Chinos and Brown Loafers are
passed in that (unordered) order:

```json
{
  "input_items": [
    {"category": "outerwear", "color": "Navy",  "style": null, "subcategory": "Navy Coat",    "name": "Navy Coat"},
    {"category": "tops",      "color": "White", "style": null, "subcategory": "White Shirt",  "name": "White Shirt"},
    {"category": "bottoms",   "color": "Beige", "style": null, "subcategory": "Beige Chinos", "name": "Beige Chinos"},
    {"category": "shoes",     "color": "Brown", "style": null, "subcategory": "Brown Loafers","name": "Brown Loafers"}
  ],
  "step1_normalized_and_ordered": [
    {"category": "tops",      "color": "white", "style": "unknown", "subtype": "shirt"},
    {"category": "bottoms",   "color": "beige", "style": "unknown", "subtype": "trousers"},
    {"category": "outerwear", "color": "navy",  "style": "unknown", "subtype": "coat"},
    {"category": "shoes",     "color": "brown", "style": "unknown", "subtype": "loafers"}
  ],
  "step2": "6 pairs; e.g. color[white][beige] = 0.041981, color[white][navy] = -0.147062 -> color_pmi_mean, color_pmi_min, ...",
  "step3": "17 features -> z_i = (x_i - mean_i) / scale_i -> contribution_i = coefficient_i * z_i",
  "step4": "logit = intercept + sum(contribution_i)",
  "step5": "score = sigmoid(logit)"
}
```

The full file lists every pair value, all 17 `x`, `z` and contribution values, the logit and the score, so a
port can be debugged one step at a time.

## 14. What not to do

* Do not call Gemini or any API during Smart Generate; the model is fully local.
* Do not add Python, TFLite or native ML plugins; the scorer is plain Dart.
* Do not hand-edit `model_v1.json` or the parity file; retrain instead.
* Do not use this model in a commercial release (CC BY-NC 4.0 training data; see `licensing.md`).
