# Experiment: new heads vs the current model on the same FashionStylist test set

**Read this first.** FashionStylist has no garment photographs in its public
repository, so this experiment uses CLIP **text** embeddings of each item's own
annotation (title, raw colour, raw style) in place of image embeddings. It
tests the head architecture, the training code and the evaluation code on
real human-composed outfits, and it compares against the current model on
exactly the same examples. **It does not show that a visual model works.**

Raw numbers: `results/fashionstylist_text_proxy.json`. Re-run:
`python -m visualml.fashionstylist_experiment` (about 4 minutes on 2 CPU cores).

## Setup

| | |
|---|---|
| Outfits | Adult FashionStylist looks projected onto the app shape: train 484, val 104, test 104 (seed 42). Built by importing `ml/src` read-only, so the split, the test negatives and the FITB questions are the ones `ml/src/run_pipeline.py` builds. |
| Test set | 386 examples (104 real outfits; negatives: 104 random_all, 103 one_swap, 75 hard_style) and 383 FITB questions with 4 candidates each |
| Item embedding | TinyCLIP ViT-40M/32 text tower, 512-d, frozen. Input: `"<title>; colour: <raw colour>; style: <raw style>"`, the same raw fields the current model turns into colour / style / subtype keywords |
| Heads | set_pool (mean + max pooling, 332k parameters), pairwise (category-aware pair MLP, 332k), set_transformer (2 layers, 1.25M); slot token per item; 3 seeds each |
| Training negatives | redrawn every epoch from the training split: random_all, one_swap, one_swap with the same subtype |
| Choices made on validation only | head type, early-stopping epoch, fusion weight (alpha = 0.8 on the new head, picked by validation AUC) |
| Baselines | the selected logistic regression (`full` features, C = 3.0) and the hybrid (engine context + LR points, lambda from `ml/`), both re-fitted by the same code as `ml/src`; the hybrid uses the Python port of OutfitEngine because the Dart SDK is not installed here |

**Baseline reproduction.** On these examples the LR gives AUC 0.7051 and FITB
50.65%, the hybrid 0.6646 and 47.52%, the rules engine 0.498 and 25.6%:
the same values as `ml/README.md` (0.705 / 50.7%, 0.665 / 47.5%, 0.498 / 25.6%).
Confidence intervals differ in the third decimal from `ml/README.md` because
this package's bootstrap draws different resamples.

## Results (test set, scored once after all choices were fixed)

| Scorer | AUC [95% CI] | FITB [95% CI] | MRR |
|---|---|---|---|
| Rules engine (OutfitEngine) | 0.498 [0.471, 0.525] | 25.6% [22.3, 29.1] | 0.359 |
| Mean pairwise cosine of the embeddings (no training) | 0.589 [0.543, 0.634] | 39.2% [33.8, 44.0] | 0.625 |
| Hybrid (current Smart Generate scoring) | 0.665 [0.620, 0.705] | 47.5% [41.6, 53.6] | 0.667 |
| Logistic regression (model_v1) | 0.705 [0.663, 0.746] | 50.7% [44.3, 57.4] | 0.705 |
| **New head, set_pool, seed 0 (chosen)** | **0.783 [0.748, 0.821]** | **56.7% [51.1, 61.7]** | 0.754 |
| New head, mean over 3 seeds | 0.767 ± 0.011 | 54.5% | |
| **Head + LR, late fusion** | **0.799 [0.766, 0.837]** | **57.7% [52.1, 62.9]** | 0.760 |
| Head + hybrid, late fusion | 0.788 [0.753, 0.825] | 56.9% [51.5, 62.3] | 0.755 |
| Control: slot tokens only (embeddings zeroed) | 0.500 | 25.0% (chance) | |
| Control: shuffled labels | 0.512 | 23.2% | |

Paired outfit-level bootstrap on the same examples:

| Comparison | AUC difference [95% CI] | FITB difference [95% CI] |
|---|---|---|
| Head − LR | +0.078 [+0.029, +0.129] | +6.0 pts [−1.1, +13.0] |
| Head + LR − LR | +0.094 [+0.053, +0.137] | +7.1 pts [+0.5, +13.4] |
| Head − hybrid | +0.119 [+0.073, +0.163] | +9.1 pts [+2.2, +15.7] |

### Ablation: metadata only / embeddings only / both

| | AUC | FITB |
|---|---|---|
| Metadata only (LR) | 0.705 | 50.7% |
| Embeddings only (head) | 0.783 | 56.7% |
| Both (late fusion) | 0.799 | 57.7% |

### By negative type (AUC: real outfits vs that kind of negative)

