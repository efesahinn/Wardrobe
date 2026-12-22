# Smart Generate v3: visual compatibility on real Polyvore images (womenswear-first)

Date: 2026-12-22. Raw numbers: `results/polyvore_v3_final.json` (test),
`results/polyvore_v3_search.jsonl` and `results/polyvore_v3_womenswear_selection.json`
(validation). Data cleaning and segments: `data_cleaning_v3.md`.

## Summary

* A frozen TinyCLIP image encoder plus a small **pairwise** compatibility
  head, trained on 13,344 cleaned Polyvore outfits, reaches on the clean,
  item-disjoint **womenswear test set (10,201 outfits)**: AUC **0.789**
  [0.785, 0.793], fill-in-the-blank **65.5%** [64.5, 66.4] (chance 25%),
  FITB with same-type candidates **59.9%**, colour-only FITB (same garment
  type, different colours) **63.7%**.
* It does **not** prefer monochrome outfits: in colour-FITB it picks the
  candidate closest in colour to the rest of the outfit 49.4% of the time,
  the real answer is that candidate 49.6% of the time. A "matching colours are
  good" rule picks it 82.6% of the time and scores only 40.9%.
* **Explicit colour features did not add measurable value** on top of the
  image embedding (validation and test differences within noise), so the
  selected model uses the image embedding only. The colour features remain
  useful as a diagnostic.
* Polyvore metadata is weak (titles on 30% of items), so a metadata-only model
  is near chance on same-type and colour swaps (AUC 0.51–0.52). The image
  model is far ahead on the same examples (+0.19 AUC, +28 FITB points).
* What this measures: whether the model recognises the outfit a Polyvore user
  actually composed among plausible alternatives. Polyvore outfits are
  user-made, not curated by stylists, and no human quality ratings were
  available, so these numbers are **observed compatibility, not verified
  aesthetic quality**.

## 1. Data

| | train | valid | test |
|---|---|---|---|
| Clean outfits | 13,344 | 1,350 | 10,435 |
| of which womenswear | 12,997 | 1,061 | 10,201 |
| menswear / mixed / neutral | 32 / 121 / 194 | 18 / 79 / 192 | 29 / 47 / 158 |

Leakage handling (garment identity by id, identical bytes and verified
near-duplicates; 1,279 validation and 276 test outfits removed), the
minority re-split and the segment rules are in `data_cleaning_v3.md`. All
training data was used at its natural distribution, including neutral and
mixed outfits; nothing was removed for not being labelled womenswear.

## 2. Model and training configuration

| | |
|---|---|
| Encoder | TinyCLIP ViT-40M/32 (LAION-400M), frozen, ONNX fp32 on the owner's machine; embeddings cached once per garment |
| Preprocessing | `pad-white-224-bicubic-v1` |
| Head | **pairwise**: per-garment MLP (embedding + slot token) → MLP over every garment pair (product and absolute difference) → mean over pairs; 331,777 parameters, 1.33 MB |
| Inputs | image embedding + slot only (colour and metadata variants tested, not selected) |
| Loss | BCE + 0.5 × pairwise ranking (softplus) |
| Training negatives, per outfit and epoch | random_all, one_swap, same-type, colour-changed, type swap, formality swap (one each), redrawn every epoch from the training split |
| Sampling | natural distribution |
| Optimiser | AdamW, lr 3e-4, weight decay 0.01, 64 outfits per batch, early stopping on validation (patience 4), best epoch 4 |
| Seeds | 3 (test AUC 0.789 / 0.784 / 0.785) |

### How it was selected (validation only)

16 configurations were compared in four stages (heads × inputs, losses,
sampling, negatives). The original rule averaged seven validation metrics
plus FITB on the minority segments. After the product decision of
2026-12-22 (first release targets women), selection was redone **on
validation only, before the test set had been scored**: every saved
checkpoint was re-scored on the 1,061 womenswear validation outfits with the
same seven metrics (FITB slot / same-type / colour; AUC overall / same-type /
colour-changed / type swap). Four configurations were within 0.003 of the best
(0.5541); by the pre-set tie rule the simplest one was kept: image only,
pairwise head (0.5520). With the old rule the choice would have been the same
head with colour features; on test the two differ by less than 0.005.

Validation findings that shaped the choice (womenswear selection value):

