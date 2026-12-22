"""Final v3 evaluation: selected model + comparisons, scored once on clean test.

    python -m visualml.final_v3

Steps:
1. Pick the configuration from the validation search (polyvore_v3_search.jsonl)
   with the pre-registered rule plus a minority guard.
2. Train it with three seeds; train the comparison models that the search did
   not already produce (colour-only, text-embedding, controls).
3. Score every model and baseline on the SAME clean test examples; bootstrap
   intervals by outfit; per styling segment, slot, negative kind; colour
   diagnostics; leakage inflation on the removed "seen garment" test outfits.
4. Write results JSON and contact-sheet specs (rendered where the images are).
"""

from __future__ import annotations

import io
import json
import time
from collections import defaultdict

import numpy as np
import torch

from .color import INDEX as C
from .common import REPORTS_DIR, write_json
from .evaluate import measure_latency
from .metadata_baseline import MetadataBaseline
from .metrics import OutfitBootstrap, auc, fitb_question_stats, paired_auc_difference, paired_fitb_difference, weighted_auc
from .models_v3 import CompatV3
from .polyvore_v3 import WORK, Context, best_so_far, load_search, make_val_eval, model_key, run_configs
from .sets import fitb_as_examples
from .train_v3 import SELECTION_COMPONENTS, RunConfig, eval_scores, score, summary_metrics, train_run

RESULTS = REPORTS_DIR / "results"
SPECS = WORK / "specs"
MINORITY_GUARD = 0.03


def choose(rows: list[dict]) -> tuple[dict, dict]:
    stage1 = [r for r in rows if r["stage"] == "stage1"]
    reference = max(stage1, key=lambda r: r["val_selection"])
    candidates = [r for r in rows if not r["config"].get("control")]
    ordered = sorted(candidates, key=lambda r: -r["val_selection"])
    floor = reference["val"]["minority_fitb_slot"] - MINORITY_GUARD
    allowed = [r for r in ordered if r["val"]["minority_fitb_slot"] >= floor]
    chosen = best_so_far(allowed)
    return chosen, {"reference": reference["config"]["name"], "reference_minority_fitb": reference["val"]["minority_fitb_slot"],
                    "minority_floor": floor, "rejected_by_guard": [r["config"]["name"] for r in ordered if r not in allowed]}


def womenswear_reselect(ctx: Context, rows: list[dict], tolerance: float = 0.003, log=print) -> tuple[dict, list[dict]]:
    """Product decision of 2026-12-22: the first release targets womenswear.
    Every saved seed-0 checkpoint from the search is re-scored on VALIDATION
    (no retraining, test untouched): the selection value is the same seven
    components, computed on womenswear validation outfits only. Within
    `tolerance` of the best, the simpler configuration wins."""
    examples, fitb = ctx.evalsets["valid"]
    women = ctx.segment_ids("valid", "womenswear")
    minority = ctx.minority("valid")
    table, seen = [], set()
    for r in rows:
        c = {k: v for k, v in r["config"].items() if k != "name"}
        if c.get("control") or c.get("seed", 0) != 0 or not c.get("use_emb") or r["config"]["name"] in seen:
            continue
        seen.add(r["config"]["name"])
        model = load_model(c, ctx)
        if model is None:
            continue
        ex, fb = eval_scores(lambda t: score(model, ctx.store, t), examples, fitb)
        w = summary_metrics(examples, ex, fitb, fb, women)
        mino = summary_metrics(examples, ex, fitb, fb, minority)
        overall = summary_metrics(examples, ex, fitb, fb)
        value = float(np.mean([(w[k] - 0.25) / 0.75 if k.startswith("fitb") else (w[k] - 0.5) / 0.5 for k in SELECTION_COMPONENTS]))
        table.append({"name": r["config"]["name"], "config": c, "womenswear_selection": value,
                      "womenswear": {k: round(w[k], 4) for k in SELECTION_COMPONENTS},
                      "overall": {k: round(overall[k], 4) for k in SELECTION_COMPONENTS},
                      "non_womenswear_fitb_slot": round(mino["fitb_slot"], 4), "old_selection": r["val_selection"]})
        log(f"  val womenswear {value:.4f}  {r['config']['name']}")
    top = max(t["womenswear_selection"] for t in table)
    eligible = [t for t in table if t["womenswear_selection"] >= top - tolerance]

    def complexity(t):
        c = t["config"]
        return (c["head"] == "pairwise", int(c["use_color"]) + int(c["use_meta"]), len(c["train_mix"]), -t["womenswear_selection"])

    chosen = min(eligible, key=complexity)
    write_json(RESULTS / "polyvore_v3_womenswear_selection.json",
               {"rule": womenswear_reselect.__doc__.strip(), "val_womenswear_outfits": len(women), "chosen": chosen["name"],
                "candidates": sorted(table, key=lambda t: -t["womenswear_selection"])})
    return chosen, table


