# Integration contract: Smart Generate v3 visual re-ranker (v3, 2026-12-22)

Status: **prepared, not integrated.** Nothing in the Flutter app, SQLite,
Smart Generate v2, `model_v1.json`, the demo wardrobe or user data has been
changed. This document fixes the interface for a later, separate integration
change. Evidence: `polyvore_v3_womenswear_report.md` (model quality),
`results/export_v3.json` (export, parity, operators, latency),
`results/export_v3_e2e.json` (photo-to-score check with the int8 encoder),
`results/visual_model_manifest_v3.json` (manifest).

Produce the files with `python -m visualml.export_v3` (uses the saved
`cache/v3/chosen_head.pt`; no training). They are written to
`ml/visual/artifacts/onnx/v3/` and are git-ignored.

## 1. Assets to bundle in the app

| Bundle | File | Bytes | SHA-256 |
|---|---|---|---|
| **yes** | `encoder_tinyclip-vit40m32-laion400m.int8.onnx` | 45,069,026 | `8c9b788d5872102e68fd41af56b99e3472ab6d4a178abba38543db70e3c741fd` |
| **yes** | `head_pairwise_v3.onnx` | 1,338,316 | `6d868c87c595084c3d16620f1a1649cd31655c380de4bbe51a57390068885114` |
| **yes** | `visual_model_manifest.json` (copy of `results/visual_model_manifest_v3.json`) | 3,941 | `8e656922d8b8b311f76fb5b3dc42c905c9972f8730e4476bc7916111f756ec00` |
| only with ONNX Runtime Mobile *minimal* builds | `ort/encoder_tinyclip-vit40m32-laion400m.int8.ort`, `ort/head_pairwise_v3.ort`, `ort/required_operators_and_types.config` | 45,126,904 + 1,356,040 | `bd550d76…`, `55c392a5…` |
| no | `encoder_tinyclip-vit40m32-laion400m.onnx` (fp32 reference, 159 MB) | | `6b4e4b16…` |
| no | anything from Polyvore (images, embeddings, metadata), colour features, caches | | |
| later | precomputed embeddings of the future womenswear demo wardrobe (512 × 4 bytes per item) | | |

Total added to the app: about **46.4 MB**. Option: download once on first use,
verify the SHA-256 values above, then run fully offline.

**Licence gate.** The head was trained on Polyvore, whose terms are academic /
non-profit only. Bundling it is fine for the capstone build. It must not go
into a commercial store release until the head is retrained on data with
commercial rights. The encoder weights are MIT (TinyCLIP).

## 2. Pipeline

```
photo file ──► preprocessing (pad-white-224-bicubic-v1) ──► int8 encoder ──► 512-d embedding ──► cache (once per photo)
                                                                                                    │
Smart Generate v2 candidates (rules, filters) ──► gather cached embeddings ──► pairwise head ──► logit ──► re-rank ──► v2 diversity step
```

### 2.1 Preprocessing (must match exactly)

1. Decode the stored photo; apply the EXIF orientation tag.
2. Flatten transparency onto white (255, 255, 255).
3. Pad the shorter side with white to a centred square (no cropping).
4. Resize to 224 × 224, bicubic.
5. Scale to [0, 1], subtract mean `[0.48145466, 0.4578275, 0.40821073]`,
   divide by std `[0.26862954, 0.26130258, 0.27577711]`, layout NCHW float32.

Parity test for the Dart port: the synthetic image
`ml/visual/tests/fixtures/parity_input.png` run through the int8 encoder must
give cosine ≥ 0.99 with `embedding_onnx_int8` in
`results/preprocess_parity_fixture.json`.

### 2.2 Encoder

| | |
|---|---|
| Input | `image`: float32 `[n, 3, 224, 224]` |
| Output | `embedding`: float32 `[n, 512]`, already L2-normalized |
| Opset | ai.onnx 17; int8 via `DynamicQuantizeLinear` + `MatMulInteger` (standard ops) |

### 2.3 Head

| Tensor | Type | Shape | Meaning |
|---|---|---|---|
| `items` | float32 | `[batch, n_items, 512]` | cached embeddings of the outfit's garments, zero rows for padding |
| `slots` | int64 | `[batch, n_items]` | 1 tops, 2 bottoms, 3 dresses, 4 outerwear, 5 shoes; 0 padding |
| `mask` | bool | `[batch, n_items]` | true for real garments |
| `logit` | float32 | `[batch]` | higher = more compatible; not a probability |

* `batch` and `n_items` are dynamic; 2–5 garments per outfit. Garment order
  does not matter.
* Accessories are not scored, the same as in v2.
* App category → slot: tops → 1, bottoms → 2, dresses → 3, outerwear → 4,
  shoes → 5, accessories → not sent.
* Opset ai.onnx 17. Operators: Abs, Add, And, Cast, Clip, Concat, Constant,
  ConstantOfShape, Div, Equal, Erf, Expand, Gather, LayerNormalization,
  MatMul, Mul, ReduceSum, Reshape, Shape, Squeeze, Sub, Trilu, Unsqueeze,
  Where.

## 3. ONNX Runtime requirements

* Both `.onnx` files load and run in **ONNX Runtime 1.20.1** (tested
  end-to-end on real photos) and 1.32.0 (export environment). Opset 17 needs
  ONNX Runtime ≥ 1.13.
