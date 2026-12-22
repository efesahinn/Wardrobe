"""SYNTHETIC Polyvore-format fixture for tests. Not fashion data.

Items are flat coloured squares and circles. An outfit's items share one hue
family, so a model can learn "same family = compatible". This only proves
that the code paths work (loading, projection, negatives, training,
evaluation, export). A score on this fixture says nothing about real fashion
compatibility.
"""

from __future__ import annotations

import io
import json
import random
from pathlib import Path

from PIL import Image, ImageDraw

CATEGORIES = [  # category_id, fine, semantic
    (1, "t-shirt", "tops"), (2, "shirt", "tops"), (3, "jeans", "bottoms"), (4, "trousers", "bottoms"),
    (5, "dress", "all-body"), (6, "jacket", "outerwear"), (7, "sneakers", "shoes"), (8, "boots", "shoes"),
    (9, "handbag", "bags"), (10, "necklace", "jewellery"),
]
FAMILIES = {"warm": [(200, 40, 30), (230, 120, 20), (240, 200, 40)], "cool": [(30, 60, 200), (20, 150, 160), (90, 40, 170)],
            "neutral": [(20, 20, 20), (200, 200, 200), (120, 110, 100)]}
COLOUR_WORDS = {(200, 40, 30): "red", (230, 120, 20): "orange", (240, 200, 40): "yellow", (30, 60, 200): "blue",
                (20, 150, 160): "green", (90, 40, 170): "purple", (20, 20, 20): "black", (200, 200, 200): "white",
                (120, 110, 100): "gray"}


def _image(colour, shape: str, rng: random.Random | None = None) -> bytes:
    rng = rng or random.Random(0)
    image = Image.new("RGB", (96, 128), "white")
    draw = ImageDraw.Draw(image)
    jitter = [max(0, min(255, c + rng.randint(-25, 25))) for c in colour]
    x0, y0 = rng.randint(8, 24), rng.randint(16, 36)
    if shape == "square":
        draw.rectangle((x0, y0, x0 + rng.randint(40, 64), y0 + rng.randint(50, 80)), fill=tuple(jitter))
    else:
        draw.ellipse((x0, y0, x0 + rng.randint(40, 64), y0 + rng.randint(40, 70)), fill=tuple(jitter))
    for _ in range(rng.randint(3, 12)):  # a few marks so every item image is distinct
        x, y = rng.randint(0, 90), rng.randint(0, 120)
        draw.rectangle((x, y, x + rng.randint(2, 6), y + rng.randint(2, 6)), fill=tuple(255 - c for c in jitter))
    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=90)
    return buffer.getvalue()


def build(root: Path, outfits_per_split=(60, 20, 20), seed: int = 7, broken_image: bool = True) -> Path:
    import pyarrow as pa
    import pyarrow.parquet as pq

    rng = random.Random(seed)
    root = Path(root)
    (root / "disjoint").mkdir(parents=True, exist_ok=True)
    (root / "data" / "disjoint").mkdir(parents=True, exist_ok=True)
    with open(root / "categories.csv", "w", encoding="utf-8") as handle:
        for cid, fine, semantic in CATEGORIES:
            handle.write(f"{cid},{fine},{semantic}\n")
    by_semantic = {}
    for cid, fine, semantic in CATEGORIES:
        by_semantic.setdefault(semantic, []).append((cid, fine))
    metadata, titles = {}, {}
    counter = 0
    for split, n_outfits, parquet_name in zip(("train", "valid", "test"), outfits_per_split, ("train", "validation", "test")):
        outfits, rows = [], {"item_id": [], "image": []}
        for k in range(n_outfits):
            set_id = f"{split}{k:04d}"
            family = rng.choice(sorted(FAMILIES))
            dress = rng.random() < 0.25
            semantics = (["all-body"] if dress else ["tops", "bottoms"]) + ["shoes"]
            if rng.random() < 0.4:
                semantics.append("outerwear")
            if rng.random() < 0.5:
                semantics.append("bags")
            items = []
            for index, semantic in enumerate(semantics, start=1):
                counter += 1
                item_id = str(100000 + counter)
                cid, fine = rng.choice(by_semantic[semantic])
                colour = rng.choice(FAMILIES[family])
                shape = rng.choice(["square", "circle"])
                metadata[item_id] = {"title": f"{COLOUR_WORDS[colour]} {fine}", "url_name": f"{COLOUR_WORDS[colour]} {fine}",
                                     "description": "", "categories": [fine], "category_id": cid, "semantic_category": semantic,
                                     "related": []}
                rows["item_id"].append(item_id)
                data = _image(colour, shape, rng)
                if broken_image and split == "test" and k == 0 and index == 1:
                    data = b"not an image"
                rows["image"].append({"bytes": data, "path": f"{item_id}.jpg"})
                items.append({"item_id": item_id, "index": index})
            outfits.append({"set_id": set_id, "items": items})
            titles[set_id] = {"title": f"{family} {'mens' if not dress and k % 3 == 0 else 'look'} outfit", "url_name": set_id}
        with open(root / "disjoint" / f"{split}.json", "w", encoding="utf-8") as handle:
            json.dump(outfits, handle)
        refs = {o["set_id"]: [f"{o['set_id']}_{it['index']}" for it in o["items"]] for o in outfits}
        lines, fitb = [], []
        set_ids = sorted(refs)
        for set_id in set_ids:
            lines.append("1 " + " ".join(refs[set_id]))
            other = rng.sample(set_ids, len(refs[set_id]))
            lines.append("0 " + " ".join(rng.choice(refs[o]) for o in other))
            blank = rng.randrange(len(refs[set_id]))
            question = [r for i, r in enumerate(refs[set_id]) if i != blank]
            distractors = [rng.choice(refs[o]) for o in rng.sample([s for s in set_ids if s != set_id], 3)]
            answers = distractors + [refs[set_id][blank]]
            rng.shuffle(answers)
            fitb.append({"question": question, "answers": answers, "blank_position": blank + 1})
        (root / "disjoint" / f"compatibility_{split}.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
        with open(root / "disjoint" / f"fill_in_blank_{split}.json", "w", encoding="utf-8") as handle:
            json.dump(fitb, handle)
        image_type = pa.struct([("bytes", pa.binary()), ("path", pa.string())])
        table = pa.table({"item_id": pa.array(rows["item_id"], pa.string()), "image": pa.array(rows["image"], image_type)})
        pq.write_table(table, root / "data" / "disjoint" / f"{parquet_name}.parquet", row_group_size=64)
    with open(root / "polyvore_item_metadata.json", "w", encoding="utf-8") as handle:
        json.dump(metadata, handle)
    with open(root / "polyvore_outfit_titles.json", "w", encoding="utf-8") as handle:
        json.dump(titles, handle)
    (root / "disjoint" / "typespaces.p").write_bytes(b"pickle files must never be loaded")
    return root
