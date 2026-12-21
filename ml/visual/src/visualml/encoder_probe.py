"""Encoder probe on real garment photos (CC0) and the app's demo images.

This does NOT measure outfit compatibility. It measures whether a frozen
encoder's embedding carries the garment information a compatibility head
needs (type, fine distinctions that colour alone cannot make), on real
phone-style photos it has never seen, which is the input Wardrobe+ users
produce.

Data:
* clothing-dataset (Alexey Grigorev), CC0 1.0: about 5,400 photos of worn
  or laid-out garments taken by many contributors. Download it yourself:
      git clone --depth 1 https://github.com/alexeygrigorev/clothing-dataset ml/visual/data/clothing-dataset
* assets/demo_wardrobe (this repository), read-only, zero-shot only.

Protocol: 13 adult garment types, 5-fold cross-validation grouped by
contributor (no contributor's photos in both train and test folds), balanced
accuracy of a logistic-regression probe on standardized embeddings.

    python -m visualml.encoder_probe [--cc0 DIR] [--encoders a,b] [--onnx-int8]
"""

from __future__ import annotations

import argparse
import csv
import time
from pathlib import Path

import numpy as np

from .common import REPO_ROOT, REPORTS_DIR, data_dir, load_json, seed_everything, write_json
from .images import ImageDecodeError, load_image, to_square_uint8

TYPES = {"T-Shirt": "t-shirt", "Longsleeve": "long sleeve top", "Pants": "pair of pants", "Shoes": "pair of shoes",
         "Shirt": "button-up shirt", "Dress": "dress", "Outwear": "jacket or coat", "Shorts": "pair of shorts",
         "Skirt": "skirt", "Polo": "polo shirt", "Undershirt": "tank top undershirt", "Blazer": "blazer", "Hoodie": "hoodie"}
COLOURS = ["black", "white", "gray", "navy blue", "blue", "brown", "beige", "red", "pink", "green", "yellow", "orange", "purple"]
APP_CATEGORY_PROMPTS = {"tops": ["a shirt", "a t-shirt", "a sweater", "a hoodie", "a polo shirt"],
                        "bottoms": ["a pair of pants", "a pair of jeans", "a pair of shorts", "a pair of trousers"],
                        "outerwear": ["a jacket", "a coat", "a blazer", "a parka"],
                        "shoes": ["a pair of shoes", "a pair of sneakers", "a pair of boots"],
                        "accessories": ["a belt", "a watch", "a cap", "a bag", "a scarf", "sunglasses"],
                        "dresses": ["a dress"]}


def load_cc0(root: Path):
    rows = [r for r in csv.DictReader(open(root / "images.csv", encoding="utf-8"))
            if r["kids"] == "False" and r["label"] in TYPES]
    return rows


def decode_all(paths, mode: str):
    pixels, keep = [], []
    for k, path in enumerate(paths):
        try:
            pixels.append(to_square_uint8(load_image(path), mode))
            keep.append(k)
        except (ImageDecodeError, FileNotFoundError):
            pass
    return np.stack(pixels), keep


