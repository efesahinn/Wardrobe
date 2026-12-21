# Licensing and access terms

Checked on 2026-12-21. Sources were the dataset cards, licence files and
READMEs named below. This is a reading of the stated terms, not legal advice.
A repository licence (for example BSD-3 on code) never covers the third-party
garment photographs inside a dataset.

## Datasets

| Source | Used here? | Stated terms | What it means for Wardrobe+ |
|---|---|---|---|
| **Polyvore Outfits** (Hugging Face `mvasil/polyvore-outfits`, gated) | No: not reachable from this environment (see `dataset_audit.md`) | Card licence field: `cc-by-4.0`. Access form: restricted to academic and non-profit research, institutional or research email required. The card also says commercial and non-commercial use are permitted, which contradicts the access form. The card states the dataset authors do not own the copyright of the underlying images or metadata. Citation required (Vasileva et al., ECCV 2018). The code repository `mvasil/fashion-compatibility` is BSD-3, which covers code only. | Treat as **academic research only**, the stricter of the two statements. Fine for a university capstone experiment run by the project owner who accepted the terms. Do not redistribute images, embeddings of the images, or weights trained on it inside a public app release without written clarification from the authors. Images belong to their original (Polyvore-era retailer) owners. |
| **EVALUATION3** (AiDLab / PolyU fAshIon TEAM) | No: SharePoint download refused from here | AiDLab README: datasets are provided for **academic usage only**; commercial use only after emailing the team; some datasets need a password obtained by email. | Academic evaluation only. Its images come from Maryland Polyvore and FashionVC, so the same third-party image caveat applies. |
| **O4U** (AiDLab, BMVC 2022 "Dress Well via Fashion Cognitive Learning") | No: SharePoint download refused from here | Same AiDLab terms (academic usage only). | Same as EVALUATION3. |
| **FashionStylist** (`recsys-benchmark/FashionStylist`, pinned commit `f834484`) | **Yes**: annotation CSVs only, through the existing `ml/` downloader | `LICENSE` file at the pinned commit: **CC BY-NC 4.0** (already recorded in `ml/configs/datasets.json`). | Non-commercial use with attribution. Model weights trained on it are fine for the capstone; a commercial release would need a different data source or permission. The public repository has no garment photographs, so it cannot be used for visual training. |
| **clothing-dataset** (Alexey Grigorev, GitHub) | **Yes**: real photos for the encoder probe | **CC0 1.0** (public domain dedication). | No restriction. It has garment-type labels only, no outfits, so it can test an encoder but not compatibility. |
| `assets/demo_wardrobe` (this repository) | Read-only, for a zero-shot check | Project's own demo assets. | Not copied, not committed again, no derived images written. |

## Encoders

| Encoder | Weights source | Stated licence | Tested here |
|---|---|---|---|
| TinyCLIP ViT-40M/32 Text-19M, LAION-400M | GitHub release `wkcn/TinyCLIP-model-zoo` (SHA-256 pinned in `configs/encoders.json`) | MIT (Microsoft TinyCLIP) | Yes |
| TinyCLIP ViT-39M/16 Text-19M, YFCC-15M | same | MIT | Yes |
| MobileNetV3-Large (timm, ImageNet-1k) | GitHub release of `pytorch-image-models` | timm: Apache-2.0. ImageNet-1k training data has its own research terms. | Yes (comparison only) |
| FashionCLIP 2.0 (`patrickjohncyh/fashion-clip`) | Hugging Face | Model card: MIT. Fine-tuned on about 800K Farfetch products; the data licence is not stated. | **No**: Hugging Face is blocked here |
| OpenCLIP ViT-B/32 LAION-2B | Hugging Face | MIT (open_clip); LAION-2B data terms apply to the data, not the weights | **No**: Hugging Face is blocked here |

LAION-400M and LAION-2B are web-scraped image-text sets. The weights are
MIT-licensed, but the training data contains copyrighted images; this is the
normal situation for CLIP-family models and is noted for completeness.

## Rules this prototype follows

* No dataset images, parquet files, embeddings, encoder weights or trained
  heads are committed (`.gitignore` blocks them; `tests/test_security_and_scope.py`
  checks the rules).
* Pickle files shipped with Polyvore (`typespaces.p`) are never downloaded or
  loaded; checkpoints are loaded with `torch.load(weights_only=True)`.
* No retailer site was scraped.
