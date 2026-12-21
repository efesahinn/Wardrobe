# Compute environment and cost estimates

Recorded by `python -m visualml.env_report` (`results/compute_environment.json`)
on 2026-12-21, before any training.

| Resource | This workspace |
|---|---|
| CPU | Intel Xeon @ 2.10 GHz, **2 cores** |
| RAM | 7.8 GiB |
| GPU | **none** (no CUDA, no MPS) |
| Free disk | about 55 GB |
| Python | 3.13.18 |
| Key packages | torch 2.16.0 (CPU), open_clip_torch 4.3.0, timm 1.0.32, onnxruntime 1.32.0, pyarrow 26.0.1, scikit-learn 1.10.0 |
| Network | GitHub and PyPI reachable; **Hugging Face blocked** by the workspace proxy |

## Measured costs (this workspace)

| Job | Measured |
|---|---|
| FashionStylist text-proxy experiment, 3 heads × 3 seeds + 2 controls | about 4.5 minutes |
| set_pool head training on 484 outfits, one seed | 10–16 s |
| TinyCLIP ViT-40M/32 image embedding, PyTorch fp32, 2 threads, batch 64 | about 19 ms per image (encoder probe) |
| Same encoder as int8 ONNX, 1 thread, one image | 13 ms |
| Synthetic-fixture test suite | under 10 s |

## Estimates for the Polyvore run (not executed here: no data)

The disjoint split has tens of thousands of outfits; the exact unique-item
count comes from the audit. The script measures its own speed on 16 images
and prints an estimate before embedding; it stops unless `--yes` is given when
the estimate is over 30 minutes.

| Step | 2-core CPU like this one | Laptop GPU (e.g. 6–8 GB) |
|---|---|---|
| Download disjoint metadata + questions + images | 1.62 GB | same |
| Embed about 100k–175k item images once (TinyCLIP 40M/32) | roughly 0.5–1 hour per 100k images | a few minutes |
| Train one head on the app-shape task (about 15k outfits) | minutes per seed | under a minute |
| Embedding cache on disk | 512 × 4 bytes per item: about 0.2–0.4 GB | same |

Recommendation: run the first Polyvore job with `--max-train-outfits 3000
--max-eval-outfits 1000` (a few thousand images, minutes on a CPU), check the
audit and the numbers, then run the full disjoint split. No full-dataset or
GPU training is needed for the planned heads; the encoder stays frozen.
