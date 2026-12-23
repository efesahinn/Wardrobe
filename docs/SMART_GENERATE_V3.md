# Smart Generate v3 (experimental visual ranking)

Status: experimental. The switch is off by default and the feature runs only on the device. Smart Generate v2 stays the source of truth.

## What it does

v3 re-orders the outfits that Smart Generate v2 has already built. It uses the garment photos and an on-device visual compatibility model, which was trained on real Polyvore outfits with womenswear first (see `ml/visual/` in PR #32).

```
wardrobe ─► v2 OutfitEngine.recommend ──► v2 result (3 outfits)   ◄── switch off / any failure
               │ onRankedCandidates (read-only)
               ▼
           v2 ranked candidates (structure, weather, season, occasion already applied)
               │ VisualReranker.pool: at most 160, diversity-capped, in v2 order
               ▼
           garment photos ─► preprocess (isolate) ─► int8 TinyCLIP encoder ─► embedding cache
               ▼
           pairwise head logits ─► combined score on v2's point scale
               ▼
           v2's own diversity step (OutfitEngine.diversify) ─► v3 result (3 outfits)
```

* **v3 never creates an outfit.** It only scores outfits that v2 produced, so v2's hard constraints hold: a valid structure, weather and outerwear, season, occasion and duplicates. The final pick goes through v2's own diversity step.
* **Combined score.** The formula is `v2 + (alpha/(1-alpha)) * std(v2) * z(visual)`, where `z = (logit - logit_mean) / logit_std` uses the calibration in the manifest. This gives the same order as `alpha*z(visual) + (1-alpha)*z(v2)`. The default `alpha` is 0.5, and with `alpha = 0` the order is v2's.
* **Candidate pool diversity.** v3 does not score v2's top 160 as they stand. A top + bottom (or a dress) can appear in at most 3 pool candidates, so near-duplicates that differ only in shoes or a coat don't fill the pool. A garment can appear in at most 24. If these caps leave fewer than 160 candidates, the rest is filled in v2 order. Every pool candidate is still a v2 candidate.
* **Garments without a photo** get a neutral visual score. Outfits containing them keep their place on v2's score and are never thrown away.

## Fallback to v2

`SmartGenerateV3.rerank` returns v2's result unchanged, with a reason that the screen shows as a notice, in any of these cases:

| Case | Reason shown |
|---|---|
| Switch off | (v3 is not called at all) |
| Model files missing, wrong size or wrong SHA-256 | `model files not installed or altered` |
| Session cannot be created (plugin, device, ops) | `model failed to initialize` (tried once per app session) |
| Encoder or head throws, or returns a wrong shape or a non-finite value | `embedding failed` / `inference failed` / `invalid model output` |
| Embeddings not ready within 8 s (first run, large wardrobe) | `garment embeddings still being prepared` (work continues in the background, and the next tap uses it) |
| No garment photo could be read or decoded | `no garment photos could be embedded` |
| v2 produced no candidates | `no candidates` |

Quick Swap, the AI Stylist and saved outfits always use v2.

## Model and assets

The manifest is `assets/ml/v3/visual_model_manifest.json`, with schema `wardrobe-visual-model-manifest/1` and model `sgv3-tinyclip-vit40m32-laion400m-pad-white-224-bicubic-v1-pairwise-34adf51a`.

* The model files are not committed; see `assets/ml/v3/README.md`. Install them with `tool/install_v3_models.dart`. The script checks each file's existence, byte size and SHA-256 before it writes anything. It writes only the two files named in the manifest, inside `assets/ml/v3/`, through a temporary `.part` file. On any error it exits with code 1 and leaves the folder unchanged.
* When the session opens, the app checks the bundled files' sizes and SHA-256 hashes again. The check runs in an isolate, and a mismatch makes the app fall back to v2.
* The app uses the int8 encoder. Its end-to-end parity in Python ONNX Runtime 1.20.1 on 1,000 womenswear test outfits:
  * AUC is 0.008 lower than fp32 (CI [-0.012, -0.004]);
  * FITB is 1.3 points lower (CI [-3.0, +0.8]);
  * the top choice is the same in 87.4% of cases.
  See `ml/visual/reports/results/export_v3_e2e.json` in PR #32.
* `.ort` files are not used: the converter fused com.microsoft operators into them. The standard `.onnx` files work with the ONNX Runtime that `flutter_onnxruntime` ships.

## Preprocessing (`pad-white-224-bicubic-v1`)

The steps, in order:
1. Decode the photo.
2. Apply the EXIF orientation.
3. Flatten alpha onto white.
4. Pad to a centred white square.
5. Resize to 224 with Pillow's 8-bit bicubic resampling.
6. Scale to [0, 1].
7. Normalize with CLIP's mean and std.
8. Convert to NCHW.

`lib/features/smart_generate_v3/domain/image_preprocessor.dart` ports steps 3–5 from Pillow's C code. The golden files in `test/fixtures/smart_generate_v3/` were generated with Pillow by `tool/generate_v3_fixtures.py`. A Python copy of the same integer arithmetic matched Pillow exactly on all three PNG fixtures.

JPEG decoding (the `image` package versus libjpeg) can differ by a few levels, so the JPEG test uses a tolerance. The on-device test checks the encoder's cosine against the Python reference, with a target of at least 0.99.

## Storage and user data

* Embeddings live in a **separate** SQLite file, `smart_generate_v3_embeddings.db`, with table `item_embeddings`. Each row is keyed by garment id, encoder SHA + preprocessing id, and the photo's SHA-256. When a photo or the model changes, the garment is embedded again. Rows of deleted garments are purged.
* The switch is stored in its own `smart_generate_v3_settings.json`.
* The wardrobe database (still version 3), garments, photos, favorites, wear history, profile and demo catalogs are not migrated, written or deleted.

## Code changes outside the new feature folder

* `OutfitEngine.recommend` has a new optional `onRankedCandidates` callback, which gets a read-only view. There is also a new `diversify()` method, which is v2's existing `_rerank`. With no callback, `recommend` behaves exactly as before. `test/features/smart_generate_v3/v2_regression_test.dart` checks this across wardrobes, occasions, seasons and weather.
* `OutfitsScreen` takes an optional `smartGenerateV3`. When it is null, the screen is the v2 screen with no switch.
* `AppShell`, `WardrobeApp` and `buildAppRoutes` have a new `enableSmartGenerateV3` flag, which defaults to false. Only `main.dart` turns it on, so existing widget tests and other embeddings still show the v2-only screen. The compile-time kill switch `--dart-define=SMART_GENERATE_V3=false` hides the switch.
* `pubspec.yaml` adds `flutter_onnxruntime ^1.10.0`, `image ^4.3.0` and `crypto ^3.0.6`, plus `integration_test` as a dev dependency. It also adds the `assets/ml/v3/` asset folder.
* Android release builds gain an R8 keep rule (`android/app/proguard-rules.pro`) for `ai.onnxruntime.**`.

## Verification

**Done in the cloud workspace, where no Flutter SDK was available:**

* The golden fixtures were generated with Pillow. The Python port of the Dart arithmetic reproduced Pillow's 224 × 224 squares exactly for all three PNG fixtures.
* Reference embedding and head logits come from Python ONNX Runtime with the exact bundled files, after their SHA-256 was checked.

**Not run yet; these need the Windows machine:**

```powershell
cd <Wardrobe checkout>
git switch feature/smart-generate-v3-integration
flutter pub get                                  # updates pubspec.lock: commit it
dart run tool/install_v3_models.dart ..\Wardrobe-visual\ml\visual\artifacts\onnx\v3
flutter analyze
flutter test                                     # all tests, existing and new
flutter emulators --launch <android emulator id>
flutter test integration_test/smart_generate_v3_device_test.dart -d <emulator id>
flutter run --profile -d <emulator id>           # manual v2 vs v3 comparison
```

The device test prints one `SMART_GENERATE_V3_DEVICE_REPORT {...}` line. It covers:
* init time, including the SHA-256 check;
* encoder cosine against the reference (must be at least 0.99);
* head maximum logit difference (must be under 1e-3);
* preprocessing, encoder and head latency;
* cold and cached pipeline time;
* resident memory.

Run it once in debug and once with `--profile` if possible, because debug timings are much slower.

## Known limitations

* **iOS:** `flutter_onnxruntime` needs iOS 16, but the Runner targets iOS 15.0. That target is not changed on this branch, so iOS builds need a decision first: raise the target or keep v3 Android-only.
* **First run:** the first generation with the switch on embeds every garment that appears in the pool. The encoder took about 11 ms per image on one desktop CPU thread in Python ONNX Runtime; the phone figure comes from the device test. Decoding and resizing in Dart come on top. If it takes more than 8 s, v2 is shown and the next tap uses v3. Decoding large camera JPEGs in pure Dart is the slowest step.
* **Model:** AUC 0.789 on the clean Polyvore womenswear test set (FITB 65.5%). It is research-only (Polyvore terms). It is not validated on user photos taken against cluttered backgrounds.
* **Out of scope:** wear-aware diversity, recent-suggestion tracking and the "Make Outfit" success and loading feedback are intentionally **not** part of this branch. They come in a separate PR after this integration has been reviewed.