def load_model(cfg_dict: dict, ctx: Context) -> CompatV3 | None:
    cfg = RunConfig(**{k: v for k, v in cfg_dict.items() if k != "name"})
    path = WORK / f"model_{model_key(cfg)}.pt"
    if not path.exists():
        return None
    model = CompatV3(cfg.head, ctx.store.emb.shape[1], 5, ctx.store.n_fine, ctx.store.n_cword, cfg.use_emb, cfg.use_color,
                     cfg.use_meta, ctx.store.color.shape[1], cfg.d, cfg.dropout)
    model.load_state_dict(torch.load(path, map_location="cpu", weights_only=True))
    return model.eval()


def train_or_load(cfg: RunConfig, ctx: Context, tag: str, log=print):
    model = load_model(cfg.__dict__, ctx)
    if model is None:
        run_configs(ctx, [cfg], tag, log)
        model = load_model(cfg.__dict__, ctx)
    return model


# ------------------------------------------------------------------ metrics with intervals
def with_ci(examples, ex_scores, fitb_sets, fitb_scores, boot: OutfitBootstrap | None, keep: set | None = None) -> dict:
    base = summary_metrics(examples, ex_scores, fitb_sets, fitb_scores, keep)
    if boot is None:
        return base
    labels = np.array([e.label for e in examples])
    sel = np.array([keep is None or e.outfit_id in keep for e in examples])
    ids = [e.outfit_id for e in examples]
    W = boot.weights(ids)
    for kind in ("all", "same_fine", "color_changed", "type_swap", "color_matched", "formality_swap", "season_swap"):
        mask = sel & ((labels == 1) | (np.array([e.kind for e in examples]) == kind) if kind != "all" else sel)
        if mask.sum() < 20 or (labels[mask] == 0).sum() < 10:
            continue
        samples = [weighted_auc(labels[mask], ex_scores[mask], w[mask]) for w in W]
        base[f"auc_{kind}_ci95"] = [float(np.nanquantile(samples, 0.025)), float(np.nanquantile(samples, 0.975))]
    for name, qs in fitb_sets.items():
        idx = [i for i, q in enumerate(qs) if keep is None or q.outfit_id in keep]
        if len(idx) < 10:
            continue
        credit = np.array([fitb_question_stats(fitb_scores[name][i], qs[i].correct)[0] for i in idx])
        w = boot.weights([qs[i].outfit_id for i in idx])
        samples = (w * credit).sum(1) / np.clip(w.sum(1), 1e-9, None)
        base[f"fitb_{name}_ci95"] = [float(np.quantile(samples, 0.025)), float(np.quantile(samples, 0.975))]
    return base


def colour_diagnostics(ctx: Context, qs, scores) -> dict:
    """In colour-FITB questions every candidate has the same garment type.
    similar_pick: the chosen candidate is the one closest in dominant colour
    to the rest of the outfit. A model that just prefers matching colours
    picks it far more often than the real answers are that candidate.
    neutral_pick: the chosen candidate is a neutral (achromatic) garment."""
    info = ctx.info
    model_sim = truth_sim = model_neutral = truth_neutral = n = 0
    for q, s in zip(qs, scores):
        ctx_dom = np.stack([info[i].dom for i in q.context])
        dist = [float(np.min(np.linalg.norm(ctx_dom - info[c].dom, axis=1))) for c in q.candidates]
        closest = int(np.argmin(dist))
        pick = int(np.argmax(s))
        neutral = [ctx.store.color[ctx.store.row[c], C["neutral_frac"]] >= 0.6 for c in q.candidates]
        model_sim += pick == closest
        truth_sim += q.correct == closest
        model_neutral += neutral[pick]
        truth_neutral += neutral[q.correct]
        n += 1
    return {"questions": n, "model_picks_closest_colour": model_sim / max(n, 1), "answer_is_closest_colour": truth_sim / max(n, 1),
            "model_picks_neutral": model_neutral / max(n, 1), "answer_is_neutral": truth_neutral / max(n, 1)}


