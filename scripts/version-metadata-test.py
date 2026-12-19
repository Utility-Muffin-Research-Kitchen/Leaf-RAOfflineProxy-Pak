#!/usr/bin/env python3
"""One truthful version pair across the source, before anything is built.

The packager overwrites the generated manifest from release-lock.json, so a
disagreeing pak.json or floor/requirements never reaches the real ZIP. That is
exactly why drift survived here: 0.1.0 shipped with pak.json saying 0.11.0,
the floor's requirements saying 0.11.0, and the lock (and the published row)
saying 0.10.0. Every copy has to agree, or the next reader believes the wrong
one.

Checks:
- pak.json, release-lock.json and floor/requirements carry the same
  min_leaf_version / min_jawaka_version, and the same pak_version;
- the floor launcher hardcodes no version of its own;
- the catalog smoke reads its versions from the lock, not from literals;
- pak_version is not a version that is already tagged (a published row is
  immutable, so a changed build must carry a new version), unless this commit
  is the tagged one;
- floor_version is below pak_version.

Run: python3 scripts/version-metadata-test.py
"""
from __future__ import annotations

import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERSION = re.compile(r"\b\d+\.\d+\.\d+\b")
# Paths that cannot reach the package: Markdown, docs/, CI and host test scripts.
RELEASE_NEUTRAL = re.compile(r"(.*\.md|docs/.*|\.github/.*|scripts/[^/]*-test\.(py|sh))$")

failures: list[str] = []


def check(ok: bool, what: str) -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {what}")
    if not ok:
        failures.append(what)


def parse(value: str) -> tuple[int, ...]:
    return tuple(int(part) for part in value.split("."))


lock = json.loads((ROOT / "release-lock.json").read_text(encoding="utf-8"))
manifest = json.loads((ROOT / "pak.json").read_text(encoding="utf-8"))
floor_leaf = (ROOT / "floor" / "requirements" / "min-leaf-version").read_text().strip()
floor_jawaka = (ROOT / "floor" / "requirements" / "min-jawaka-version").read_text().strip()

check(manifest["pak_version"] == lock["pak_version"],
      f"pak.json pak_version {manifest['pak_version']} == lock {lock['pak_version']}")
for key in ("min_leaf_version", "min_jawaka_version"):
    check(manifest[key] == lock[key], f"pak.json {key} {manifest[key]} == lock {lock[key]}")
check(floor_leaf == lock["min_leaf_version"],
      f"floor/requirements/min-leaf-version {floor_leaf} == lock {lock['min_leaf_version']}")
check(floor_jawaka == lock["min_jawaka_version"],
      f"floor/requirements/min-jawaka-version {floor_jawaka} == lock {lock['min_jawaka_version']}")
check(parse(lock["floor_version"]) < parse(lock["pak_version"]),
      f"floor {lock['floor_version']} is below the real {lock['pak_version']}")

floor_launch = (ROOT / "floor" / "launch.sh").read_text(encoding="utf-8")
check(not VERSION.search(floor_launch), "floor/launch.sh hardcodes no version")

xylem_lock = json.loads((ROOT / "locks" / "xylem.lock.json").read_text(encoding="utf-8"))
check(xylem_lock["pak_version"] == lock["pak_version"],
      f"locks/xylem.lock.json pak_version {xylem_lock['pak_version']} == lock {lock['pak_version']}")
check("runtime_zip_sha256" not in xylem_lock.get("artifacts", {}),
      "locks/xylem.lock.json has no runtime_zip_sha256")
xylem_allowlist = xylem_lock.get("abi_allowlist", [])
check(not any("libpython" in lib.lower() or "liblzma" in lib.lower() for lib in xylem_allowlist),
      "locks/xylem.lock.json abi_allowlist excludes libpython and liblzma")
sys_py = xylem_lock.get("system_python") or {}
check(sys_py.get("path") == "/usr/bin/python3"
      and bool(sys_py.get("min_version"))
      and bool(sys_py.get("required_modules")),
      "locks/xylem.lock.json declares system_python path, min_version, and required_modules")

