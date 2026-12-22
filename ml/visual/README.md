# ml/visual: Smart Generate v3 visual compatibility prototype

Experimental, offline research code. **Nothing here is used by the Flutter
app**, and nothing outside `ml/visual/` was changed to build it. Smart Generate
v2, OutfitEngine, `model_v1.json` and the rest of `ml/` are untouched; `ml/src`
is only imported read-only to reuse its exact splits and baselines.

## Status (2026-12-21)

| Part | State |
|---|---|
| Pipeline: loading, audit, preprocessing, embedding cache, heads, training, evaluation, ONNX export | **Working**, 30+ tests on synthetic fixtures |
| Polyvore Outfits (v3, 2026-12-22) | **Run on real images.** Clean item-disjoint splits; womenswear test AUC 0.789, FITB 65.5% with the pairwise image head. `reports/polyvore_v3_womenswear_report.md`, `reports/data_cleaning_v3.md` |
| Real-data experiment | FashionStylist **text proxy**: same test examples as `ml/`; new head AUC 0.783 vs current LR 0.705 (fusion 0.799). Not a visual result. `reports/experiment_fashionstylist_text_proxy.md` |
| Encoder check on real photos | CC0 clothing photos + demo images. `reports/encoder_evaluation.md` |
| Integration | Prepared, no app changes: ONNX export + manifest + contract (`reports/integration_contract.md`, `python -m visualml.export_v3`) |

Every number in the reports comes from a JSON file in `reports/results/`
written by the scripts below. Results on the synthetic fixture are never
reported as fashion results.

## Layout

```
ml/visual/
  configs/visual.json        seeds, negatives, head and selection settings, pass bars
  configs/encoders.json      encoder registry (URLs, SHA-256, licences)
  src/visualml/
    common.py                paths, config, hashing, seeding
    images.py                preprocessing contract (pad-white-224-bicubic-v1)
    encoders.py              frozen encoders (TinyCLIP, MobileNetV3, colour histogram, FashionCLIP stub)
    embed.py                 embedding extraction and cache
    polyvore.py              Polyvore loader (JSON/TXT + parquet image store with schema detection)
    polyvore_tasks.py        app-shape projection, official questions, keyword signals
    audit.py                 dataset audit (12 items + quality checks + contact sheet)
    sets.py                  outfits, negatives, FITB, batching
    models.py                set_pool, pairwise and set_transformer heads
    train.py                 deterministic training with per-epoch negatives
    metrics.py, evaluate.py  AUC, FITB, MRR, NDCG, bootstrap, paired differences
    metadata_baseline.py     metadata-only PMI + logistic baseline for Polyvore
    experiment.py            the shared protocol (selection on validation, controls, fusion)
    fashionstylist_experiment.py   same-test comparison with ml/ (text proxy)
    polyvore_experiment.py   the visual experiment (needs Polyvore locally)
    encoder_probe.py         encoder check on CC0 photos and demo images
    export_onnx.py           ONNX export, int8 quantization, parity checks
    parity_fixture.py        preprocessing/embedding fixture for a Dart port
    hf_access.py             access check and guarded download (never prints tokens)
    env_report.py            CPU / GPU / disk report
    legacy.py                read-only import of ml/src
    -- v3 (real Polyvore images) --
    color.py                 explicit garment colour features (CIELAB, dominant colours, palette, texture)
    extract_features.py      one pass over the images: hashes, thumbnails, embeddings, colour (no PyTorch needed)
    clean_splits.py          garment identities (id / bytes / verified near-duplicates) and leakage-safe manifests
    segments.py              garment styling segments from Polyvore's taxonomy (never from photos)
    swaps.py                 graded negatives and FITB sets (type, colour, formality, season swaps)
    models_v3.py, train_v3.py  heads with colour/metadata inputs, losses, segment-aware sampling
    polyvore_v3.py           prepare / validation search;  final_v3.py: selected model, test once, contact-sheet specs
    render_sheets.py         contact sheets where the images are
    export_v3.py             ONNX export of the selected head, parity on real test data, ORT-format, manifest, latency
    e2e_check.py, e2e_compare.py  photo -> int8 encoder -> head with ONNX Runtime only, compared with the fp32 reference
  tests/                     unit and end-to-end tests (synthetic data only)
  reports/                   reports and results/*.json
  artifacts/                 trained heads and ONNX files (git-ignored)
  data/, cache/              datasets, weights, embeddings (git-ignored)
```

## Quick start

```powershell
cd ml/visual
python -m venv .venv; .venv\Scripts\Activate.ps1      # Linux/macOS: source .venv/bin/activate
pip install -r requirements.txt
$env:PYTHONPATH = "src"                              # Linux/macOS: export PYTHONPATH=src
python -m pytest -q
python -m visualml.env_report
python -m visualml.fashionstylist_experiment          # about 5 min on 2 CPU cores
git clone --depth 1 https://github.com/alexeygrigorev/clothing-dataset data/clothing-dataset
python -m visualml.export_onnx
python -m visualml.encoder_probe --onnx-int8 artifacts/onnx/encoder_tinyclip-vit40m32-laion400m.int8.onnx
python -m visualml.parity_fixture --onnx-int8 artifacts/onnx/encoder_tinyclip-vit40m32-laion400m.int8.onnx
```

Polyvore: see `reports/blockers_and_next_steps.md` (token handling, download
of the disjoint split only, audit, small run first, then the full run).

## Rules this code follows

* Datasets, images, parquet files, embeddings, weights, trained heads and
  tokens are never committed (`.gitignore`, checked by a test).
* Tokens are never read out, printed or stored by this code.
* Pickle files are never loaded; checkpoints use `torch.load(weights_only=True)`
  and pinned SHA-256 hashes.
* Every choice (head type, epochs, fusion weight) is made on validation data;
  the test split is scored once.
* Negatives come from the same split; a negative equal to any real outfit is rejected.

## Reports

* `reports/polyvore_v3_womenswear_report.md`: **v3 results on real Polyvore images (womenswear-first)**
* `reports/data_cleaning_v3.md`: leakage-safe splits, duplicates, styling segments
* `reports/dataset_audit.md`: Polyvore access and structure, the 12 audit items, EVALUATION3 / O4U, data used
* `reports/licensing.md`: dataset and encoder terms
* `reports/compute_environment.md`: hardware and cost estimates
* `reports/encoder_evaluation.md`: encoder comparison on real photos, ONNX size and speed
* `reports/architecture_decision.md`: options compared and the recommendation
* `reports/experiment_fashionstylist_text_proxy.md`: the real-data comparison with the current model
* `reports/integration_contract.md`: how the app would use the model, with fallback to v2
* `reports/blockers_and_next_steps.md`: what is blocked and the exact commands to unblock it
