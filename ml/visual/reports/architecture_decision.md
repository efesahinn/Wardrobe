# Architecture decision

> **Update 2026-12-22:** the decision was revisited on real Polyvore images; see
> `polyvore_v3_womenswear_report.md`. On images the **pairwise** head beat
> set_pool on validation and test, and explicit colour or metadata inputs did
> not add measurable value, so v3 uses image embedding + slot with the pairwise
> head. The FashionStylist text-proxy findings below are kept for history.

## Options compared

| Option | What it is | Evidence here | Verdict |
|---|---|---|---|
| A. Current metadata model | PMI pair tables + logistic regression over 17 features (`model_v1.json`) | Test AUC 0.705, FITB 50.7% on FashionStylist | **Keep as fallback and as a fusion input.** It cannot see images, and it is near chance on items without typed attributes. |
| Similarity only | mean cosine of item embeddings | AUC 0.589, FITB 39.2% on the same test (text embeddings) | **Rejected.** Items that go together are not items that look alike. |
| **B. Frozen encoder + light head (set_pool)** | per-item embedding + slot token → small MLP → masked mean and max pooling → MLP → logit | Text proxy: test AUC 0.783 (seed mean 0.767), FITB 56.7%; fusion with A: 0.799 / 57.7% | **Recommended.** Best validation AUC, cheapest, order-free, 2–5 items. |
| C. Category-aware pairwise head | same item encoder, MLP on every item pair (product, absolute difference), mean over pairs | Val AUC 0.741 vs 0.754 for B; test seed mean 0.760 vs 0.767 | **Kept in code as the alternative.** Within noise of B, but O(N²) work per outfit. Re-check on Polyvore where outfits are larger. |
| Small set transformer | 2 self-attention layers with a summary token, no positions | Val AUC 0.688, one seed collapsed to 0.618; 1.25M parameters | **Not justified at this data size.** Re-check on Polyvore (tens of thousands of outfits); the experiment runs it automatically. |
| Fine-tuning the encoder | train the image tower end to end | not attempted | **Not now.** Needs a GPU and much more data, risks forgetting, and multiplies the on-device model size question. |

All heads are permutation-invariant and take outfits of 2 to 5 items with a
padding mask (tested in `tests/test_models.py`).

## Recommendation

1. **Encoder:** TinyCLIP ViT-40M/32 (LAION-400M), frozen, int8 ONNX (45 MB,
   13 ms per image on one CPU thread here). Preprocessing: white padding to a
   square, provisional until the Polyvore validation run compares it with
   centre crop. FashionCLIP is the next candidate to test where Hugging Face
   is reachable.
2. **Head:** set_pool, 332k parameters (1.3 MB), trained on cached embeddings
   with per-epoch redrawn negatives (random, single swap, same-fine-category
   swap) and a BCE + ranking loss.
3. **Scoring in the app:** late fusion `0.8 · z(visual) + 0.2 · z(v2 learned)`
   as a re-ranker after Smart Generate v2's own filtering and before its
   diversity step; fall back to v2 on any problem (`integration_contract.md`).

## Training data plan

| Stage | Data | Purpose |
|---|---|---|
| 1 | Polyvore Outfits, **disjoint** split, app-shape projection | train and select the head on images (item-disjoint test) |
| 2 | Polyvore official disjoint compatibility and FITB questions | comparability with published work, all items including accessories |
| 3 | EVALUATION3 (if the AiDLab terms allow and access is granted) | does the score separate Good from Bad human ratings |
| 4 | About 300 of the owner's own photographed looks (consent, kept local) | final test on real user photos, menswear included |

FashionStylist stays the comparison set for the metadata model; it cannot
train a visual model because it has no public images.

## Risks to watch on real images

* **Shortcuts:** Polyvore items are mostly product cut-outs on white; user
  photos are not. The slot-only and shuffled-label controls are built in; add
  a "background only" check by masking the garment if the visual head beats the
  metadata model by a surprising margin.
* **Menswear:** Polyvore is mostly womenswear. The text proxy showed no AUC
  gain on FashionStylist menswear (40 outfits). Report the keyword-menswear
  subset separately and do not ship if menswear is worse than v2.
* **Label noise:** random negatives are sometimes good outfits; the
  same-fine-category swap is the most meaningful test, and EVALUATION3's
  human grades are the better judge.
* **Licensing:** a head trained on Polyvore is for academic use; a commercial
  release would need other training data (`licensing.md`).
