"""Prepare the optional womenswear catalog and category contact sheets.

The approved first 12 originals and previews are copied byte-for-byte.
"""

import json
import shutil
from collections import Counter
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT.parent.parent / "assets" / "demo_wardrobe_women"
FIRST_TWELVE = [
    "01_ivory_satin_blouse.png",
    "02_white_fitted_t_shirt.png",
    "03_cream_cable_knit_sweater.png",
    "04_mid_blue_straight_jeans.png",
    "05_charcoal_tailored_trousers.png",
    "06_black_pleated_midi_skirt.png",
    "07_sage_cotton_shirt_dress.png",
    "08_burgundy_satin_evening_dress.png",
    "09_black_tailored_blazer.png",
    "10_sand_belted_trench_coat.png",
    "11_white_leather_sneakers.png",
    "12_black_leather_ankle_boots.png",
]
CATEGORIES = ("tops", "bottoms", "dresses", "outerwear", "shoes", "accessories")


def filename(number: int, name: str) -> str:
    slug = "_".join("".join(ch if ch.isalnum() else " " for ch in name.lower()).split())
    return f"{number:03d}_{slug}.png"


def make_catalog() -> list[dict[str, str]]:
    rows = [line.split("|") for line in (ROOT / "catalog_plan.txt").read_text(encoding="utf-8").splitlines()]
    if len(rows) != 100 or any(len(row) != 6 for row in rows):
        raise ValueError("Expected exactly 100 complete catalog rows")
    items = []
    for number, (name, category, subcategory, color, style, season) in enumerate(rows, 1):
        if category not in CATEGORIES or season not in {"spring", "summer", "autumn", "winter", "allSeasons"}:
            raise ValueError(f"Invalid metadata at item {number}")
        items.append({"id": f"women_{number:03d}", "name": name, "category": category,
                      "subcategory": subcategory, "color": color, "style": style,
                      "season": season, "image": filename(number, name)})
    if Counter(item["category"] for item in items) != {"tops": 28, "bottoms": 24, "dresses": 12,
                                                      "outerwear": 16, "shoes": 16, "accessories": 4}:
        raise ValueError("Unexpected category counts")
    if len({item["image"] for item in items}) != 100:
        raise ValueError("Duplicate image names")
    return items


def build() -> None:
    items = make_catalog()
    OUTPUT.mkdir(exist_ok=True)
    font_path = Path("C:/Windows/Fonts/arial.ttf")
    font = ImageFont.truetype(str(font_path), 15) if font_path.exists() else ImageFont.load_default()
    bold = ImageFont.truetype(str(font_path), 18) if font_path.exists() else font
    for number, item in enumerate(items, 1):
        original_name = FIRST_TWELVE[number - 1] if number <= 12 else item["image"]
        source = ROOT / "originals" / original_name
        if not source.is_file():
            raise FileNotFoundError(source)
        target = OUTPUT / item["image"]
        if number <= 12:
            shutil.copyfile(ROOT / "preview_280x320" / original_name, target)
            continue
        with Image.open(source) as original:
            original.load()
            if original.width < 280 or original.height < 320:
                raise ValueError(f"Image too small: {source}")
            reduced = ImageOps.contain(original.convert("RGB"), (280, 320), Image.Resampling.LANCZOS)
        preview = Image.new("RGBA", (280, 320), "white")
        preview.paste(reduced, ((280 - reduced.width) // 2, (320 - reduced.height) // 2))
        preview.save(target, "PNG", optimize=True)

    (OUTPUT / "demo_items.json").write_text(json.dumps(items, indent=2) + "\n", encoding="utf-8")
    for category in CATEGORIES:
        members = [item for item in items if item["category"] == category]
        cols, tile_w, tile_h = 4, 245, 323
        rows = (len(members) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * tile_w, rows * tile_h), "#FAF9F6")
        draw = ImageDraw.Draw(sheet)
        for position, item in enumerate(members):
            x, y = (position % cols) * tile_w, (position // cols) * tile_h
            with Image.open(OUTPUT / item["image"]) as full:
                thumb = ImageOps.contain(full.convert("RGB"), (220, 251), Image.Resampling.LANCZOS)
            sheet.paste(thumb, (x + (tile_w - thumb.width) // 2, y + 8))
            draw.text((x + 10, y + 264), item["id"].split("_")[1], fill="#1C1C1C", font=bold)
            words = item["name"].split()
            lines = [""]
            for word in words:
                candidate = f"{lines[-1]} {word}".strip()
                if lines[-1] and draw.textbbox((0, 0), candidate, font=font)[2] > tile_w - 55:
                    lines.append(word)
                else:
                    lines[-1] = candidate
            for line_number, line in enumerate(lines):
                draw.text((x + 48, y + 266 + line_number * 19), line,
                          fill="#1C1C1C", font=font)
        sheet.save(ROOT / f"CONTACT_SHEET_{category.upper()}.png", "PNG", optimize=True)


if __name__ == "__main__":
    build()