def chromatic_answer_fitb(ctx, qs, scores) -> dict:
    """Colour-FITB restricted to questions whose correct answer is chromatic:
    a model that only learned 'neutral is safe' fails here."""
    keep = [k for k, q in enumerate(qs) if ctx.store.color[ctx.store.row[q.candidates[q.correct]], C["neutral_frac"]] < 0.6]
    credit = [fitb_question_stats(scores[k], qs[k].correct)[0] for k in keep]
    return {"questions": len(keep), "fitb": float(np.mean(credit)) if credit else float("nan")}


# ------------------------------------------------------------------ baselines
def cosine_scorer(ctx):
    E = ctx.store.emb

    def run(tuples):
        out = np.empty(len(tuples))
        for k, t in enumerate(tuples):
            v = E[[ctx.store.row[i] for i in t]]
            s = v @ v.T
            n = len(t)
            out[k] = (s.sum() - np.trace(s)) / (n * (n - 1))
        return out

    return run


def colour_similarity_scorer(ctx):
    """Untrained 'matching colours are good' rule: minus mean dominant-colour distance."""
    def run(tuples):
        out = np.empty(len(tuples))
        for k, t in enumerate(tuples):
            d = np.stack([ctx.info[i].dom for i in t])
            dist = np.linalg.norm(d[:, None] - d[None], axis=-1)
            n = len(t)
            out[k] = -dist.sum() / (n * (n - 1))
        return out

    return run


def metadata_scorer(ctx):
    from .sets import Example

    attrs = {i: {"fine": f, "color": c} for i, f, c in zip(ctx.ids, ctx.meta["fine"], ctx.meta["cword"])}
    rng = np.random.default_rng(0)
    from .swaps import make_swap

    train_examples = []
    for outfit_id, items in ctx.outfits["train"]:
        train_examples.append(Example(outfit_id, tuple(items), 1, "positive"))
        for kind in ("random_all", "one_swap", "same_fine", "color_changed"):
            s = make_swap(kind, outfit_id, tuple(items), ctx.pools["train"], rng, ctx.forbidden)
            if s is not None:
                train_examples.append(s)
    model = MetadataBaseline(attrs).fit({o: tuple(i) for o, i in ctx.outfits["train"]}, train_examples, ctx.evalsets["valid"][0])
    return model, {"C": model.C, "val_auc": model.val_auc}


