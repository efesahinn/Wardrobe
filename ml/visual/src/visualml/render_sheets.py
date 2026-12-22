"""Renders contact sheets from a JSON spec, where the images are.

Spec: {"title": str, "rows": [{"caption": str, "items": [{"id": str, "split": str, "label": str}, ...]}, ...]}
Output: a PNG per spec (white background, 128 px tiles, caption above each
row, label under each tile). Images come straight from the local parquet
files; nothing is uploaded. Sheets are written under cache/ and are not
committed, because the photographs belong to third parties.

    python -m visualml.render_sheets spec1.json [spec2.json ...] --data data/polyvore --out cache/sheets
"""

from __future__ import annotations

import argparse
import json
import textwrap
from pathlib import Path

from PIL import Image, ImageDraw

from .images import load_image, pad_to_square

PARQUET = {"train": "train", "valid": "validation", "test": "test"}
TILE = 128


def fetch(data: Path, variant: str, wanted: dict[str, set[str]]) -> dict[str, Image.Image]:
    import pyarrow.parquet as pq

    out = {}
    for split, ids in wanted.items():
        if not ids:
            continue
        handle = pq.ParquetFile(data / "data" / variant / f"{PARQUET[split]}.parquet", buffer_size=8 << 20, pre_buffer=False)
        for batch in handle.iter_batches(batch_size=256, columns=["item_id", "image"]):
            batch_ids = batch.column(0).to_pylist()
            images = batch.column(1)
            for k, item_id in enumerate(batch_ids):
                if item_id in ids and item_id not in out:
                    value = images[k].as_py() or {}
                    try:
                        out[item_id] = pad_to_square(load_image(value.get("bytes") or b"")).resize((TILE, TILE))
                    except Exception:
                        pass
    return out


def render(spec: dict, images: dict, path: Path) -> None:
    rows = spec["rows"]
    width = max(len(r["items"]) for r in rows) * (TILE + 8) + 16
    row_h = TILE + 58
    sheet = Image.new("RGB", (max(width, 640), 40 + len(rows) * row_h), "white")
    draw = ImageDraw.Draw(sheet)
    draw.text((8, 8), spec.get("title", "")[:150], fill="black")
    for r, row in enumerate(rows):
        y = 40 + r * row_h
        draw.text((8, y), textwrap.shorten(row.get("caption", ""), 170), fill=(30, 30, 30))
        for c, item in enumerate(row["items"]):
            x = 8 + c * (TILE + 8)
            image = images.get(item["id"])
            if image is not None:
                sheet.paste(image, (x, y + 16))
            else:
                draw.rectangle((x, y + 16, x + TILE, y + 16 + TILE), outline="red")
            draw.text((x, y + 18 + TILE), textwrap.shorten(item.get("label", ""), 24), fill=(90, 90, 90))
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Render contact sheets from JSON specs")
    parser.add_argument("specs", nargs="+")
    parser.add_argument("--data", default="data/polyvore")
    parser.add_argument("--variant", default="disjoint")
    parser.add_argument("--out", default="cache/sheets")
    args = parser.parse_args(argv)
    specs = [(Path(p), json.loads(Path(p).read_text(encoding="utf-8"))) for p in args.specs]
    wanted: dict[str, set[str]] = {}
    for _, spec in specs:
        for row in spec["rows"]:
            for item in row["items"]:
                wanted.setdefault(item["split"], set()).add(item["id"])
    images = fetch(Path(args.data), args.variant, wanted)
    for path, spec in specs:
        target = Path(args.out) / (path.stem + ".png")
        render(spec, images, target)
        print(target)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
