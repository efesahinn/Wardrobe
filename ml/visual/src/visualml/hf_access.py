"""Checks and (optionally) performs the gated Polyvore download from Hugging Face.

Security rules this module follows:
* It never prints, logs or writes a token. It only reports whether one is set.
* It never asks for a token. Authenticate in your own terminal first:
      hf auth login                (or: huggingface-cli login)
  or set HF_TOKEN in that shell session only. Use a fine-grained, read-only
  token. Never paste it into chat, a notebook output, a config file or git.
* It downloads only the files listed in configs/visual.json, never pickles,
  and only after a disk-space check and an explicit --yes.

Commands:
    python -m visualml.hf_access check
    python -m visualml.hf_access download --part metadata --part disjoint_questions [--part disjoint_images] --yes
"""

from __future__ import annotations

import argparse
import os
import shutil
import urllib.error
import urllib.request

from .common import REPORTS_DIR, data_dir, visual_config, write_json

TOKEN_VARIABLES = ("HF_TOKEN", "HUGGING_FACE_HUB_TOKEN", "HUGGINGFACE_TOKEN")


def token_present() -> dict:
    """Booleans only; the token value is never returned."""
    env = {name: bool(os.environ.get(name)) for name in TOKEN_VARIABLES}
    stored = False
    try:
        from huggingface_hub import get_token

        stored = get_token() is not None
    except Exception:  # library missing or broken: treat as no token
        stored = False
    return {"environment_variables_set": env, "token_available_to_huggingface_hub": stored}


def reachability(url: str = "https://huggingface.co/api/datasets/mvasil/polyvore-outfits") -> dict:
    request = urllib.request.Request(url, method="GET", headers={"User-Agent": "wardrobe-visual-ml"})
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return {"url": url, "reachable": True, "status": response.status}
    except urllib.error.HTTPError as error:
        # 401/403 from Hugging Face itself means reachable but not authorized;
        # a 403 from a local proxy means the network blocks the host.
        body = error.read(300).decode("utf-8", "replace") if hasattr(error, "read") else ""
        blocked = "connect_rejected" in body or "proxy" in body.lower() or "allowlist" in body.lower()
        return {"url": url, "reachable": not blocked, "status": error.code, "blocked_by_network_policy": blocked}
    except urllib.error.URLError as error:  # includes a proxy refusing the CONNECT tunnel
        reason = str(error.reason)
        return {"url": url, "reachable": False, "error": "URLError",
                "blocked_by_network_policy": "403" in reason or "tunnel" in reason.lower()}
    except Exception as error:  # TLS, timeout
        return {"url": url, "reachable": False, "error": type(error).__name__}


def check(repo_id: str) -> dict:
    report = {"repo_id": repo_id, "token": token_present(), "network": reachability(f"https://huggingface.co/api/datasets/{repo_id}")}
    if report["network"].get("reachable") and report["token"]["token_available_to_huggingface_hub"]:
        try:
            from huggingface_hub import HfApi

            api = HfApi()
            info = api.dataset_info(repo_id)
            report["dataset_revision"] = info.sha
            report["gated"] = getattr(info, "gated", None)
            report["authorized"] = True
            report["account"] = api.whoami().get("name")
        except Exception as error:
            report["authorized"] = False
            report["error"] = type(error).__name__
    else:
        report["authorized"] = None
    report["disk_free_bytes_at_data_dir"] = shutil.disk_usage(_existing_parent(data_dir())).free
    return report


def _existing_parent(path):
    while not path.exists():
        path = path.parent
    return path


def download(parts: list[str], yes: bool) -> dict:
    cfg = visual_config()["polyvore"]
    patterns = [p for part in parts for p in cfg["download_patterns"][part]]
    expected = sum(cfg["expected_bytes"].get(part, 0) for part in parts)
    target = data_dir() / "polyvore"
    free = shutil.disk_usage(_existing_parent(target)).free
    print(f"parts={parts} expected download about {expected / 1e9:.2f} GB, free disk {free / 1e9:.1f} GB, target {target}")
    if free < expected * 1.5 + 2e9:
        raise SystemExit("Not enough free disk space for this download plus working space.")
    if not yes:
        raise SystemExit("Nothing downloaded. Re-run with --yes after reading the dataset licence (reports/licensing.md).")
    from huggingface_hub import snapshot_download

    path = snapshot_download(repo_id=cfg["repo_id"], repo_type="dataset", revision=cfg["revision"], allow_patterns=patterns,
                             ignore_patterns=cfg["never_download"], local_dir=str(target))
    from huggingface_hub import HfApi

    revision = HfApi().dataset_info(cfg["repo_id"]).sha
    log = {"repo_id": cfg["repo_id"], "revision": revision, "parts": parts, "patterns": patterns}
    write_json(target / "download_log.json", log)
    print(f"downloaded to {path} at revision {revision}; pin it in configs/visual.json -> polyvore.revision")
    return log


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Hugging Face access check / Polyvore download")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("check")
    dl = sub.add_parser("download")
    dl.add_argument("--part", action="append", required=True, choices=sorted(visual_config()["polyvore"]["download_patterns"]))
    dl.add_argument("--yes", action="store_true")
    args = parser.parse_args(argv)
    if args.command == "check":
        report = check(visual_config()["polyvore"]["repo_id"])
        write_json(REPORTS_DIR / "results" / "hf_access_check.json", report)
        print(report)
    else:
        download(args.part, args.yes)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