# ------------------------------------------------------------------ main
def main(argv=None) -> int:
    torch.set_num_threads(2)
    started = time.time()
    log = print
    rows = load_search()
    chosen_row, guard = choose(rows)
    ctx = Context("image")
    w_row, _ = womenswear_reselect(ctx, rows, log=log)
    chosen = w_row["config"]
    log(f"chosen (womenswear-primary validation rule): {w_row['name']} ({w_row['womenswear_selection']:.4f})")
    models, notes = {}, {"selection": {"rule": "womenswear-primary validation selection (product decision 2026-12-22)",
                                       "chosen": w_row["name"], "val_womenswear_selection": w_row["womenswear_selection"],
                                       "val_womenswear": w_row["womenswear"],
                                       "previous_rule_choice": chosen_row["config"]["name"], **guard}}
    for seed in (0, 1, 2):
        models[f"chosen#seed{seed}"] = train_or_load(RunConfig(**(chosen | {"seed": seed})), ctx, "final", log)
    # feature ablation with the chosen head / loss / sampling / negatives
    for name, flags in (("visual_only", dict(use_emb=True, use_color=False, use_meta=False)),
                        ("visual+colour", dict(use_emb=True, use_color=True, use_meta=False)),
                        ("visual+metadata", dict(use_emb=True, use_color=False, use_meta=True)),
                        ("visual+colour+metadata", dict(use_emb=True, use_color=True, use_meta=True)),
                        ("colour_only", dict(use_emb=False, use_color=True, use_meta=False)),
                        ("metadata_only_neural", dict(use_emb=False, use_color=False, use_meta=True))):
        models[f"ablation:{name}"] = train_or_load(RunConfig(**(chosen | flags | {"seed": 0})), ctx, "final", log)
    other_head = "pairwise" if chosen["head"] == "set_pool" else "set_pool"
    models[f"head:{other_head}"] = train_or_load(RunConfig(**(chosen | {"head": other_head, "seed": 0})), ctx, "final", log)
    for control in ("slot_only", "shuffled_labels"):
        models[f"control:{control}"] = train_or_load(RunConfig(**(chosen | {"control": control, "seed": 0})), ctx, "final", log)
    # Loss and sampling comparisons are reported from the validation search
    # (stages 2 and 3); they are not retrained for test.

    text_ctx = Context("text")
    text_model = None
    cfg_text = RunConfig(**(chosen | {"embeddings": "text", "seed": 0}))
    text_model = load_model(cfg_text.__dict__, text_ctx)
    if text_model is None:
        text_model, _ = train_run(cfg_text, text_ctx.store, text_ctx.outfits["train"], text_ctx.pools["train"], text_ctx.forbidden,
                                  text_ctx.group_of, make_val_eval(text_ctx), log)
        torch.save(text_model.state_dict(), WORK / f"model_{model_key(cfg_text)}.pt")

    meta_model, meta_info = metadata_scorer(ctx)
    notes["metadata_baseline"] = meta_info

    scorers = {name: (lambda m: (lambda t: score(m, ctx.store, t)))(m) for name, m in models.items() if not name.startswith("control:slot")}
    scorers["control:slot_only"] = lambda t: score(models["control:slot_only"], ctx.store, t, zero=True)
    scorers["text_embedding"] = lambda t: score(text_model, text_ctx.store, t)
    scorers["baseline:metadata_pmi_lr"] = meta_model
    scorers["baseline:image_cosine"] = cosine_scorer(ctx)
    scorers["baseline:colour_similarity"] = colour_similarity_scorer(ctx)

    test_ex, test_fitb = ctx.evalsets["test"]
    seen_ex, seen_fitb = ctx.evalsets["seen_test"]
    boot = OutfitBootstrap([e.outfit_id for e in test_ex], 500, 2026)
    segments = {seg: ctx.segment_ids("test", seg) for seg in ("menswear", "mixed", "neutral", "womenswear")}
    segments["minority (menswear+mixed+neutral)"] = ctx.minority("test")
    seen_ids = {o for o, _ in ctx.seen_test}
    clean_test_ids = {o for o, _ in ctx.outfits["test"]}

    results = {"notes": notes, "test_sizes": {"outfits": len(ctx.outfits["test"]), "examples": len(test_ex),
                                              "fitb": {k: len(v) for k, v in test_fitb.items()},
                                              "segments": {k: len(v) for k, v in segments.items()}},
               "models": {}, "segments": {}, "colour": {}, "seen_garment": {}}
    all_scores = {}
    for name, scorer in scorers.items():
        t0 = time.time()
        ex, fb = eval_scores(scorer, test_ex, test_fitb)
        all_scores[name] = (ex, fb)
        primary = name.startswith("chosen#seed0") or name.startswith("baseline:metadata") or name in ("ablation:visual_only", "text_embedding")
        results["models"][name] = with_ci(test_ex, ex, test_fitb, fb, boot if primary else None)
        results["colour"][name] = {"diagnostics": colour_diagnostics(ctx, test_fitb["color"], fb["color"]),
                                   "chromatic_answer_fitb_color": chromatic_answer_fitb(ctx, test_fitb["color"], fb["color"])}
        if primary or name.startswith("chosen") or name.startswith("ablation:") or name.startswith("head:"):
            results["segments"][name] = {seg: with_ci(test_ex, ex, test_fitb, fb, boot if primary else None, keep)
                                         for seg, keep in segments.items()}
        log(f"  scored {name} ({time.time() - t0:.0f}s)")
    # leakage inflation: the chosen model on test outfits removed for sharing garments with training
    for name in ("chosen#seed0", "baseline:metadata_pmi_lr"):
        ex, fb = eval_scores(scorers[name], seen_ex, seen_fitb)
        results["seen_garment"][name] = summary_metrics(seen_ex, ex, seen_fitb, fb, seen_ids)
        results["seen_garment"][name + " (clean outfits scored in the same pool)"] = summary_metrics(seen_ex, ex, seen_fitb, fb, clean_test_ids)
    # paired comparisons on the same examples
    labels = [e.label for e in test_ex]
    ids = [e.outfit_id for e in test_ex]
    pairs = {}
    for other in ("baseline:metadata_pmi_lr", "ablation:visual_only", "text_embedding", "baseline:colour_similarity"):
        a, b = all_scores["chosen#seed0"], all_scores[other]
        pairs[f"chosen - {other}"] = {
            "auc_all": paired_auc_difference(labels, a[0], b[0], ids, boot),
            **{f"fitb_{k}": paired_fitb_difference(a[1][k], b[1][k], [q.correct for q in test_fitb[k]], [q.outfit_id for q in test_fitb[k]], boot)
               for k in test_fitb}}
    results["paired"] = pairs
    seeds = [results["models"][f"chosen#seed{s}"] for s in (0, 1, 2)]
    results["seed_spread"] = {k: [round(s[k], 4) for s in seeds] for k in ("auc_all", "fitb_slot", "fitb_fine", "fitb_color", "auc_same_fine", "auc_color_changed", "auc_type_swap")}
    # by blank slot (chosen vs metadata)
    by_slot = {}
    for name in ("chosen#seed0", "baseline:metadata_pmi_lr", "ablation:visual_only"):
        fb = all_scores[name][1]["slot"]
        acc = defaultdict(list)
        for q, s in zip(test_fitb["slot"], fb):
            acc[q.blank_slot].append(fitb_question_stats(s, q.correct)[0])
        by_slot[name] = {k: {"fitb": float(np.mean(v)), "n": len(v)} for k, v in sorted(acc.items())}
    results["fitb_slot_by_blank_slot"] = by_slot
    results["size_and_speed"] = size_and_speed(models["chosen#seed0"], ctx)
    results["seconds"] = round(time.time() - started, 1)
    write_json(RESULTS / "polyvore_v3_final.json", results)
    write_specs(ctx, test_ex, test_fitb, all_scores)
    torch.save(models["chosen#seed0"].state_dict(), WORK / "chosen_head.pt")
    write_json(WORK / "chosen_head_config.json", models["chosen#seed0"].config | {"color_mean": ctx.store.color_mean.tolist(),
                                                                                  "color_std": ctx.store.color_std.tolist(),
                                                                                  "fine_vocab": ctx.meta["fine_vocab"], "cword_vocab": ctx.meta["cword_vocab"]})
    log(f"done in {time.time() - started:.0f}s")
    return 0


