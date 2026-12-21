"""Read-only access to the existing metadata pipeline in ml/src.

ml/src is loaded as a package under the alias `wardrobe_ml_src`, so its
relative imports work and nothing clashes with this package. Its data folders
are redirected into ml/visual/data/fashionstylist (git-ignored), so running an
experiment never writes inside ml/ outside ml/visual. No file of ml/src is
modified.
"""

from __future__ import annotations

import importlib
import importlib.util
import sys
from pathlib import Path

from .common import ML_ROOT, data_dir

ALIAS = "wardrobe_ml_src"
MODULES = ("common", "normalization", "download_data", "preprocessing", "splitting", "feature_engineering", "negatives",
           "training", "evaluation", "baselines", "scorer", "run_pipeline")


def load_legacy(redirect_data: bool = True):
    previous = sys.dont_write_bytecode
    sys.dont_write_bytecode = True  # leave no __pycache__ behind in ml/src
    try:
        return _load(redirect_data)
    finally:
        sys.dont_write_bytecode = previous


def _load(redirect_data: bool):
    if ALIAS not in sys.modules:
        spec = importlib.util.spec_from_file_location(ALIAS, ML_ROOT / "src" / "__init__.py",
                                                      submodule_search_locations=[str(ML_ROOT / "src")])
        package = importlib.util.module_from_spec(spec)
        sys.modules[ALIAS] = package
        spec.loader.exec_module(package)
    modules = {name: importlib.import_module(f"{ALIAS}.{name}") for name in MODULES}
    if redirect_data:
        root = data_dir() / "fashionstylist"
        raw, processed = root / "raw", root / "processed"
        for module in modules.values():
            if hasattr(module, "RAW_DIR"):
                module.RAW_DIR = raw
            if hasattr(module, "PROCESSED_DIR"):
                module.PROCESSED_DIR = processed
    return modules


def legacy_paths() -> dict:
    root = data_dir() / "fashionstylist"
    return {"raw": root / "raw", "processed": root / "processed"}
