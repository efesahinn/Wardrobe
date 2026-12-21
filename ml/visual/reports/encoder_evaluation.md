# Encoder evaluation

Raw numbers: `results/encoder_probe.json`, `results/onnx_export_tinyclip-vit40m32-laion400m.json`.
Re-run: `python -m visualml.export_onnx` then
`python -m visualml.encoder_probe --onnx-int8 artifacts/onnx/encoder_tinyclip-vit40m32-laion400m.int8.onnx`.

This measures whether a frozen encoder sees garment information in real
phone-style photos. It does **not** measure outfit compatibility.

## Candidates

| Encoder | Weights reachable here | Image tower | Embedding | Weights licence | Result |
|---|---|---|---|---|---|
| **TinyCLIP ViT-40M/32 (LAION-400M)** | yes (GitHub release, SHA-256 pinned) | about 40M parameters, 49 patches | 512 | MIT | tested |
| TinyCLIP ViT-39M/16 (YFCC-15M) | yes | 196 patches (about 4× the compute) | 512 | MIT | **not loaded**: the checkpoint is in PyTorch's legacy pickle format, which the safe loader (`weights_only=True`) refuses; it was not loaded unsafely |
| MobileNetV3-Large (ImageNet) | yes | 5.5M | 1280 | Apache-2.0 (timm) | **not loaded**, same reason |
| FashionCLIP 2.0 | no (Hugging Face) | ViT-B/32, about 88M | 512 | MIT; data licence not stated | not tested; registered in `configs/encoders.json` for a run where Hugging Face is reachable |
| OpenCLIP ViT-B/32 LAION-2B | no (Hugging Face) | about 88M | 512 | MIT | not tested |
| Colour histogram (4×4×4 RGB, centre region) | n/a | none | 64 | own code | tested as the "colour only" reference |

## Real photos: CC0 clothing-dataset

4,433 adult photos, 13 garment types, 321 contributors. Probe: logistic
regression on the frozen embedding, 5-fold cross-validation **grouped by
contributor** (no person's photos in both training and test folds),
class-balanced accuracy.

| Embedding | Type accuracy (balanced, 13 classes) | Encode time |
|---|---|---|
| Colour histogram | 0.147 | 0.2 ms |
| TinyCLIP 40M/32, white padding | 0.889 | 22.6 ms (PyTorch fp32, 2 threads, batch 64) |
| TinyCLIP 40M/32, centre crop | **0.902** | 22.5 ms |
| TinyCLIP 40M/32, padding, **int8 ONNX** | 0.889 | 6.9 ms (2 threads, batch 32) |
| TinyCLIP 40M/32 zero-shot (text prompts, no training) | 0.842 | |

Distinctions that colour cannot make (binary probe AUC, same grouped CV):

| Pair | TinyCLIP | Colour histogram |
|---|---|---|
| T-shirt vs shirt | 0.999 | 0.644 |
| T-shirt vs shirt, white items only | 1.000 (158 vs 62 photos) | 0.496 |
| Blazer vs hoodie | 0.999 | 0.672 |
| T-shirt vs long-sleeve | 0.998 | 0.579 |
| T-shirt vs long-sleeve, white items only | 0.997 (158 vs 39) | 0.422 |

("White only" uses TinyCLIP's own zero-shot colour guess to pick the photos.)

The colour-only reference is near chance on these pairs; the CLIP embedding
separates them almost perfectly. This is the information the current
metadata model never sees unless a user types it in.

**Padding vs centre crop.** Centre crop is 1.3 points better on type
accuracy for these photos (most are garments laid flat with background
around them, so a crop zooms in). Padding keeps the whole garment, which
matters for trouser length and shoes in an outfit. The difference is small;
the integration contract marks padding as provisional and the Polyvore
validation run decides.

## The app's own demo images (zero-shot, read-only)

88 product-style menswear images from `assets/demo_wardrobe`:

| | Padding | Centre crop |
|---|---|---|
| App category (tops, bottoms, outerwear, shoes, accessories, dresses) | 95.5% | 94.3% |
| Basic colour (87 items with a basic colour name) | 96.6% | 96.6% |

The errors are prompt problems, not image problems: two watches and a white
tank top were labelled "dresses" (a class the menswear demo does not have),
and a black cardigan "outerwear" (the app files it under tops).

## int8 quantization and size

| | fp32 ONNX | int8 ONNX (dynamic, MatMul/Gemm weights) |
|---|---|---|
| File size | 158.9 MB | **45.1 MB** |
| One image, 1 thread (this CPU) | 40.5 ms | **13.0 ms** |
| Cosine to PyTorch on real photos | 1.000 | mean 0.984, min 0.916 |
| Type probe accuracy | 0.889 | 0.889 |

The int8 model loses nothing measurable on the probe. Its per-image
embeddings move a little (mean cosine 0.984), so the compatibility head must
be checked on int8 embeddings before shipping (gate 4 in the integration
contract).

## Choice

**TinyCLIP ViT-40M/32 (LAION-400M), int8 ONNX, white padding (provisional).**
It is the only CLIP-family encoder that was actually run here, it is MIT
licensed, it is downloadable from GitHub with a pinned hash, it separates
garment details colour cannot, and at 45 MB and about 13 ms per image on one
CPU thread it is feasible on a phone (embeddings are computed once per item and
cached).

FashionCLIP is the natural next candidate (fashion-specific fine-tuning, same
512-d interface, about twice the encoder size). It is registered and the
Polyvore script can run it with `--encoder fashionclip-2.0` where Hugging Face
is reachable; its model card warns that it is biased toward centred
white-background product photos, which user photos are not.
