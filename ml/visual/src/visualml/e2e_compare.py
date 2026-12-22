"""Compares e2e_check scores (int8 encoder + ONNX head, from photo bytes) with
the reference: PyTorch head on the cached fp32 embeddings, same tuples.

    python -m visualml.e2e_compare --spec SPEC --scores e2e_scores.json
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
import torch
from scipy.stats import spearmanr

from .common import REPORTS_DIR, write_json
from .metrics import OutfitBootstrap, auc, fitb_question_stats, paired_auc_difference, paired_fitb_difference
from .polyvore_v3 import Context
from .export_v3 import HeadForExport, arrays, load_chosen


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--spec", required=True)
    parser.add_argument("--scores", required=True)
    args = parser.parse_args(argv)
    spec = json.loads(Path(args.spec).read_text())
    e2e = json.loads(Path(args.scores).read_text())
    ctx = Context("image")
    model, _ = load_chosen()
    tuples = [tuple(t) for t in spec["tuples"]]
    ref = []
    for s in range(0, len(tuples), 4096):
        items, slots, mask = arrays(ctx, tuples[s : s + 4096])
        with torch.inference_mode():
            ref.append(HeadForExport(model)(torch.from_numpy(items), torch.from_numpy(slots), torch.from_numpy(mask)).numpy())
    ref = np.concatenate(ref)
    got = np.array(e2e["logits"])
    n_ex = len(spec["examples"])
    labels = np.array([e["label"] for e in spec["examples"]])
    kinds = np.array([e["kind"] for e in spec["examples"]])
    outfits = [e["outfit"] for e in spec["examples"]]
    boot = OutfitBootstrap(outfits, 500, 7)
    out = {"tuples": len(tuples), "items": len(spec["items"]), "outfits": len({e["outfit"] for e in spec["examples"]}),
           "pipeline": "Polyvore test photo bytes -> pad-white-224-bicubic-v1 -> int8 encoder ONNX -> pairwise head ONNX (ONNX Runtime 1.20.1, no PyTorch)",
           "reference": "PyTorch head on cached fp32-encoder embeddings",
           "logit_pearson": float(np.corrcoef(ref, got)[0, 1]), "logit_spearman": float(spearmanr(ref, got).statistic),
           "logit_mean_abs_diff": float(np.abs(ref - got).mean()), "logit_max_abs_diff": float(np.abs(ref - got).max()),
           "encoder_ms_per_image_batch32_vm": e2e["encoder_ms_per_image_batch32"], "auc": {}}
    for kind in ["all"] + sorted(set(kinds) - {"positive"}):
        keep = (labels == 1) | ((kinds == kind) if kind != "all" else True)
        out["auc"][kind] = {"fp32_reference": auc(labels[keep], ref[:n_ex][keep]), "int8_e2e": auc(labels[keep], got[:n_ex][keep])}
    d = paired_auc_difference(labels, got[:n_ex], ref[:n_ex], outfits, boot)
    out["auc"]["all"]["difference_int8_minus_fp32"] = d
    fq = spec["fitb"]
    pr, pg, correct, p = [], [], [], n_ex
    for q in fq:
        pr.append(ref[p : p + q["n"]])
        pg.append(got[p : p + q["n"]])
        correct.append(q["correct"])
        p += q["n"]
    out["fitb_slot"] = {"questions": len(fq),
                        "fp32_reference": float(np.mean([fitb_question_stats(s, c)[0] for s, c in zip(pr, correct)])),
                        "int8_e2e": float(np.mean([fitb_question_stats(s, c)[0] for s, c in zip(pg, correct)])),
                        "same_top_choice": float(np.mean([np.argmax(a) == np.argmax(b) for a, b in zip(pr, pg)])),
                        "difference_int8_minus_fp32": paired_fitb_difference(pg, pr, correct, [q["outfit"] for q in fq], boot)}
    write_json(REPORTS_DIR / "results" / "export_v3_e2e.json", out)
    print(json.dumps(out, indent=1)[:2500])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
