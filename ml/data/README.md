# Data directory

Nothing under `raw/` or `processed/` is committed (see `ml/.gitignore`). Third-party data is downloaded from
its original source and never redistributed from this repository.

## Download

```powershell
cd ml
python -m src.download_data
```

This fetches the FashionStylist V1 English annotation files at the commit pinned in `configs/datasets.json`
and checks every SHA-256. If upstream files change, the script stops instead of training on different data.
A `download_log.json` records URLs, hashes and the retrieval time.

```
data/raw/fashionstylist_v1_en/
  Female/look_en.csv   Female/label_en.csv
  Male/look_en.csv     Male/label_en.csv
  Child/look_en.csv    Child/label_en.csv     (audit only, never trained on)
  download_log.json
```

## Processed files (written by `python -m src.run_pipeline`)

| File | Content |
|---|---|
| `processed/items.jsonl` | one row per source item: `item_id` (`fs_F_p12`), `subset`, `source_category`, Wardrobe+ `category`, `title`, `raw_color`, `raw_style`, `gender`, normalized `color` / `style` / `subtype`, `season` (always null: not in the source), `license_tag` |
| `processed/outfits.jsonl` | one row per source outfit: `outfit_id`, `subset`, `gender_group`, `source_item_ids`, season and occasion (raw and mapped), `slots` (the Wardrobe+ projection: category -> item_id), `projection_notes`, `exclusion_reason` (null = usable), `license_tag` |
| `processed/splits.json` | outfit_id -> train / val / test |
| `processed/preprocess_stats.json` | counts used by `reports/dataset_audit.md` |
| `processed/engine_cases.json`, `engine_scores.json` | inputs/outputs of the real Dart `OutfitEngine` run |

Item IDs are prefixed by source and subset, so data from future sources cannot collide.
