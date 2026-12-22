# Integration contract: visual compatibility scoring in Wardrobe+ (proposal)

Status: **proposal only.** Nothing in this branch changes the Flutter app,
Smart Generate v2, OutfitEngine, Quick Swap, SQLite, Gemini, the Cloudflare
Worker, `model_v1.json`, clothing photos, demo assets, favourites or wear
history. This document fixes the interface so that a later, separate change
can integrate the model without guessing.

The visual model must not be switched on until it passes the gates in
section 10 on real image data. The only real-data evidence so far is the
text-proxy experiment (`experiment_fashionstylist_text_proxy.md`).

## 1. Components

| File | Purpose | Format | Size (measured) |
|---|---|---|---|
| `encoder_<encoder_id>.int8.onnx` | photo → 512-d embedding | ONNX opset 17, dynamic int8 weights | 45.1 MB for TinyCLIP ViT-40M/32 |
| `head_<head>.onnx` | 2–5 embeddings + slots → one logit | ONNX opset 17 | 1.33 MB (v3 selection: pairwise, 332k parameters, image embedding + slot only) |
| `visual_model.json` | manifest (below) | JSON | < 2 KB |

`visual_model.json`:

```json
{
  "model_id": "tinyclip-vit40m32-laion400m+pad-white-224-bicubic-v1+set_pool-<head sha256[:8]>",
  "encoder_id": "tinyclip-vit40m32-laion400m",
  "preprocess_id": "pad-white-224-bicubic-v1",
  "embedding_dim": 512,
  "mean": [0.48145466, 0.4578275, 0.40821073],
  "std": [0.26862954, 0.26130258, 0.27577711],
  "slot_vocab": ["tops", "bottoms", "dresses", "outerwear", "shoes"],
  "head": "set_pool",
  "encoder_sha256": "...", "head_sha256": "...",
  "calibration": {"visual_mean": 0.0, "visual_std": 1.0, "v2_mean": 0.0, "v2_std": 1.0, "alpha_visual": 0.8},
  "trained_on": "...", "evaluated_on": "...", "licence_note": "...",
  "min_app_version": "..."
}
```

`calibration` holds validation-set statistics used to z-score both scores
before mixing (section 6); they come from the training run, never from user data.

## 2. Preprocessing (`pad-white-224-bicubic-v1`)

The app must reproduce `src/visualml/images.py` exactly:

1. Decode the stored photo; apply the EXIF orientation tag.
2. Flatten transparency onto white (255, 255, 255).
3. Pad the shorter side with white to a centred square, so no part of the
   garment is cut off. This is **provisional**: on the CC0 type probe a centre
   crop scored slightly higher (`encoder_evaluation.md`), so the Polyvore
   validation run (`--preprocess pad` vs `--preprocess crop`) decides, and the
   chosen id is written into the manifest.
4. Resize to 224 × 224, bicubic.
5. Convert to float32 in [0, 1], subtract `mean`, divide by `std`, lay out as
   NCHW `[1, 3, 224, 224]`.

Dart image libraries do not resize bit-identically to Pillow, so parity is
tested on the embedding, not on pixels: for the synthetic fixture image
`tests/fixtures/parity_input.png`, the Dart pipeline run through the int8
ONNX file must give an embedding with cosine ≥ 0.99 to `embedding_onnx_int8`
in `results/preprocess_parity_fixture.json` (and ≥ 0.99 to
`embedding_pytorch_fp32` if the fp32 file is used). The int8 and fp32
references differ from each other (cosine 0.962 on this fixture), so a port
must be compared with the reference of the same model file.

## 3. Embedding generation

* When an item is created or its photo changes, compute its embedding in a
  background isolate, never on the UI thread.
* Inputs: the item's local photo file. Output: 512 float32 values, already
  L2-normalized by the ONNX graph.
* Demo-wardrobe items: embeddings can be precomputed at build time and shipped
  as a small asset (88 × 512 × 4 bytes = 180 KB), because the demo images are
  the project's own.
* Measured cost (this workspace, 1 CPU thread, int8 ONNX): 13 ms per image
  plus decode and resize. A phone will differ; measure on the lowest supported
  device before enabling.

## 4. Embedding cache (a later SQLite migration, not part of this branch)