| Comparison | Result |
|---|---|
| pairwise vs set_pool (same inputs) | pairwise better in every pairing (+0.014 to +0.019) |
| + explicit colour | +0.004 (standard negatives), +0.001 (hard negatives): within noise |
| + metadata (fine category, colour word) | −0.018 to −0.019: hurts |
| losses: combined / listwise / bce / rank | 0.5541 / 0.5538 / 0.5491 / 0.5460; listwise has the best FITB but lower AUC |
| sampling: natural / moderate / balanced | 0.5541 / 0.5498 / 0.5032; balancing toward the tiny menswear set hurt everyone, including the minority segments |

## 3. Womenswear test results (primary)

Same 10,201 outfits and the same negatives / questions for every row.

| Scorer | AUC | FITB slot | FITB same type | FITB colour | MRR | NDCG |
|---|---|---|---|---|---|---|
| **Selected: image, pairwise** | **0.789** | **65.5%** | **59.9%** | **63.7%** | 0.802 | 0.852 |
| Image + colour features, pairwise | 0.786 | 65.1% | 59.7% | 64.2% | 0.799 | 0.850 |
| Image, set_pool | 0.775 | 63.9% | 57.5% | 61.7% | 0.790 | 0.844 |
| Text embedding of titles (same head) | 0.715 | 52.4% | 46.4% | 46.7% | 0.717 | 0.789 |
| Colour features only | 0.690 | 50.0% | 48.4% | 55.2% | 0.699 | 0.775 |
| Metadata only, PMI + logistic (Polyvore fields) | 0.599 | 37.7% | 27.7% | 27.7% | 0.559 | 0.670 |
| Chance | 0.500 | 25% | 25% | 25% | | |

Intervals (selected model, outfit bootstrap): AUC [0.785, 0.793]; FITB slot
[64.5, 66.4]; same type [59.0, 60.8]; colour [62.7, 64.7].

### By difficulty of the negative (AUC, real outfit vs one changed garment)

| Negative | n | Selected | Metadata only | What it tests |
|---|---|---|---|---|
| random_all | 10,201 | 0.873 | 0.669 | sanity |
| one_swap (any garment of the slot) | 10,201 | 0.789 | 0.605 | general |
| type swap (different garment type) | 10,201 | 0.798 [0.793, 0.804] | 0.625 | garment-type compatibility |
| same type, any colour | 10,201 | 0.741 [0.736, 0.746] | 0.514 | style / shape / colour within a type |
| same type, colour ≥ 40 ΔE away | 10,198 | 0.770 [0.764, 0.776] | 0.520 | colour |
| same type, colour within 12 ΔE (control) | about 10,000 | 0.680 | 0.513 | should be hard; see below |
| formality swap (heuristic lists) | 7,651 | 0.895 | 0.776 | formal ↔ athletic conflicts |
| season swap (keyword heuristic) | 528 | 0.792 [0.775, 0.808] | 0.745 | coat with shorts |

The colour-matched control (0.680) shows the model also uses non-colour
detail of the exact garment (shape, material, print, photo style), not colour
alone. Formality and season swaps use documented heuristic category / keyword
lists and were also among the training negatives, so they show the model
learned those conflicts, not that the heuristics are right.

### Garment slot (FITB slot, all test outfits)

shoes 69.0%, dresses 65.2%, tops 64.3%, outerwear 63.6%, bottoms 61.4%
(metadata only: 33–39%).

## 4. Colour harmony findings

| Colour-FITB diagnostic (10,411 questions) | Picks the candidate closest in colour to the outfit | Picks a neutral garment | FITB when the right answer is chromatic (4,602 questions) |
|---|---|---|---|
| Real answers | 49.6% | 55.8% | |
| Selected model | 49.4% | 53.2% | 63.8% |
| Image + colour features | 51.9% | 54.3% | 63.6% |
| Colour features only | 57.1% | 55.0% | 54.2% |
| "Matching colours" rule (untrained) | 82.6% | 62.5% | 40.9% (all questions) |

* The selected model does not fall into the old monochrome failure mode, and
  does not win by choosing neutrals: it is as accurate when the right answer
  is a chromatic garment (63.8%) as overall (63.7%).
* The explicit colour vector (CIELAB, dominant colours, palette, texture)
  carries real information (colour-only model: 55% colour-FITB, AUC 0.69), but
  the CLIP embedding already contains it; adding it moved results by less than
  half a point. The colour-only model and the colour+image model lean slightly
  toward similar colours; the image-only model does not.

## 5. Shortcut checks

