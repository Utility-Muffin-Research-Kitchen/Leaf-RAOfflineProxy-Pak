#!/usr/bin/env python3
"""Structural checks for the real, floor, and Xylem RAOfflineProxy paks."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import zipfile


ROOT = Path(__file__).resolve().parents[1]
REAL = ROOT / "build" / "mlp1" / "package" / "RAOfflineProxy.pak"
FLOOR = ROOT / "build" / "mlp1" / "floor" / "package" / "RAOfflineProxy.pak"

# Read the expected versions from the lock rather than hardcoding them. A
# hardcoded copy silently becomes a second source of truth and fails the build
# the first time the lock legitimately moves -- which is exactly what happened
# when the Leaf floor was lowered for device qualification.
LOCK = json.loads((ROOT / "release-lock.json").read_text(encoding="utf-8"))
XYLEM_LOCK = json.loads(
    (ROOT / "locks" / "xylem.lock.json").read_text(encoding="utf-8")
)
EXCLUDED_UPSTREAM = {
    "auth.py",
    "main.py",
    "service.py",
    "menu_sdl.py",
    "rom_browser.py",
    "update.py",
    "log_uploader.py",
    "lowerdeck.py",
}


def files(package: Path) -> list[Path]:
    result = []
    folded: dict[str, str] = {}
    for path in package.rglob("*"):
        if path.is_symlink():
            raise SystemExit(f"symlink: {path}")
        if not path.is_file():
            continue
        relative = path.relative_to(package).as_posix()
        key = relative.casefold()
        if key in folded and folded[key] != relative:
            raise SystemExit(f"case collision: {folded[key]} / {relative}")
        folded[key] = relative
        result.append(path)
    return result


def zip_entries(archive: Path) -> list[str]:
    with zipfile.ZipFile(archive) as source:
        names = source.namelist()
        if any(not name.startswith("RAOfflineProxy.pak/") for name in names):
            raise SystemExit(f"zip has an unsafe root: {archive}")
        if any(name.endswith("/") for name in names):
            raise SystemExit(f"zip has directory records: {archive}")
        for info in source.infolist():
            mode = info.external_attr >> 16
            if mode and (mode & 0o170000) != 0o100000:
                raise SystemExit(f"zip entry is not a regular file: {info.filename}")
        return names


def check_mlp1() -> None:
    if not REAL.is_dir() or not FLOOR.is_dir():
        raise SystemExit("real or floor package directory missing")
    real_manifest = json.loads((REAL / "pak.json").read_text(encoding="utf-8"))
    floor_manifest = json.loads((FLOOR / "pak.json").read_text(encoding="utf-8"))
    if real_manifest.get("id") != "org.umrk.raofflineproxy":
        raise SystemExit("real package id mismatch")
    if real_manifest.get("pak_version") != LOCK["pak_version"]:
        raise SystemExit("real package version mismatch")
    if (real_manifest.get("min_leaf_version") != LOCK["min_leaf_version"]
            or real_manifest.get("min_jawaka_version") != LOCK["min_jawaka_version"]):
        raise SystemExit("real package version-floor pair mismatch")
    service = real_manifest.get("service") or {}
    if service.get("default_enabled") is not False or service.get("run", {}).get("path") != "bin/service-run":
        raise SystemExit("service manifest is not disabled/foreground")
    if service.get("lifecycle", {}).get("game") != "ignore" or service.get("lifecycle", {}).get("stop_on_storage_change") is not False:
        raise SystemExit("service lifecycle policy mismatch")
    if floor_manifest != {
        "id": "org.umrk.raofflineproxy",
        "name": "RAOfflineProxy",
        "icon": "res/icon.png",
        "platform": "mlp1",
        "pak_version": LOCK["floor_version"],
        "author": "Utility Muffin Research Kitchen",
        "repo_url": "https://github.com/Utility-Muffin-Research-Kitchen/Leaf-RAOfflineProxy-Pak",
        "description": "Compatibility notice for Leaf releases that cannot run RAOfflineProxy.",
    }:
        raise SystemExit("floor manifest is not inert or stable-id compatible")

    real_files = files(REAL)
    floor_files = files(FLOOR)
    required_real = {
        "launch.sh",
        "pak.json",
        "bin/service-run",
        "bin/raofflineproxy-ui",
        "bin/raofflineproxy-floor",
        "lib/leaf-version-gate.sh",
        "app/raofflineproxy/leaf_service.py",
        "runtime/bin/python3",
        "runtime/ca-certificates.crt",
        "res/icon.png",
        "lib/libraproxy_rchash.so",
        "licenses/rcheevos-MIT.txt",
        "licenses/libchdr-BSD.txt",
        "licenses/LZMA-SDK.txt",
        "licenses/zstd-BSD.txt",
        "licenses/miniz-MIT.txt",
    }
    actual_real = {path.relative_to(REAL).as_posix() for path in real_files}
    if not required_real <= actual_real:
        raise SystemExit(f"real package missing: {sorted(required_real - actual_real)}")
    if any(
        path.relative_to(REAL).as_posix().startswith("app/raofflineproxy/")
        and path.name in EXCLUDED_UPSTREAM
        for path in real_files
    ):
        raise SystemExit("excluded upstream module entered the package")
    if any("/Volumes/" in path.read_text(encoding="utf-8", errors="ignore") for path in real_files if path.suffix in {".py", ".sh", ".json", ".txt"}):
        raise SystemExit("host path entered package text")
    if not {"launch.sh", "pak.json", "lib/leaf-version-gate.sh", "bin/raofflineproxy-floor",
            "res/icon.png"} <= {
        path.relative_to(FLOOR).as_posix() for path in floor_files
    }:
        raise SystemExit("floor package is incomplete")

    real_zip = ROOT / "build" / "mlp1" / "RAOfflineProxy.mlp1.pak.zip"
    floor_zip = ROOT / "build" / "mlp1" / "floor" / "RAOfflineProxy.mlp1.pak.zip"
    zip_entries(real_zip)
    zip_entries(floor_zip)
    print("package-check (mlp1): ok")


def check_xylem(platform: str) -> None:
    pkg = ROOT / "build" / platform / "package" / "RAOfflineProxy.pak"
    if not pkg.is_dir():
        raise SystemExit(f"{platform} package directory missing: {pkg}")
    manifest = json.loads((pkg / "pak.json").read_text(encoding="utf-8"))
    if manifest.get("id") != "org.umrk.raofflineproxy":
        raise SystemExit(f"{platform} package id mismatch")
    if manifest.get("platform") != platform:
        raise SystemExit(f"{platform} package platform mismatch: {manifest.get('platform')!r}")
    if manifest.get("pak_version") != XYLEM_LOCK["pak_version"] or manifest.get("pak_version") != LOCK["pak_version"]:
        raise SystemExit(f"{platform} package version mismatch")
    if "min_leaf_version" in manifest or "min_jawaka_version" in manifest:
        raise SystemExit(f"{platform} pak.json must not carry min_leaf_version or min_jawaka_version")
    service = manifest.get("service") or {}
    if service.get("default_enabled") is not False or service.get("run", {}).get("path") != "bin/service-run":
        raise SystemExit(f"{platform} service manifest is not disabled/foreground")
    if service.get("lifecycle", {}).get("game") != "ignore" or service.get("lifecycle", {}).get("stop_on_storage_change") is not False:
        raise SystemExit(f"{platform} service lifecycle policy mismatch")

    pkg_files = files(pkg)
    actual = {path.relative_to(pkg).as_posix() for path in pkg_files}
    required = {
        "launch.sh",
        "pak.json",
        "bin/service-run",
        "bin/raofflineproxy-ui",
        "app/raofflineproxy/leaf_service.py",
        "res/icon.png",
        "lib/libraproxy_rchash.so",
        "licenses/rcheevos-MIT.txt",
        "licenses/libchdr-BSD.txt",
        "licenses/LZMA-SDK.txt",
        "licenses/zstd-BSD.txt",
        "licenses/miniz-MIT.txt",
        "licenses/xylem-lock.json",
        "licenses/runtime-lock.json",
        "licenses/upstream-lock.json",
    }
    if not required <= actual:
        raise SystemExit(f"{platform} package missing: {sorted(required - actual)}")
    if (pkg / "runtime").exists() or any(
        rel == "runtime" or rel.startswith("runtime/") for rel in actual
    ):
        raise SystemExit(f"{platform} package must not contain runtime/")
    if any(
        "libpython" in path.name.lower() or "liblzma" in path.name.lower()
        for path in pkg_files
    ):
        raise SystemExit(f"{platform} package must not bundle libpython or liblzma")
    if any(
        path.name == "__pycache__" or path.suffix in {".pyc", ".pyo"}
        for path in pkg.rglob("*")
    ):
        raise SystemExit(f"{platform} package must not contain __pycache__ or bytecode files")
    forbidden = {
        "bin/raofflineproxy-floor",
        "lib/leaf-version-gate.sh",
        "licenses/Python-PSF-2.0.txt",
        "licenses/XZ-0BSD.txt",
        "licenses/CA-cacert.pem",
    }
    present_forbidden = forbidden & actual
    if present_forbidden:
        raise SystemExit(f"{platform} package must not include forbidden files: {sorted(present_forbidden)}")
    if any(
        path.relative_to(pkg).as_posix().startswith("app/raofflineproxy/")
        and path.name in EXCLUDED_UPSTREAM
        for path in pkg_files
    ):
        raise SystemExit(f"{platform} excluded upstream module entered the package")
    if any("/Volumes/" in path.read_text(encoding="utf-8", errors="ignore") for path in pkg_files if path.suffix in {".py", ".sh", ".json", ".txt"}):
        raise SystemExit(f"{platform} host path entered package text")

    launch_text = (pkg / "launch.sh").read_text(encoding="utf-8")
    service_text = (pkg / "bin" / "service-run").read_text(encoding="utf-8")
    for name, text in (("launch.sh", launch_text), ("bin/service-run", service_text)):
        if "@PLATFORM@" in text:
            raise SystemExit(f"{platform} {name} has unexpanded @PLATFORM@")
        # Leaf's folders carry the board's name, without -xylem.
        board = platform.removesuffix("-xylem")
        if f"PLATFORM=${{PLATFORM:-{board}}}" not in text:
            raise SystemExit(f"{platform} {name} does not default PLATFORM to {board}")
    if "XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/xylem/xdg}" not in launch_text:
        raise SystemExit(f"{platform} launch.sh missing XDG_RUNTIME_DIR fallback")
    if "WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-1}" not in launch_text:
        raise SystemExit(f"{platform} launch.sh missing WAYLAND_DISPLAY fallback")
    for token in ("/usr/bin/python3", "PYTHONDONTWRITEBYTECODE=1", "PYTHONNOUSERSITE=1", "unset PYTHONHOME"):
        if token not in service_text:
            raise SystemExit(f"{platform} bin/service-run missing {token!r}")
    for forbidden_token in ("$PAK_DIR/runtime", "LD_LIBRARY_PATH"):
        if forbidden_token in service_text:
            raise SystemExit(f"{platform} bin/service-run must not reference {forbidden_token!r}")

    archive = ROOT / "dist" / f"RAOfflineProxy.{platform}.pak.zip"
    if not archive.is_file():
        raise SystemExit(f"{platform} archive missing: {archive}")
    names = zip_entries(archive)
    if any(
        name.startswith("RAOfflineProxy.pak/runtime/")
        or "libpython" in name.lower()
        or "liblzma" in name.lower()
        or "/__pycache__/" in name
        or name.endswith((".pyc", ".pyo"))
        for name in names
    ):
        raise SystemExit(f"{platform} archive contains forbidden runtime, library, or bytecode entries")
    print(f"package-check ({platform}): ok")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--platform",
        choices=("mlp1", "mlp1-xylem", "rgdsplus-xylem", "all"),
        default="mlp1",
    )
    args = parser.parse_args()
    if args.platform in ("mlp1", "all"):
        check_mlp1()
    if args.platform in ("mlp1-xylem", "all"):
        check_xylem("mlp1-xylem")
    if args.platform in ("rgdsplus-xylem", "all"):
        check_xylem("rgdsplus-xylem")
    print("package-check: ok")


if __name__ == "__main__":
    main()