makefile_text = (ROOT / "Makefile").read_text(encoding="utf-8")
m_xylem_img = re.search(r"^XYLEM_IMAGE\s*\?=\s*(\S+)", makefile_text, re.MULTILINE)
check(bool(m_xylem_img) and m_xylem_img.group(1) == xylem_lock["xylem_toolchain_image"],
      "Makefile XYLEM_IMAGE matches locks/xylem.lock.json")

pakrat = json.loads((ROOT / "pakrat.json").read_text(encoding="utf-8"))
packages = {entry["platform"]: entry for entry in pakrat["leaf"]["packages"]}
check([entry["platform"] for entry in pakrat["leaf"]["packages"]] == ["mlp1", "mlp1-xylem", "rgdsplus-xylem"],
      "pakrat.json lists mlp1 first, followed by mlp1-xylem and rgdsplus-xylem")
mlp1_pkg = packages.get("mlp1", {})
check(mlp1_pkg.get("version") == lock["pak_version"]
      and mlp1_pkg.get("min_leaf_version") == lock["min_leaf_version"],
      "pakrat.json mlp1 entry matches release-lock version and min_leaf_version")
for xp in ("mlp1-xylem", "rgdsplus-xylem"):
    entry = packages.get(xp, {})
    check(entry.get("version") == lock["pak_version"]
          and "min_leaf_version" not in entry
          and entry.get("artifact_name") == f"RAOfflineProxy.{xp}.pak.zip"
          and entry.get("package_dir") == f"build/{xp}/package/RAOfflineProxy.pak",
          f"pakrat.json {xp} entry matches version, paths, and has no min_leaf_version")

for name in ("launch.sh.in", "service-run.in"):
    content = (ROOT / "xylem" / name).read_text(encoding="utf-8")
    check(not VERSION.search(content), f"xylem/{name} hardcodes no version")
xylem_service = (ROOT / "xylem" / "service-run.in").read_text(encoding="utf-8")
check("/usr/bin/python3" in xylem_service
      and "unset PYTHONHOME" in xylem_service
      and "PYTHONDONTWRITEBYTECODE=1" in xylem_service
      and "PYTHONNOUSERSITE=1" in xylem_service
      and "$PAK_DIR/runtime" not in xylem_service
      and "LD_LIBRARY_PATH" not in xylem_service,
      "xylem/service-run.in uses Xylem /usr/bin/python3 with no bundled runtime")

smoke = (ROOT / "scripts" / "catalog-selection-smoke.sh").read_text(encoding="utf-8")
literal_versions = [
    line.strip() for line in smoke.splitlines()
    if re.match(r"\s*(REAL|FLOOR)_VERSION=", line) and VERSION.search(line)
]
check(not literal_versions, f"catalog smoke reads its versions from the lock {literal_versions}")


def git(*args: str) -> str | None:
    try:
        return subprocess.run(["git", "-C", str(ROOT), *args], check=True,
                              capture_output=True, text=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None


tags = git("tag", "-l", "v*")
if tags is None:
    check(False, "git tags are readable (fetch tags: a published version must be known)")
else:
    tagged = {tag.strip() for tag in tags.splitlines() if tag.strip()}
    here = {tag.strip() for tag in (git("tag", "--points-at", "HEAD") or "").splitlines()}
    wanted = f"v{lock['pak_version']}"
    check("v0.1.0" in tagged, "the published v0.1.0 tag is visible (CI must fetch tags)")
    # A published version is immutable, so anything that can change its package
    # needs a new version. Files that never reach the ZIP can still follow the
    # release: documentation (the README records that it shipped), CI, and the
    # host tests, including this one.
    after_tag = []
    if wanted in tagged and wanted not in here:
        changed = git("diff", "--name-only", f"{wanted}^{{commit}}", "HEAD")
        after_tag = [path for path in (changed if changed is not None else "?").split()
                     if not RELEASE_NEUTRAL.match(path)]
    check(not after_tag,
          f"{wanted} is not already published from another commit "
          f"(only docs, CI and host tests may change after its tag) {after_tag[:5]}")

if failures:
    print(f"\n{len(failures)} failure(s)")
    sys.exit(1)
print("\nversion-metadata-test: all checks passed")