* The ORT-format files (`.ort`) were produced by ONNX Runtime 1.32's converter
  with `Fixed` optimization. They load in 1.20.1 as well. They contain
  `com.microsoft` fused kernels:
  * BiasGelu
  * DynamicQuantizeMatMul
  * FusedMatMul
  * Gelu
  * MatMulIntegerToFloat
  * SkipLayerNormalization

  Use them only with a full ONNX Runtime Mobile package, or with a custom
  build from `required_operators_and_types.config`.
* **Recommended:** bundle the `.onnx` files with the standard
  `onnxruntime-android` / `onnxruntime-objc` packages, through a Flutter
  binding such as `flutter_onnxruntime` or `onnxruntime` on pub.dev. Choose
  the binding at integration time after checking its ONNX Runtime version,
  licence and maintenance.

## 4. Embedding cache (proposed future SQLite table; not created now)

```sql
CREATE TABLE item_embeddings (
  item_id       INTEGER NOT NULL REFERENCES clothing_items(id) ON DELETE CASCADE,
  encoder_id    TEXT    NOT NULL,   -- "tinyclip-vit40m32-laion400m"
  preprocess_id TEXT    NOT NULL,   -- "pad-white-224-bicubic-v1"
  model_file_sha256 TEXT NOT NULL,  -- encoder file hash (int8 and fp32 differ)
  image_sha256  TEXT    NOT NULL,   -- hash of the stored photo file
  vector        BLOB    NOT NULL,   -- 512 float32, little-endian (2,048 bytes)
  created_at    TEXT    NOT NULL,
  PRIMARY KEY (item_id, encoder_id, preprocess_id)
);
```

* Compute an embedding when a garment is added or its photo changes, in a
  background isolate, never on the UI thread.
* An embedding is valid only while the photo hash and the encoder hash match
  the manifest.
* A new head version does **not** invalidate embeddings. A new encoder or
  preprocessing id does: re-embed in the background, oldest first.
* Deleting a garment deletes its embedding. Embeddings never leave the device.
* Cost: about 2 KB per garment. Encoding took 10.8 ms per image (int8, 1
  thread) and 8 ms per image (batch 32, 4 threads) on desktop CPUs, plus
  decode and resize. Phone timing still has to be measured.

## 5. Scoring inside Smart Generate (re-ranker; v2 is kept)

1. v2 builds and filters candidates exactly as today. Occasion, season,
   outerwear and diversity rules are unchanged and owned by their developer.
2. If the visual model is enabled and healthy, all surviving candidates are
   scored in one batch.
3. Score mixing: `alpha · z(visual) + (1 − alpha) · z(v2_learned)`.
   * `z(visual) = (logit − (−1.081)) / 2.534`, using the calibration in the
     manifest (womenswear validation, n = 8,207).
   * v2's score is z-scored with its own statistics.
   * Start with `alpha = 0.5`. Fix the value with the planned womenswear demo
     preference test; it has not been tuned yet.
4. v2's diversity step runs on the re-ordered list as now.

Head cost (ONNX Runtime, 1 CPU thread, inputs already gathered):
| Candidates | Head time |
|---|---|
| 1 | 0.09 ms |
| 100 | 5.8 ms |
| 1,000 | 79 ms |
| 5,000 | 404 ms |

## 6. Fallback to Smart Generate v2

| Situation | Behaviour |
|---|---|
| Feature flag off (default), files missing, or SHA-256 mismatch | v2 only, silently |
| Manifest `schema` not `wardrobe-visual-model-manifest/1` | v2 only |
| Any candidate garment has no valid embedding yet | v2 only **for the whole request**; queue the missing embeddings |
| Session creation or inference throws | v2 only; disable the visual model for the app session; log the error class only |
| Scoring exceeds 300 ms | return v2's ranking; finish in the background for next time |
| Low-memory warning | release the encoder session; head-only scoring of cached embeddings continues |

Fallback order: visual + v2 learned → v2 learned (`model_v1.json`) → rules.

## 7. Verified so far

| Check | Result |
|---|---|
| Head PyTorch vs ONNX, all 80,980 clean test examples + 31,273 FITB questions | max abs logit diff 1.1e-5; identical metrics (max diff 1e-8); same FITB choice in 100% |
| Variable size and padding (2, 3, 4 garments; padded to 5) | max diff 5.7e-6 |
| Garment order | max diff 7e-7 |
| **End-to-end on real photos**: 1,000 womenswear test outfits, 8,839 photos decoded from the dataset; preprocessing → int8 encoder → ONNX head, ONNX Runtime only | AUC 0.797 vs 0.805 with fp32 embeddings (−0.008, 95% CI [−0.012, −0.004]); FITB 64.6% vs 65.9% (−1.3 points, CI [−3.0, +0.8]); same top choice in 87.4%; logit correlation 0.967 |
| Gate "int8 within 0.02 AUC of fp32" | **passed** (−0.008) |

## 8. Gates still open before enabling

1. Dart preprocessing parity on the fixture (cosine ≥ 0.99).
2. On-device latency and memory on the lowest supported phone.
3. Womenswear demo-wardrobe preference test (v3 re-rank vs v2); also fixes `alpha`.
4. Real user wardrobe photos (domain gap from Polyvore product cut-outs).
5. Licence: retrain the head on commercially usable data before a commercial release.
