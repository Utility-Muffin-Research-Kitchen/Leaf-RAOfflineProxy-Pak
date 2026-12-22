#!/usr/bin/env python3
"""Verify every assembled app module compiles and imports with no warnings.

Xylem runs the app on the image's own Python (newer than the bundled 3.13
on stock MLP1). Running every module under DeprecationWarning and
SyntaxWarning as errors on the host Python catches removals and invalid
escapes before a Xylem Python bump does.

Run: python3 scripts/app-imports-test.py (after scripts/assemble-app.sh)
"""
from __future__ import annotations

import os
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "build" / "mlp1" / "app" / "raofflineproxy"

if not APP.is_dir():
    sys.exit(f"assembled app missing: {APP} (run scripts/assemble-app.sh)")

modules = sorted(path for path in APP.glob("*.py") if path.is_file())
if not modules:
    sys.exit(f"no Python modules found under {APP}")

child = """
import importlib
import pathlib
import sys

app = pathlib.Path(sys.argv[1])
paths = sorted(p for p in app.glob("*.py") if p.is_file())
for path in paths:
    compile(path.read_text(encoding="utf-8"), str(path), "exec")

imported = []
importlib.import_module("raofflineproxy")
imported.append("raofflineproxy")
for path in paths:
    if path.name == "__init__.py":
        continue
    name = f"raofflineproxy.{path.stem}"
    importlib.import_module(name)
    imported.append(name)

image_cache = sys.modules.get("raofflineproxy.image_cache")
if image_cache is not None and hasattr(image_cache, "shutdown_image_downloads"):
    image_cache.shutdown_image_downloads()

print(f"app-imports-test: ok ({len(imported)} modules on Python {sys.version.split()[0]})")
"""

with tempfile.TemporaryDirectory(prefix="raop-imports-") as tmp:
    env = dict(os.environ)
    env["PYTHONPATH"] = str(APP.parent)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTHONNOUSERSITE"] = "1"
    env["RAOFFLINEPROXY_CONFIG_DIR"] = str(pathlib.Path(tmp) / "config")
    env.pop("PYTHONHOME", None)

    result = subprocess.run(
        [
            sys.executable,
            "-B",
            "-W",
            "error::DeprecationWarning",
            "-W",
            "error::SyntaxWarning",
            "-c",
            child,
            str(APP),
        ],
        env=env,
        check=False,
    )
    if result.returncode != 0:
        sys.exit(result.returncode)