| Negative | n | LR | Hybrid | Head | Head + LR |
|---|---|---|---|---|---|
| random_all (every item replaced) | 104 | 0.724 | 0.682 | 0.863 | 0.876 |
| one_swap (one item replaced) | 103 | 0.644 | 0.610 | 0.730 | 0.737 |
| hard_style (one item replaced, same subtype, different style) | 75 | **0.763** | 0.716 | 0.747 | **0.779** |

The head's gain comes from random and single swaps. On the hard style swap,
which the LR's style features were designed for, the head alone is slightly
**worse** than the LR; fusion recovers it.

### By slot and by subset

FITB by the slot that was blanked (head / LR): tops 59.2% / 45.6%,
bottoms 54.4% / 57.3%, outerwear 58.9% / 50.7%, shoes 54.8% / 49.0%.
The head is worse than the LR at choosing bottoms.

| Test subset | Outfits | LR AUC / FITB | Head AUC / FITB | Head + LR AUC / FITB |
|---|---|---|---|---|
| Menswear (FashionStylist Male) | 40 | 0.683 / 45.0% | 0.684 / 52.4% | 0.702 / 51.7% |
| Womenswear (Female) | 64 | 0.729 / 54.3% | 0.848 / 59.4% | 0.855 / 61.5% |

**On menswear the head does not improve AUC** (0.684 vs 0.683); FITB is
higher, but 40 outfits is too few for a firm conclusion either way. Most of
the overall gain comes from womenswear.

### Head types (validation decides; test shown for information)

| Head | Val AUC (3 seeds) | Val FITB | Test AUC, seed mean ± sd | Test FITB, seed mean |
|---|---|---|---|---|
| set_pool | 0.754 (0.778, 0.731, 0.753) | 58.3% | 0.767 ± 0.011 | 54.5% |
| pairwise | 0.741 (0.761, 0.725, 0.737) | 55.8% | 0.760 ± 0.018 | 56.3% |
| set_transformer | 0.688 (0.715, 0.618, 0.730) | 45.4% | 0.708 ± 0.057 | 46.1% |

The transformer is worse and unstable across seeds on 484 training outfits,
so it is not justified at this data size. set_pool and pairwise are within
noise of each other; set_pool is cheaper (one pass per item rather than one per
pair).

**Disclosure.** An earlier run of the same script stopped training at 40
epochs (several seeds were still improving) and broke the set_pool/pairwise
tie by name, which selected pairwise (test AUC 0.784, FITB 60.8%). I then
raised the epoch cap to 80 with patience 8 and made the tie-break "least
complex head first". Both changes were motivated by validation behaviour, but
they were made after that run's test numbers had been printed. Both runs put
the head at about 0.78 AUC, so the conclusion does not depend on the change.

## Shortcut and sanity checks

* The slot-only control is at chance (AUC 0.500, FITB 25%), so the head is not
  winning from which categories an outfit contains; negatives keep the slot
  pattern by construction.
* The shuffled-label control is near chance (test 0.512, validation 0.527), so the training loop does
  not leak labels.
* Similarity is not compatibility: scoring an outfit by the mean cosine
  similarity of its item embeddings, with no training, reaches only AUC 0.589
  and FITB 39.2%, well below both the trained head and the LR.
* The whole experiment is deterministic on CPU: two separate runs of the final
  configuration produced identical numbers.
* Seeds move test AUC by about ±0.01; the chosen seed was the best of three on
  validation and also the best on test, so the seed mean (0.767) is the less
  optimistic figure.
* Qualitative check (`results/...json` → `qualitative`): the top real outfits
  are coherent ("white loose wide-leg trousers, black long wool coat, black
  loafers, white shirt"); the lowest real outfits are deliberately contrasting
  styling (ethnic-pattern fleece vest with metal-embellished thong sandals).
  The highest-scoring negatives are plausible outfits, which shows the label
  noise in random negatives: a swapped outfit is not necessarily a bad one.

## What this does and does not show

* Shows: the training and evaluation code works on real outfit labels; a
  frozen CLIP-space embedding of a garment's description plus a small head
  beats the hand-made PMI features on the same test examples (AUC), and
  fusing the two is the best scorer measured here.
* Does not show: that **image** embeddings do the same. Images carry fit,
  texture and exact colour that text does not, but also background and photo
  style, which can be shortcuts. That test needs Polyvore (or the owner's own
  photos) and is fully scripted (`polyvore_experiment.py`).
* Does not show: a menswear improvement in AUC (40 outfits, no gain).
* The test set is small (104 outfits); the intervals above are wide.
