"""Reader for Polyvore Outfits (Vasileva et al., ECCV 2018).

Two layouts are supported:

* Hugging Face (mvasil/polyvore-outfits): question and split files under
  {disjoint,nondisjoint}/ and item images inside data/<variant>/<split>.parquet.
  The parquet schema is not documented on the dataset card and could not be
  inspected from the environment that wrote this code, so the image store
  detects it at runtime and stops with the schema printed if it cannot.
* The original tarball: the same question files plus images/<item_id>.jpg.

Pickle files in the dataset (typespaces.p) are never loaded.
"""

from __future__ import annotations

import csv
import json
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterator

SPLITS = ("train", "valid", "test")
ID_COLUMNS = ("item_id", "id", "image_id", "item", "name")
IMAGE_COLUMNS = ("image", "img", "images", "picture", "bytes")


class SchemaError(RuntimeError):
    pass


@dataclass
class Outfit:
    set_id: str
    item_ids: list[str]
    indices: list[int]


@dataclass
class CompatQuestion:
    label: int
    item_ids: list[str]
    set_ids: list[str]


@dataclass
class FitbQuestion:
    question_ids: list[str]
    answer_ids: list[str]
    correct_index: int
    blank_position: int | None
    set_id: str


@dataclass
class PolyvoreDataset:
    root: Path
    variant: str = "disjoint"
    metadata: dict = field(default_factory=dict)
    categories: dict = field(default_factory=dict)  # category_id -> (fine name, semantic category)
    outfit_titles: dict = field(default_factory=dict)

    @classmethod
    def open(cls, root: Path, variant: str = "disjoint") -> "PolyvoreDataset":
        root = Path(root)
        if not (root / variant).is_dir():
            raise FileNotFoundError(f"{root / variant} not found")
        dataset = cls(root=root, variant=variant)
        dataset.metadata = _load_json(root / "polyvore_item_metadata.json")
        dataset.outfit_titles = _load_json(root / "polyvore_outfit_titles.json", default={})
        dataset.categories = _load_categories(root / "categories.csv")
        return dataset

    # ------------------------------------------------------------------ outfits
    def outfits(self, split: str) -> list[Outfit]:
        rows = _load_json(self.root / self.variant / f"{split}.json")
        out = []
        for row in rows:
            items = sorted(row["items"], key=lambda it: int(it["index"]))
            out.append(Outfit(str(row["set_id"]), [str(it["item_id"]) for it in items], [int(it["index"]) for it in items]))
        return out

    def position_map(self, split: str) -> dict[str, str]:
        """'<set_id>_<index>' -> item_id, as used by the question files."""
        return {f"{o.set_id}_{i}": item for o in self.outfits(split) for item, i in zip(o.item_ids, o.indices)}

    def compatibility(self, split: str) -> list[CompatQuestion]:
        position = self.position_map(split)
        questions = []
        with open(self.root / self.variant / f"compatibility_{split}.txt", encoding="utf-8") as handle:
            for line in handle:
                parts = line.split()
                if not parts:
                    continue
                refs = parts[1:]
                questions.append(CompatQuestion(int(parts[0]), [position[r] for r in refs], [r.rsplit("_", 1)[0] for r in refs]))
        return questions

    def fitb(self, split: str) -> list[FitbQuestion]:
        position = self.position_map(split)
        out = []
        for row in _load_json(self.root / self.variant / f"fill_in_blank_{split}.json"):
            question = row["question"]
            set_id = question[0].rsplit("_", 1)[0]
            answers = row["answers"]
            correct = [i for i, ref in enumerate(answers) if ref.rsplit("_", 1)[0] == set_id]
            if len(correct) != 1:
                raise ValueError(f"FITB question for {set_id} has {len(correct)} correct answers")
            out.append(FitbQuestion([position[r] for r in question], [position[r] for r in answers],
                                    correct[0], row.get("blank_position"), set_id))
        return out

    # ------------------------------------------------------------------ items
    def semantic(self, item_id: str) -> str:
        meta = self.metadata.get(item_id, {})
        if meta.get("semantic_category"):
            return meta["semantic_category"]
        cat = self.categories.get(str(meta.get("category_id")))
        return cat[1] if cat else "unknown"

    def fine(self, item_id: str) -> str:
        meta = self.metadata.get(item_id, {})
        cat = self.categories.get(str(meta.get("category_id")))
        return cat[0] if cat else f"category_{meta.get('category_id', 'unknown')}"

    def text(self, item_id: str) -> str:
        meta = self.metadata.get(item_id, {})
        parts = [meta.get("title") or "", meta.get("url_name") or "", meta.get("description") or ""]
        return " ".join(p for p in parts if p).strip()

    def image_store(self, split: str) -> "ImageStore":
        folder = self.root / "images"
        if folder.is_dir():
            return FolderImageStore(folder)
        names = {"train": "train", "valid": "validation", "test": "test"}
        path = self.root / "data" / self.variant / f"{names.get(split, split)}.parquet"
        if not path.exists():
            raise FileNotFoundError(f"no image folder and no parquet file at {path}")
        return ParquetImageStore([path])


def _load_json(path: Path, default=None):
    if not path.exists():
        if default is not None:
            return default
        raise FileNotFoundError(path)
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def _load_categories(path: Path) -> dict:
    if not path.exists():
        return {}
    out = {}
    with open(path, encoding="utf-8", newline="") as handle:
        for row in csv.reader(handle):
            if len(row) >= 3 and row[0].strip().isdigit():
                out[row[0].strip()] = (row[1].strip(), row[2].strip())
    return out


