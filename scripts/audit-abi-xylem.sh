#!/usr/bin/env bash
# Audit a staged Xylem RAOfflineProxy.pak against the strict ABI allowlist and
# glibc version ceiling in locks/xylem.lock.json.
#
# Checks every ELF binary and shared object inside the package:
#   - no runtime/ directory, no __pycache__, no libpython or liblzma;
#   - no RPATH or RUNPATH;
#   - interpreter (when present) is /lib/ld-linux-aarch64.so.1;
#   - every NEEDED library is explicitly listed in locks/xylem.lock.json;
#   - every GLIBC_* symbol version is <= glibc_max_version (2.42).
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)"
LOCK="${XYLEM_LOCK:-$ROOT/locks/xylem.lock.json}"
PACKAGE_DIR="${1:?usage: audit-abi-xylem.sh <package-dir>}"
PYTHON="${PYTHON:-python3}"

if [ ! -d "$PACKAGE_DIR" ]; then
    echo "audit-abi-xylem: missing package directory: $PACKAGE_DIR" >&2
    exit 1
fi

PACKAGE_ABS="$(CDPATH= cd -- "$PACKAGE_DIR" && pwd -P)"
case "$PACKAGE_ABS" in
    "$ROOT"/*) PACKAGE_REL="${PACKAGE_ABS#"$ROOT"/}" ;;
    *)
        echo "audit-abi-xylem: package directory must be inside repo root $ROOT: $PACKAGE_ABS" >&2
        exit 1
        ;;
esac

IMAGE="${XYLEM_IMAGE:-$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["xylem_toolchain_image"])' "$LOCK")}"
LOCK_ABS="$("$PYTHON" -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$LOCK")"
case "$LOCK_ABS" in
    "$ROOT"/*) LOCK_REL="${LOCK_ABS#"$ROOT"/}" ;;
    *)
        echo "audit-abi-xylem: lock file must be inside repo root $ROOT: $LOCK_ABS" >&2
        exit 1
        ;;
esac

docker run --rm --platform linux/arm64 \
    -v "$ROOT:/repo:ro" \
    -w /repo \
    -e PACKAGE_REL="$PACKAGE_REL" \
    -e LOCK_REL="$LOCK_REL" \
    "$IMAGE" \
    bash -c '
set -euo pipefail
READELF_BIN="${READELF:-${TOOLCHAIN_DIR:-/opt/xylem-toolchain}/bin/aarch64-buildroot-linux-gnu-readelf}"
python3 - "$PACKAGE_REL" "$LOCK_REL" "$READELF_BIN" <<'"'"'PY'"'"'
import json
import pathlib
import re
import subprocess
import sys

package_dir = pathlib.Path(sys.argv[1])
lock_path = pathlib.Path(sys.argv[2])
readelf = sys.argv[3]

lock = json.loads(lock_path.read_text(encoding="utf-8"))
allowed = set(lock["abi_allowlist"])
max_glibc_str = lock["glibc_max_version"]
max_glibc = tuple(int(p) for p in max_glibc_str.split("."))

elfs = []
forbidden_entries = []
if (package_dir / "runtime").exists():
    forbidden_entries.append("runtime/")
for path in sorted(package_dir.rglob("*")):
    rel = path.relative_to(package_dir).as_posix()
    lower_name = path.name.lower()
    if path.name == "__pycache__" or path.suffix in {".pyc", ".pyo"}:
        forbidden_entries.append(rel)
    if "libpython" in lower_name or "liblzma" in lower_name:
        forbidden_entries.append(rel)
    if not path.is_file() or path.is_symlink():
        continue
    with path.open("rb") as fp:
        if fp.read(4) == b"\x7fELF":
            elfs.append(path)

if forbidden_entries:
    print("audit-abi-xylem: forbidden runtime, library, or bytecode entries:", file=sys.stderr)
    for hit in sorted(set(forbidden_entries)):
        print(f"  {hit}", file=sys.stderr)
    raise SystemExit(1)

if not elfs:
    raise SystemExit(f"audit-abi-xylem: no ELF binaries found under {package_dir}")

needed_by: dict[str, list[str]] = {}
rpath_hits: list[str] = []
bad_interps: list[str] = []
glibc_violations: list[str] = []
highest_glibc: tuple[int, ...] = (0,)

needed_re = re.compile(r"Shared library:\s*\[([^\]]+)\]")
interp_re = re.compile(r"Requesting program interpreter:\s*([^\]]+)\]")
glibc_re = re.compile(r"GLIBC_([0-9]+(?:\.[0-9]+)*)")

for elf in elfs:
    rel = elf.relative_to(package_dir).as_posix()

    dyn_proc = subprocess.run(
        [readelf, "-d", str(elf)], check=False, capture_output=True, text=True
    )
    if dyn_proc.returncode != 0:
        raise SystemExit(f"audit-abi-xylem: readelf -d failed on {rel}: {dyn_proc.stderr.strip()}")
    for line in dyn_proc.stdout.splitlines():
        m = needed_re.search(line)
        if m:
            needed_by.setdefault(m.group(1), []).append(rel)
        if "RPATH" in line or "RUNPATH" in line:
            rpath_hits.append(f"{rel}: {line.strip()}")

    prog_proc = subprocess.run(
        [readelf, "-l", str(elf)], check=False, capture_output=True, text=True
    )
    if prog_proc.returncode != 0:
        raise SystemExit(f"audit-abi-xylem: readelf -l failed on {rel}: {prog_proc.stderr.strip()}")
    for line in prog_proc.stdout.splitlines():
        m = interp_re.search(line)
        if m and m.group(1).strip() != "/lib/ld-linux-aarch64.so.1":
            bad_interps.append(f"{rel}: {m.group(1).strip()}")

    vers_proc = subprocess.run(
        [readelf, "-V", "--wide", str(elf)], check=False, capture_output=True, text=True
    )
    if vers_proc.returncode != 0:
        raise SystemExit(f"audit-abi-xylem: readelf -V failed on {rel}: {vers_proc.stderr.strip()}")
    for m in glibc_re.finditer(vers_proc.stdout):
        ver_str = m.group(1)
        ver = tuple(int(p) for p in ver_str.split("."))
        if ver > highest_glibc:
            highest_glibc = ver
        if ver > max_glibc:
            glibc_violations.append(f"{rel}: GLIBC_{ver_str} > GLIBC_{max_glibc_str}")

errors = 0
if rpath_hits:
    print("audit-abi-xylem: shipped binaries carry RPATH/RUNPATH:", file=sys.stderr)
    for hit in rpath_hits:
        print(f"  {hit}", file=sys.stderr)
    errors += 1

if bad_interps:
    print("audit-abi-xylem: unexpected ELF program interpreter:", file=sys.stderr)
    for hit in bad_interps:
        print(f"  {hit}", file=sys.stderr)
    errors += 1

forbidden_needed = sorted(
    lib for lib in needed_by if "libpython" in lib.lower() or "liblzma" in lib.lower()
)
if forbidden_needed:
    print("audit-abi-xylem: forbidden shared-library dependencies:", file=sys.stderr)
    for lib in forbidden_needed:
        files = ", ".join(sorted(needed_by[lib]))
        print(f"  {lib}  (needed by: {files})", file=sys.stderr)
    errors += 1

undeclared = sorted(set(needed_by) - allowed)
if undeclared:
    print(
        f"audit-abi-xylem: undeclared shared-library dependencies (not in {lock_path} abi_allowlist):",
        file=sys.stderr,
    )
    for lib in undeclared:
        files = ", ".join(sorted(needed_by[lib]))
        print(f"  {lib}  (needed by: {files})", file=sys.stderr)
    print(
        f"Confirm each library exists in the Xylem rootfs and add it to {lock_path} abi_allowlist (or bundle it).",
        file=sys.stderr,
    )
    errors += 1

if glibc_violations:
    print(f"audit-abi-xylem: GLIBC symbol version exceeds ceiling {max_glibc_str}:", file=sys.stderr)
    for hit in sorted(set(glibc_violations)):
        print(f"  {hit}", file=sys.stderr)
    errors += 1

if errors:
    raise SystemExit(1)

highest_str = ".".join(str(p) for p in highest_glibc) if highest_glibc != (0,) else "none"
print(
    f"audit-abi-xylem: ok ({package_dir}, {len(elfs)} ELF files, "
    f"{len(needed_by)} distinct libraries, max GLIBC_{highest_str} <= {max_glibc_str})"
)
PY
'