```sql
CREATE TABLE item_embeddings (
  item_id       INTEGER NOT NULL REFERENCES clothing_items(id) ON DELETE CASCADE,
  encoder_id    TEXT    NOT NULL,
  preprocess_id TEXT    NOT NULL,
  image_sha256  TEXT    NOT NULL,
  dim           INTEGER NOT NULL,
  vector        BLOB    NOT NULL,   -- dim float32 values, little-endian
  created_at    TEXT    NOT NULL,
  PRIMARY KEY (item_id, encoder_id, preprocess_id)
);
```

* An embedding is valid only while `image_sha256` matches the current photo
  and `(encoder_id, preprocess_id)` match the installed manifest.
* A new head does **not** invalidate embeddings; a new encoder or a new
  preprocessing id does (re-embed in the background, oldest first).
* Deleting an item deletes its embedding (`ON DELETE CASCADE`); embeddings are
  included in nothing that leaves the device.
* Storage: 2 KB per item (512 × 4 bytes).

## 5. Head input / output

| Tensor | Type | Shape | Meaning |
|---|---|---|---|
| `items` | float32 | [B, N, 512] | item embeddings of B candidate outfits, N ≤ 5 items, zero-padded |
| `slots` | int64 | [B, N] | 1-based index into `slot_vocab`; 0 = padding |
| `mask` | bool | [B, N] | true for real items |
| `logit` | float32 | [B] | compatibility logit; higher is better |

B and N are dynamic. Accessories are not scored (same as v2). An outfit needs
at least 2 scored items. ONNX vs PyTorch: max logit difference 6.7e-6 for 2 to
5 items (`results/fashionstylist_text_proxy.json` → `artifacts.onnx_head`).

## 6. Candidate scoring in Smart Generate

The visual model is a **re-ranker** inside the existing flow; it does not
generate candidates and it does not replace any v2 rule:

1. Smart Generate v2 builds and filters candidates exactly as today
   (occasion, season, outerwear and diversity rules stay where they are and
   are owned by the developer working on them).
2. If the visual model is enabled and healthy, score every surviving
   candidate in one batch: `v = head(items, slots, mask)`.
3. Final score: `alpha * z(v) + (1 - alpha) * z(v2_learned)`, with both
   z-scores from the manifest's validation statistics.
4. v2's diversity step then runs on the re-ordered list as it does now.

Budget: 1,000 candidates of 4 items took 42.5 ms through the PyTorch head on
one CPU thread here (including Python overhead).

## 7. Flutter requirements

* An ONNX Runtime binding for Flutter (for example the `flutter_onnxruntime`
  or `onnxruntime` packages on pub.dev); check its licence, platform support
  and maintenance status when the integration is done.
* About 46 MB of model files. Options: ship in the app bundle, or download once
  on first use (then the feature needs a network once, and the files are
  verified by SHA-256 before use).
* Image decoding and resizing in a background isolate.
* A feature flag, default **off**.

## 8. Offline behaviour

After the model files are present, everything runs on the device with no
network. Gemini and the Cloudflare Worker are not involved.

## 9. Errors and fallback to Smart Generate v2

| Situation | Behaviour |
|---|---|
| Feature flag off, model files missing, or SHA-256 mismatch | use v2 only; no error shown |
| Manifest `min_app_version` newer than the app | v2 only |
| Any item in the request has no valid embedding yet | v2 only **for the whole request** (mixing scored and unscored candidates would make scores incomparable); queue the missing embeddings |
| ONNX Runtime throws or the session cannot be created | v2 only; disable the visual model for this app session; log the error class without user data |
| Scoring takes longer than 300 ms | return the v2 ranking; finish the batch in the background for next time |
| Low-memory warning from the OS | release the encoder session; head-only scoring of cached embeddings continues |

Fallback order: visual + v2 learned → v2 learned (`model_v1.json`) → rules.

## 10. Gates before enabling (fixed in `configs/visual.json` → `pass_bars`)

1. On the Polyvore disjoint app-shape test set, the visual head beats the
   metadata baseline by at least +0.05 AUC and +5 FITB points (paired bootstrap
   interval above zero).
2. On the owner's own photographed looks (about 300, collected with consent),
   the visual model is not worse than v2 on menswear.
3. The slot-only and shuffled-label controls stay near chance.
4. int8 encoder within 0.02 AUC of fp32 on the same test.
5. On-device latency and memory measured on the lowest supported phone.
6. A small preference study (plan in the previous research report) favours
   the re-ranked outfits.