# ---------------------------------------------------------------------- images
class ImageStore:
    def item_ids(self) -> list[str]:
        raise NotImplementedError

    def iter_images(self, wanted: set[str] | None = None) -> Iterator[tuple[str, bytes]]:
        raise NotImplementedError

    def describe(self) -> dict:
        return {}


class FolderImageStore(ImageStore):
    def __init__(self, folder: Path):
        self.folder = Path(folder)
        self._paths = {p.stem: p for p in self.folder.iterdir() if p.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp")}

    def item_ids(self) -> list[str]:
        return sorted(self._paths)

    def iter_images(self, wanted=None):
        for item_id in self.item_ids():
            if wanted is None or item_id in wanted:
                yield item_id, self._paths[item_id].read_bytes()

    def describe(self) -> dict:
        return {"layout": "folder", "files": len(self._paths)}


class ParquetImageStore(ImageStore):
    """Item images stored in parquet. Detects two shapes:
    * one row per item: an id column and an image column (struct with 'bytes', or binary)
    * one row per outfit: parallel list columns of ids and images
    """

    def __init__(self, paths: list[Path]):
        import pyarrow.parquet as pq

        self.paths = [Path(p) for p in paths]
        self.files = [pq.ParquetFile(p) for p in self.paths]
        self.schema = self.files[0].schema_arrow
        self.layout, self.id_column, self.image_column, self.image_field = _detect(self.schema)

    def describe(self) -> dict:
        return {
            "layout": f"parquet:{self.layout}",
            "files": [p.name for p in self.paths],
            "rows": sum(f.metadata.num_rows for f in self.files),
            "row_groups": sum(f.num_row_groups for f in self.files),
            "id_column": self.id_column,
            "image_column": self.image_column,
            "schema": [f"{f.name}: {f.type}" for f in self.schema],
        }

    def _batches(self, columns):
        for handle in self.files:
            for index in range(handle.num_row_groups):
                yield handle.read_row_group(index, columns=columns)

    def item_ids(self) -> list[str]:
        ids = []
        column = self.id_column or self.image_column
        for table in self._batches([column]):
            for value in table.column(0).to_pylist():
                ids.extend(self._ids_from(value))
        return ids

    def _ids_from(self, value) -> list[str]:
        values = value if self.layout == "outfit_rows" else [value]
        out = []
        for v in values:
            if self.id_column:
                out.append(str(v))
            else:  # derive from the stored path
                out.append(Path(str(v.get("path") or "")).stem)
        return out

    def iter_images(self, wanted=None):
        columns = [c for c in (self.id_column, self.image_column) if c]
        for table in self._batches(columns):
            images = table.column(self.image_column).to_pylist()
            ids = table.column(self.id_column).to_pylist() if self.id_column else images
            for raw_id, raw_image in zip(ids, images):
                id_list = self._ids_from(raw_id)
                image_list = raw_image if self.layout == "outfit_rows" else [raw_image]
                for item_id, image in zip(id_list, image_list):
                    if wanted is not None and item_id not in wanted:
                        continue
                    data = image.get(self.image_field) if isinstance(image, dict) else image
                    if data is None:
                        yield item_id, b""
                    else:
                        yield item_id, bytes(data)


def _detect(schema):
    import pyarrow as pa

    def image_kind(dtype):
        if pa.types.is_struct(dtype):
            names = [dtype.field(i).name for i in range(dtype.num_fields)]
            if "bytes" in names:
                return "struct", "bytes"
        if pa.types.is_binary(dtype) or pa.types.is_large_binary(dtype):
            return "binary", None
        return None, None

    fields = {f.name: f.type for f in schema}
    # one row per item
    for name in list(IMAGE_COLUMNS) + list(fields):
        if name in fields:
            kind, inner = image_kind(fields[name])
            if kind:
                id_column = next((c for c in ID_COLUMNS if c in fields and not pa.types.is_list(fields[c])), None)
                if id_column is None and kind != "struct":
                    break
                return "item_rows", id_column, name, inner
    # one row per outfit
    for name, dtype in fields.items():
        if pa.types.is_list(dtype) or pa.types.is_large_list(dtype):
            kind, inner = image_kind(dtype.value_type)
            if kind:
                id_column = next((c for c, t in fields.items() if (pa.types.is_list(t) or pa.types.is_large_list(t)) and c != name
                                  and (pa.types.is_string(t.value_type) or pa.types.is_integer(t.value_type))), None)
                return "outfit_rows", id_column, name, inner
    raise SchemaError("Could not find an item id and an image column in this parquet schema:\n"
                      + "\n".join(f"  {k}: {v}" for k, v in fields.items())
                      + "\nAdd the column names to ID_COLUMNS / IMAGE_COLUMNS in polyvore.py.")


def split_summary(dataset: PolyvoreDataset, split: str) -> dict:
    outfits = dataset.outfits(split)
    items = Counter(item for o in outfits for item in o.item_ids)
    return {
        "outfit_rows": len(outfits),
        "unique_set_ids": len({o.set_id for o in outfits}),
        "item_occurrences": sum(items.values()),
        "unique_items": len(items),
        "items_in_more_than_one_outfit": sum(1 for v in items.values() if v > 1),
        "items_per_outfit": dict(sorted(Counter(len(o.item_ids) for o in outfits).items())),
    }