def size_and_speed(model, ctx) -> dict:
    buffer = io.BytesIO()
    torch.save(model.state_dict(), buffer)
    rng = np.random.default_rng(0)
    outfits = [items for _, items in ctx.outfits["test"]]
    torch.set_num_threads(1)

    def run(n):
        score(model, ctx.store, [tuple(outfits[k]) for k in rng.integers(len(outfits), size=n)])

    latency = measure_latency(run, sizes=(1, 100, 1000), repeats=10)
    torch.set_num_threads(2)
    return {"parameters": sum(p.numel() for p in model.parameters()), "state_dict_bytes": len(buffer.getvalue()),
            "latency_ms_1_thread": latency, "note": "head only on cached embeddings and colour vectors, PyTorch CPU"}


# ------------------------------------------------------------------ contact sheets
def _label(ctx, item_id):
    k = ctx.store.row[item_id]
    return f"{ctx.meta['slot'][k][:5]}:{ctx.meta['fine_name'][k][:14]}"


def _split_of(ctx, outfit_id):
    return "test"


def _row(ctx, caption, items, split="test"):
    return {"caption": caption, "items": [{"id": i, "split": split, "label": _label(ctx, i)} for i in items if i != "|"]}


def write_specs(ctx, test_ex, test_fitb, all_scores) -> None:
    SPECS.mkdir(parents=True, exist_ok=True)
    chosen_ex, chosen_fb = all_scores["chosen#seed0"]
    meta_ex, meta_fb = all_scores["baseline:metadata_pmi_lr"]
    pos = [k for k, e in enumerate(test_ex) if e.label == 1]
    order = sorted(pos, key=lambda k: -chosen_ex[k])
    seg = ctx.segments

    def outfit_caption(k):
        e = test_ex[k]
        return f"score {chosen_ex[k]:+.2f} | metadata {meta_ex[k]:+.2f} | {seg[e.outfit_id]['segment']} | outfit {e.outfit_id}"

    specs = {
        "v3_top_real_outfits": [_row(ctx, outfit_caption(k), test_ex[k].items) for k in order[:12]],
        "v3_bottom_real_outfits": [_row(ctx, outfit_caption(k), test_ex[k].items) for k in order[-12:]],
    }
    # minority segments, highest and lowest
    mino = [k for k in order if seg[test_ex[k].outfit_id]["segment"] in ("menswear", "mixed")]
    specs["v3_menswear_mixed_ranked"] = [_row(ctx, outfit_caption(k), test_ex[k].items) for k in mino[:8] + mino[-6:]]

    def fitb_rows(name, qs, a, b, predicate, limit=10):
        out = []
        for q, sa, sb in zip(qs, a, b):
            if predicate(q, sa, sb):
                pa, pb = int(np.argmax(sa)), int(np.argmax(sb))
                cap = (f"{name}: real={q.correct} model picks {pa} ({sa[pa]:+.2f}) metadata picks {pb} | "
                       + " ".join(f"[{j}] m{sa[j]:+.2f}/b{sb[j]:+.2f}" for j in range(len(q.candidates))))
                out.append(_row(ctx, cap, list(q.context) + ["|"] + list(q.candidates)))
            if len(out) >= limit:
                break
        return out

    model_right = lambda q, sa, sb: int(np.argmax(sa)) == q.correct and int(np.argmax(sb)) != q.correct
    model_wrong = lambda q, sa, sb: int(np.argmax(sa)) != q.correct and int(np.argmax(sb)) == q.correct
    specs["v3_disagree_model_right"] = fitb_rows("slot", test_fitb["slot"], chosen_fb["slot"], meta_fb["slot"], model_right)
    specs["v3_disagree_metadata_right"] = fitb_rows("slot", test_fitb["slot"], chosen_fb["slot"], meta_fb["slot"], model_wrong)
    specs["v3_colour_decides"] = fitb_rows("colour", test_fitb["color"], chosen_fb["color"], meta_fb["color"],
                                           lambda q, sa, sb: int(np.argmax(sa)) == q.correct, 10)
    specs["v3_colour_model_wrong"] = fitb_rows("colour", test_fitb["color"], chosen_fb["color"], meta_fb["color"],
                                               lambda q, sa, sb: int(np.argmax(sa)) != q.correct, 8)
    # garment type decides: real outfit vs its type swap
    by_outfit = defaultdict(dict)
    for k, e in enumerate(test_ex):
        if e.kind in ("positive", "type_swap", "formality_swap", "season_swap"):
            by_outfit[e.outfit_id][e.kind] = k
    type_rows = []
    for outfit_id, d in by_outfit.items():
        for kind in ("type_swap", "formality_swap", "season_swap"):
            if "positive" in d and kind in d and len(type_rows) < 14:
                p, n = d["positive"], d[kind]
                if kind != "type_swap" or len(type_rows) < 6:
                    type_rows.append(_row(ctx, f"REAL score {chosen_ex[p]:+.2f}", test_ex[p].items))
                    type_rows.append(_row(ctx, f"{kind} score {chosen_ex[n]:+.2f} ({'model prefers real' if chosen_ex[p] > chosen_ex[n] else 'model prefers swap'})", test_ex[n].items))
    specs["v3_garment_type_decides"] = type_rows
    for name, rows in specs.items():
        clean_rows = []
        for r in rows:
            r["items"] = [it for it in r["items"] if it["id"] != "|"]
            for it in r["items"]:
                it["split"] = "test"
            clean_rows.append(r)
        write_json(SPECS / f"{name}.json", {"title": name.replace("_", " "), "rows": clean_rows})


if __name__ == "__main__":
    raise SystemExit(main())
