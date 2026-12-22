#!/usr/bin/env python3
"""Assemble the real RAOfflineProxy MLP1 pak and deterministic ZIP."""

from __future__ import annotations

import argparse
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import tarfile

from deterministic_zip import write_zip


ROOT = Path(__file__).resolve().parents[1]
PACKAGE_DIR = ROOT / "build" / "mlp1" / "package" / "RAOfflineProxy.pak"
ARCHIVE_PATH = ROOT / "build" / "mlp1" / "RAOfflineProxy.mlp1.pak.zip"
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")


def version(value: str) -> str:
    if not VERSION_RE.fullmatch(value) or any(
        int(component) > 9999 for component in value.split(".")
    ):
        raise argparse.ArgumentTypeError("must be an exact MAJOR.MINOR.PATCH")
    return value


def copy_file(source: Path, target: Path) -> None:
    if not source.is_file() or source.is_symlink():
        raise SystemExit(f"required regular file missing: {source}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)


def copy_tree(source: Path, target: Path) -> None:
    if not source.is_dir() or source.is_symlink():
        raise SystemExit(f"required regular directory missing: {source}")
    for path in sorted(source.rglob("*")):
        relative = path.relative_to(source)
        destination = target / relative
        if path.is_symlink():
            raise SystemExit(f"symlink is not FAT32-safe: {path}")
        if path.is_dir():
            destination.mkdir(parents=True, exist_ok=True)
        elif path.is_file():
            copy_file(path, destination)
        else:
            raise SystemExit(f"unsupported package entry: {path}")


def copy_tar_member(archive_path: Path, suffix: str, target: Path) -> None:
    with tarfile.open(archive_path, "r:*") as archive:
        matches = [member for member in archive.getmembers() if member.name.endswith(suffix)]
        if len(matches) != 1 or not matches[0].isreg():
            raise SystemExit(f"expected one regular {suffix} member in {archive_path}")
        source = archive.extractfile(matches[0])
        if source is None:
            raise SystemExit(f"could not read {matches[0].name}")
        target.parent.mkdir(parents=True, exist_ok=True)
        with source, target.open("wb") as output:
            shutil.copyfileobj(source, output)


def assert_fat32_safe(package_dir: Path) -> None:
    seen: dict[str, str] = {}
    for path in package_dir.rglob("*"):
        if path.is_symlink():
            raise SystemExit(f"built pak contains symlink: {path}")
        if not path.is_file():
            continue
        relative = PurePosixPath(path.relative_to(package_dir).as_posix())
        folded = str(relative).casefold()
        previous = seen.get(folded)
        if previous is not None and previous != str(relative):
            raise SystemExit(f"case-colliding package names: {previous}, {relative}")
        seen[folded] = str(relative)



def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--platform",
        choices=("mlp1", "mlp1-xylem", "rgdsplus-xylem"),
        default="mlp1",
    )
    parser.add_argument("--pak-version", type=version, required=True)
    parser.add_argument("--min-leaf-version", type=version)
    parser.add_argument("--min-jawaka-version", type=version)
    args = parser.parse_args()

    is_xylem = args.platform.endswith("-xylem")
    lock = json.loads((ROOT / "release-lock.json").read_text(encoding="utf-8"))
    runtime_lock = json.loads(
        (ROOT / "locks" / "runtime.lock.json").read_text(encoding="utf-8")
    )
    upstream_lock = json.loads(
        (ROOT / "locks" / "upstream.lock.json").read_text(encoding="utf-8")
    )
    if lock["pak_version"] != args.pak_version:
        raise SystemExit("release-lock pak_version disagrees with package argument")

    if is_xylem:
        xylem_lock = json.loads(
            (ROOT / "locks" / "xylem.lock.json").read_text(encoding="utf-8")
        )
        if xylem_lock["pak_version"] != args.pak_version:
            raise SystemExit("xylem lock pak_version disagrees with package argument")
        package_dir = ROOT / "build" / args.platform / "package" / "RAOfflineProxy.pak"
        archive_path = ROOT / "dist" / f"RAOfflineProxy.{args.platform}.pak.zip"
        app_source = ROOT / "build" / "mlp1" / "app" / "raofflineproxy"
        runtime_source = None
        rchash_source = ROOT / "build" / "xylem" / "rchash" / "libraproxy_rchash.so"
        ui = ROOT / "build" / args.platform / "bin" / "raofflineproxy-ui"
        required_inputs = (app_source, rchash_source, ui)
    else:
        if not args.min_leaf_version or not args.min_jawaka_version:
            raise SystemExit(
                "mlp1 requires --min-leaf-version and --min-jawaka-version"
            )
        if lock["min_leaf_version"] != args.min_leaf_version:
            raise SystemExit("release-lock min_leaf_version disagrees with package argument")
        if lock["min_jawaka_version"] != args.min_jawaka_version:
            raise SystemExit("release-lock min_jawaka_version disagrees with package argument")
        package_dir = PACKAGE_DIR
        archive_path = ARCHIVE_PATH
        app_source = ROOT / "build" / "mlp1" / "app" / "raofflineproxy"
        runtime_source = ROOT / "build" / "mlp1" / "runtime" / "root" / "raofflineproxy"
        rchash_source = ROOT / "build" / "mlp1" / "rchash" / "libraproxy_rchash.so"
        ui = ROOT / "build" / "mlp1" / "bin" / "raofflineproxy-ui"
        floor = ROOT / "build" / "mlp1" / "bin" / "raofflineproxy-floor"
        required_inputs = (app_source, runtime_source, ui, floor)

    for required in required_inputs:
        if not required.exists():
            raise SystemExit(f"missing assembled package input: {required}")

    shutil.rmtree(package_dir.parent, ignore_errors=True)
    (package_dir / "bin").mkdir(parents=True)
    (package_dir / "app").mkdir()
    if not is_xylem:
        (package_dir / "runtime").mkdir()
    (package_dir / "lib").mkdir()
    (package_dir / "res").mkdir()
    (package_dir / "licenses").mkdir()

    if is_xylem:
        for template_name, dest in (
            ("launch.sh.in", package_dir / "launch.sh"),
            ("service-run.in", package_dir / "bin" / "service-run"),
        ):
            rendered = (ROOT / "xylem" / template_name).read_text(
                encoding="utf-8"
            ).replace("@PLATFORM@", args.platform.removesuffix("-xylem"))
            dest.write_text(rendered, encoding="utf-8")
        copy_file(ui, package_dir / "bin" / ui.name)
    else:
        copy_file(ROOT / "launch.sh", package_dir / "launch.sh")
        copy_file(ROOT / "src" / "service-run", package_dir / "bin" / "service-run")
        copy_file(ui, package_dir / "bin" / ui.name)
        copy_file(floor, package_dir / "bin" / floor.name)
        copy_file(
            ROOT / "lib" / "leaf-version-gate.sh",
            package_dir / "lib" / "leaf-version-gate.sh",
        )

    copy_tree(app_source, package_dir / "app" / "raofflineproxy")
    if runtime_source is not None:
        copy_tree(runtime_source, package_dir / "runtime")
    copy_file(ROOT / "res" / "icon.png", package_dir / "res" / "icon.png")

    manifest = json.loads((ROOT / "pak.json").read_text(encoding="utf-8"))
    manifest["platform"] = args.platform
    manifest["pak_version"] = args.pak_version
    if is_xylem:
        manifest.pop("min_leaf_version", None)
        manifest.pop("min_jawaka_version", None)
    else:
        manifest["min_leaf_version"] = args.min_leaf_version
        manifest["min_jawaka_version"] = args.min_jawaka_version
    (package_dir / "pak.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )

    upstream_archive = ROOT / "workdir" / "sources" / upstream_lock["archive"]["filename"]
    rcheevos_input = next(
        item for item in runtime_lock["source_inputs"]
        if item.get("bucket") == "rcheevos"
    )
    rcheevos_archive = ROOT / "workdir" / "sources" / rcheevos_input["filename"]
    copy_tar_member(upstream_archive, "/LICENSE", package_dir / "licenses" / "RAOfflineProxy-GPL-3.0.txt")
    if is_xylem:
        copy_file(ROOT / "locks" / "xylem.lock.json", package_dir / "licenses" / "xylem-lock.json")
    else:
        copy_tar_member(
            ROOT / "workdir" / "sources" / "Python-3.13.15.tar.xz",
            "/LICENSE",
            package_dir / "licenses" / "Python-PSF-2.0.txt",
        )
        copy_tar_member(
            ROOT / "workdir" / "sources" / "xz-5.8.2.tar.xz",
            "/COPYING.0BSD",
            package_dir / "licenses" / "XZ-0BSD.txt",
        )
        copy_file(
            ROOT / "workdir" / "sources" / "cacert.pem",
            package_dir / "licenses" / "CA-cacert.pem",
        )
        copy_file(ROOT / "release-lock.json", package_dir / "licenses" / "release-lock.json")
    copy_file(ROOT / "locks" / "runtime.lock.json", package_dir / "licenses" / "runtime-lock.json")
    copy_file(ROOT / "locks" / "upstream.lock.json", package_dir / "licenses" / "upstream-lock.json")
    copy_file(ROOT / "Catastrophe-LICENSE.txt", package_dir / "licenses" / "Catastrophe-LICENSE.txt")
    # The rc_hash wrapper the offline pre-cache uses to compute a RA ROM hash
    # without launching the game. lib/ matches the loader path the hashing
    # module searches.
    copy_file(rchash_source, package_dir / "lib" / "libraproxy_rchash.so")
    copy_tar_member(rcheevos_archive, "/LICENSE",
                    package_dir / "licenses" / "rcheevos-MIT.txt")
    # What the wrapper is linked with to read CHD discs. libchdr's archive has
    # no licence file for its zstd and miniz, so those two are kept here.
    libchdr_input = next(
        item for item in runtime_lock["source_inputs"]
        if item.get("bucket") == "libchdr"
    )
    libchdr_archive = ROOT / "workdir" / "sources" / libchdr_input["filename"]
    copy_tar_member(libchdr_archive, "/LICENSE.txt",
                    package_dir / "licenses" / "libchdr-BSD.txt")
    copy_tar_member(libchdr_archive, "/deps/lzma-25.01/LICENSE",
                    package_dir / "licenses" / "LZMA-SDK.txt")
    for name in ("zstd-BSD.txt", "miniz-MIT.txt"):
        copy_file(ROOT / "third_party" / "licenses" / name, package_dir / "licenses" / name)
    # The pak's own terms travel with it: GPL-3.0 obliges us to convey the
    # license with the binary, and NOTICE is where the source offer and the
    # third-party inventory live.
    copy_file(ROOT / "LICENSE", package_dir / "licenses" / "LICENSE.txt")
    # The Xylem packages carry no Python, xz or CA bundle, so theirs lists none.
    notice = ROOT / "xylem" / "NOTICE" if is_xylem else ROOT / "NOTICE"
    copy_file(notice, package_dir / "licenses" / "NOTICE.txt")

    executables = [
        package_dir / "launch.sh",
        package_dir / "bin" / "service-run",
        package_dir / "bin" / "raofflineproxy-ui",
    ]
    if not is_xylem:
        executables.extend([
            package_dir / "bin" / "raofflineproxy-floor",
            package_dir / "lib" / "leaf-version-gate.sh",
        ])
    for executable in executables:
        executable.chmod(0o755)

    assert_fat32_safe(package_dir)
    write_zip(package_dir, archive_path)
    installed = sum(path.stat().st_size for path in package_dir.rglob("*") if path.is_file())
    print(f"package={package_dir}")
    print(f"archive={archive_path}")
    print(f"installed_bytes={installed}")


if __name__ == "__main__":
    main()
