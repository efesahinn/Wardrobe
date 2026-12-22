"""Reports the compute environment before any large job.

    python -m visualml.env_report
"""

from __future__ import annotations

import importlib.metadata as md
import os
import platform
import shutil

from .common import REPORTS_DIR, data_dir, write_json

PACKAGES = ("torch", "torchvision", "open_clip_torch", "timm", "numpy", "scikit-learn", "scipy", "pillow", "pyarrow",
            "onnx", "onnxruntime", "huggingface_hub", "transformers", "pytest")


def _memory_bytes() -> int | None:
    try:
        with open("/proc/meminfo", encoding="utf-8") as handle:
            for line in handle:
                if line.startswith("MemTotal:"):
                    return int(line.split()[1]) * 1024
    except OSError:
        pass
    try:
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    except (ValueError, OSError, AttributeError):
        return None


def _cpu_model() -> str:
    try:
        with open("/proc/cpuinfo", encoding="utf-8") as handle:
            for line in handle:
                if line.startswith("model name"):
                    return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return platform.processor() or platform.machine()


def report() -> dict:
    target = data_dir()
    while not target.exists():
        target = target.parent
    disk = shutil.disk_usage(target)
    gpu = {"cuda": False, "mps": False}
    try:
        import torch

        gpu["cuda"] = torch.cuda.is_available()
        if gpu["cuda"]:
            props = torch.cuda.get_device_properties(0)
            gpu.update(name=props.name, memory_bytes=props.total_memory)
        gpu["mps"] = bool(getattr(torch.backends, "mps", None) and torch.backends.mps.is_available())
    except ImportError:
        pass
    versions = {}
    for name in PACKAGES:
        try:
            versions[name] = md.version(name)
        except md.PackageNotFoundError:
            versions[name] = None
    return {"python": platform.python_version(), "platform": platform.platform(), "cpu": _cpu_model(),
            "cpu_count": os.cpu_count(), "memory_bytes": _memory_bytes(), "gpu": gpu,
            "disk_free_bytes": disk.free, "disk_total_bytes": disk.total, "packages": versions}


def main() -> int:
    result = report()
    write_json(REPORTS_DIR / "results" / "compute_environment.json", result)
    print(result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
