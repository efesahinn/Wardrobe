"""Build review previews from the generated womenswear originals.

This script writes only under docs/womenswear_samples; it does not register
assets with Flutter or import anything into a wardrobe.
"""

from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parent
ORIGINALS = ROOT / "originals"
PREVIEWS = ROOT / "preview_280x320"
SAMPLES = [
    ("01_ivory_satin_blouse.png", "Ivory Satin Blouse"),
    ("02_white_fitted_t_shirt.png", "White Fitted T-Shirt"),
    ("03_cream_cable_knit_sweater.png", "Cream Cable Knit Sweater"),
    ("04_mid_blue_straight_jeans.png", "Mid Blue Straight Jeans"),
    ("05_charcoal_tailored_trousers.png", "Charcoal Tailored Trousers"),
    ("06_black_pleated_midi_skirt.png", "Black Pleated Midi Skirt"),
    ("07_sage_cotton_shirt_dress.png", "Sage Cotton Shirt Dress"),
    ("08_burgundy_satin_evening_dress.png", "Burgundy Satin Evening Dress"),
    ("09_black_tailored_blazer.png", "Black Tailored Blazer"),
    ("10_sand_belted_trench_coat.png", "Sand Belted Trench Coat"),
    ("11_white_leather_sneakers.png", "White Leather Sneakers"),
    ("12_black_leather_ankle_boots.png", "Black Leather Ankle Boots"),
]


def main() -> None:
    PREVIEWS.mkdir(exist_ok=True)
    font_path = Path("C:/Windows/Fonts/arial.ttf")
    font = ImageFont.truetype(str(font_path), 17) if font_path.exists() else ImageFont.load_default()
    number_font = ImageFont.truetype(str(font_path), 21) if font_path.exists() else font
    tile_w, tile_h = 320, 390
    sheet = Image.new("RGB", (tile_w * 4, tile_h * 3), "#FAF9F6")
    draw = ImageDraw.Draw(sheet)

    for index, (filename, label) in enumerate(SAMPLES):
        source = ORIGINALS / filename
        if not source.is_file():
            raise FileNotFoundError(source)
        with Image.open(source) as original:
            original.load()
            if original.width < 280 or original.height < 320:
                raise ValueError(f"Original is too small: {source}")
            reduced = ImageOps.contain(original.convert("RGB"), (280, 320), Image.Resampling.LANCZOS)
        preview = Image.new("RGBA", (280, 320), "white")
        preview.paste(reduced, ((280 - reduced.width) // 2, (320 - reduced.height) // 2))
        preview.save(PREVIEWS / filename, "PNG", optimize=True)

        x = (index % 4) * tile_w
        y = (index // 4) * tile_h
        sheet.paste(preview.convert("RGB"), (x + 20, y + 16))
        draw.text((x + 20, y + 343), f"{index + 1:02d}", fill="#1C1C1C", font=number_font)
        draw.text((x + 52, y + 345), label, fill="#1C1C1C", font=font)

    sheet.save(ROOT / "CONTACT_SHEET.png", "PNG", optimize=True)


if __name__ == "__main__":
    main()