def probe_cv(X, y, groups, C=0.01, binary=False, seed=0):
    from sklearn.linear_model import LogisticRegression
    from sklearn.metrics import balanced_accuracy_score, roc_auc_score
    from sklearn.model_selection import StratifiedGroupKFold

    predictions = np.empty(len(y), dtype=object)
    aucs = []
    for train, test in StratifiedGroupKFold(5, shuffle=True, random_state=seed).split(X, y, groups):
        mu, sd = X[train].mean(0), X[train].std(0) + 1e-6
        model = LogisticRegression(C=C, max_iter=1000, class_weight="balanced").fit((X[train] - mu) / sd, y[train])
        z = (X[test] - mu) / sd
        predictions[test] = model.predict(z)
        if binary:
            aucs.append(roc_auc_score(y[test], model.decision_function(z)))
    if binary:
        return float(np.mean(aucs)), float(np.std(aucs))
    return float(balanced_accuracy_score(list(y), list(predictions)))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Frozen-encoder probe on CC0 photos and demo images")
    parser.add_argument("--cc0", default=str(data_dir() / "clothing-dataset"))
    parser.add_argument("--demo", default=str(REPO_ROOT / "assets" / "demo_wardrobe"))
    parser.add_argument("--encoders", default="colorhist-v1,tinyclip-vit40m32-laion400m")
    parser.add_argument("--main-encoder", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--onnx-int8", default=None, help="path to an int8 ONNX image encoder to probe as well")
    parser.add_argument("--threads", type=int, default=2)
    parser.add_argument("--out", default=str(REPORTS_DIR / "results" / "encoder_probe.json"))
    args = parser.parse_args(argv)
    seed_everything(0, args.threads)
    from .encoders import load_encoder

    root = Path(args.cc0)
    rows = load_cc0(root)
    paths = [root / "images" / f"{r['image']}.jpg" for r in rows]
    result = {"dataset": "clothing-dataset (CC0 1.0), adult items of 13 types", "protocol": "5-fold StratifiedGroupKFold by contributor, "
              "logistic regression C=0.01 on standardized embeddings, class-balanced", "encoders": {}}
    started = time.time()
    pixels, keep = {}, None
    for mode in ("pad", "crop"):
        pixels[mode], keep_mode = decode_all(paths, mode)
        keep = keep_mode if keep is None else keep
        assert keep == keep_mode
    labels = np.array([rows[k]["label"] for k in keep])
    groups = np.array([rows[k]["sender_id"] for k in keep])
    result["images"] = int(len(labels))
    result["contributors"] = int(len(set(groups)))
    result["class_counts"] = {k: int(v) for k, v in zip(*np.unique(labels, return_counts=True))}
    log = print
    embeddings = {}
    for encoder_id in args.encoders.split(","):
        try:
            encoder = load_encoder(encoder_id, args.threads)
        except Exception as error:  # e.g. a legacy checkpoint that the safe loader refuses
            result["encoders"][encoder_id] = {"skipped": f"{type(error).__name__}: {str(error)[:160]}"}
            log(f"{encoder_id}: skipped ({type(error).__name__})")
            continue
        modes = ("pad", "crop") if encoder_id == args.main_encoder else ("pad",)
        for mode in modes:
            t = time.perf_counter()
            E = encoder.encode_uint8(pixels[mode])
            seconds = time.perf_counter() - t
            key = f"{encoder_id}|{mode}"
            embeddings[key] = E
            accuracy = probe_cv(E, labels, groups)
            result["encoders"][key] = {"dim": int(E.shape[1]), "type_balanced_accuracy": round(accuracy, 4),
                                       "encode_ms_per_image": round(1000 * seconds / len(E), 2)}
            log(f"{key}: balanced accuracy {accuracy:.3f} ({1000 * seconds / len(E):.1f} ms/image)")
        if encoder_id == args.main_encoder:
            main = encoder
    if args.onnx_int8:
        from .export_onnx import OnnxImageEncoder

        onnx_encoder = OnnxImageEncoder(args.onnx_int8, main.mean, main.std, threads=args.threads)
        t = time.perf_counter()
        E = onnx_encoder.encode_uint8(pixels["pad"])
        seconds = time.perf_counter() - t
        ref = embeddings[f"{args.main_encoder}|pad"]
        cosine = (E * ref).sum(1)
        result["encoders"][f"{args.main_encoder}|pad|onnx-int8"] = {
            "dim": int(E.shape[1]), "type_balanced_accuracy": round(probe_cv(E, labels, groups), 4),
            "encode_ms_per_image": round(1000 * seconds / len(E), 2),
            "cosine_to_fp32": {"mean": round(float(cosine.mean()), 4), "min": round(float(cosine.min()), 4)}}

    # zero-shot with the main encoder's text tower
    def text(prompts):
        return main.encode_text(prompts)

    E = embeddings[f"{args.main_encoder}|pad"]
    names = list(TYPES)
    zs = np.array(names)[(E @ text([f"a photo of a {TYPES[n]}" for n in names]).T).argmax(1)]
    from sklearn.metrics import balanced_accuracy_score

    result["zero_shot_type_balanced_accuracy"] = round(float(balanced_accuracy_score(labels, zs)), 4)
    colour = np.array(COLOURS)[(E @ text([f"a photo of a {c} piece of clothing" for c in COLOURS]).T).argmax(1)]
    fine = {}
    for a, b in (("T-Shirt", "Shirt"), ("Blazer", "Hoodie"), ("T-Shirt", "Longsleeve")):
        for colour_name, mask in (("all colours", np.ones(len(labels), bool)), ("white only (zero-shot colour)", colour == "white")):
            s = mask & np.isin(labels, [a, b])
            y = (labels[s] == b).astype(int)
            if y.sum() < 25 or (1 - y).sum() < 25:
                continue
            row = {"n": [int((1 - y).sum()), int(y.sum())]}
            for key in (f"{args.main_encoder}|pad", "colorhist-v1|pad"):
                if key in embeddings:
                    m, sd = probe_cv(embeddings[key][s], y, groups[s], binary=True)
                    row[key] = {"auc_mean": round(m, 4), "auc_sd": round(sd, 4)}
            fine[f"{a} vs {b}, {colour_name}"] = row
    result["fine_distinctions"] = fine

    demo = Path(args.demo)
    if (demo / "demo_items.json").exists():
        items = load_json(demo / "demo_items.json")
        rows_demo = [(it, demo / it["image"]) for it in items if (demo / it["image"]).exists()]
        out = {"items": len(rows_demo)}
        for mode in ("pad", "crop"):
            px = np.stack([to_square_uint8(load_image(p), mode) for _, p in rows_demo])
            Ed = main.encode_uint8(px)
            cats = list(APP_CATEGORY_PROMPTS)
            T = np.stack([text([f"a product photo of {p}" for p in APP_CATEGORY_PROMPTS[c]]).mean(0) for c in cats])
            pred = np.array(cats)[(Ed @ T.T).argmax(1)]
            truth = np.array([it["category"] for it, _ in rows_demo])
            Tc = text([f"a product photo of a {c} piece of clothing" for c in COLOURS])
            pc = np.array(COLOURS)[(Ed @ Tc.T).argmax(1)]
            colour_truth = np.array([it.get("color", "").lower().replace("navy", "navy blue").replace("grey", "gray") for it, _ in rows_demo])
            known = np.isin(colour_truth, COLOURS)
            out[mode] = {"category_accuracy": round(float((pred == truth).mean()), 4),
                         "colour_accuracy_on_items_with_basic_colour": round(float((pc[known] == colour_truth[known]).mean()), 4) if known.any() else None,
                         "items_with_basic_colour": int(known.sum()),
                         "category_errors": [f"{it['name']}: {p}" for (it, _), p, t in zip(rows_demo, pred, truth) if p != t][:20]}
        result["demo_wardrobe_zero_shot"] = out
    result["seconds"] = round(time.time() - started, 1)
    write_json(args.out, result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