* Slot-only control (garments hidden, only their slots visible): AUC 0.498,
  FITB 25.0%. Shuffled-label control: AUC 0.488, FITB 24.1%.
* Leakage: on the 254 test outfits removed for sharing a garment with training,
  the model scores AUC 0.795 / FITB 64.2%, close to the clean set; on this
  test split leakage inflation is small, but on validation 53% of outfits
  would have been leaky.
* **Photo-style risk (qualitative).** The top-ranked test outfits often pair
  items photographed in the same way (several on-hanger shots from the same
  kind of shop, matching dress and shoe colours), and the lowest-ranked often
  contain a lifestyle photo with a person in it. Part of the score may come from
  photo style co-occurring within Polyvore outfits. This cannot be separated
  without user photos; it is the main risk for the app, where every garment is
  a user photo.

## 6. Other segments (secondary, small samples)

| Test segment | Outfits | AUC [95% CI] | FITB slot [95% CI] |
|---|---|---|---|
| Womenswear | 10,201 | 0.789 [0.785, 0.793] | 65.5% [64.5, 66.4] |
| Neutral / unknown | 158 | 0.780 [0.750, 0.809] | 67.7% [60.0, 74.7] |
| Mixed | 47 | 0.785 [0.740, 0.838] | 63.8% [48.9, 77.0] |
| Menswear | 29 | 0.823 [0.746, 0.883] | 65.5% [44.8, 81.8] |

Menswear has 29 test outfits and 32 training outfits; no conclusion about
menswear quality can be drawn. The architecture is gender-neutral (no gender
input, no user declaration), so menswear can be added with menswear data.

## 7. Comparison with the existing model

* Smart Generate v2's `model_v1` needs FashionStylist style tags that Polyvore
  does not have, so it cannot be scored on these examples. The closest
  equivalent, a PMI + logistic model on Polyvore's own fields, is the
  "metadata only" row above.
* The earlier FashionStylist numbers (LR 0.705, hybrid 0.665, text proxy
  0.783) come from a different dataset and protocol and are **not comparable**
  with anything in this report.
* Text embeddings of the same garments (TinyCLIP text tower on titles) reach
  0.715 AUC versus 0.789 for images on identical examples: the visual signal is
  real, measured on real images.

## 8. Size and speed

Head 1.33 MB (332k parameters); scoring 1,000 candidate outfits took 70 ms on
one CPU thread in PyTorch (pairwise; set_pool is about 2× faster). Encoder:
the int8 ONNX file from `encoder_evaluation.md` (45 MB, about 13 ms per photo,
once per garment). No colour vector is needed at inference for the selected
model.

## 9. Visual examples

Contact sheets are rendered on the owner's machine from the local images
(`ml/visual/cache/sheets/v3_*.png`, not committed): highest and lowest real
outfits, model vs metadata disagreements, colour-decided questions, colour
mistakes, garment-type and formality swaps, and the menswear/mixed ranking.
Specs with item ids and scores are produced by `final_v3.py`.

## 10. Limitations

1. **No human quality labels.** Polyvore is user-generated; "real outfit" is
   not "good outfit". EVALUATION3 (human-graded) was not obtained.
2. **Product photos, not user photos.** 78% of Polyvore images are cut-outs on
   white. Performance on wardrobe photos taken by users is unknown and the
   photo-style shortcut above may not transfer.
3. Swap negatives are noisy: some swapped outfits are good outfits.
4. Formality and season conflicts use hand-written heuristics.
5. Menswear is not measurable with Polyvore.
6. Polyvore was collected before the site closed in 2018; later style
   trends are not represented.
7. Polyvore is for academic, non-profit research use; weights trained on it
   should not ship in a commercial release without clarifying the terms
   (`licensing.md`).

## 11. Recommended next steps

1. Build the separate **womenswear demo wardrobe** (own or licensed product
   photos, not Polyvore images), and run a blind preference test: v2 vs v3
   ranked outfits, 20–30 target users, the sample-size plan from the earlier
   research report.
2. Collect about 300 womenswear looks photographed in real wardrobes as the
   final test set; check the photo-style risk there.
3. Request EVALUATION3 (human Good/Normal/Bad labels) for a calibration and
   quality-check stage.
4. For a commercial release, retrain the head on data with commercial rights.
5. Integrate behind a flag as a re-ranker after v2's rules
   (`integration_contract.md`); v2 stays the fallback.
