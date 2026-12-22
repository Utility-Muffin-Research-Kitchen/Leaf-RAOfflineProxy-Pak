#!/usr/bin/env bash
# Build libraproxy_rchash.so for aarch64 from locked rcheevos + libchdr source.
#
# Same discipline as the CPython runtime: every archive is verified against
# locks/runtime.lock.json before extraction, and the compile happens inside the
# pinned mlp1-toolchain. Output: build/mlp1/rchash/libraproxy_rchash.so
#
# libchdr is here because rcheevos ships no CHD support -- it exposes a
# pluggable rc_hash_cdreader_t and expects the host to supply one. Without it
# the four CD systems on MLP1 (Sega CD, PC Engine CD, PlayStation, Dreamcast)
# cannot be hashed at all.
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
LOCK="${RUNTIME_LOCK:-$ROOT/locks/runtime.lock.json}"
XYLEM_LOCK="${XYLEM_LOCK:-}"
DOCKER_PLATFORM="${DOCKER_PLATFORM:-}"
FORCE="${FORCE:-0}"
SOURCES_DIR="${RUNTIME_SOURCES_DIR:-$ROOT/workdir/sources}"
OUT_DIR="${1:-$ROOT/build/mlp1/rchash}"
PYTHON="${PYTHON:-python3}"

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

lock_field() {
    "$PYTHON" - "$LOCK" "$1" "$2" <<'PY'
import json, sys
lock = json.load(open(sys.argv[1], encoding="utf-8"))
bucket, field = sys.argv[2], sys.argv[3]
for item in lock["source_inputs"]:
    if item.get("bucket") == bucket:
        print(item[field])
        break
else:
    raise SystemExit("runtime lock has no %s source input" % bucket)
PY
}

verify_archive() {
    local path="$1" expected="$2" label="$3" actual
    [ -f "$path" ] || { echo "missing $path (run scripts/fetch-sources.sh)" >&2; exit 1; }
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "$path" | awk '{print $1}')"
    else
        actual="$(shasum -a 256 "$path" | awk '{print $1}')"
    fi
    [ "$actual" = "$expected" ] || {
        echo "$label archive hash mismatch" >&2
        echo "expected $expected" >&2
        echo "actual   $actual" >&2
        exit 1
    }
}

rc_filename="$(lock_field rcheevos filename)"
rc_sha="$(lock_field rcheevos sha256)"
rc_version="$(lock_field rcheevos version)"
chd_filename="$(lock_field libchdr filename)"
chd_sha="$(lock_field libchdr sha256)"
chd_version="$(lock_field libchdr version)"

verify_archive "$SOURCES_DIR/$rc_filename" "$rc_sha" rcheevos
verify_archive "$SOURCES_DIR/$chd_filename" "$chd_sha" libchdr

if [ -n "$XYLEM_LOCK" ]; then
    IMAGE="${XYLEM_IMAGE:-$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["xylem_toolchain_image"])' "$XYLEM_LOCK")}"
    GLIBC_MAX="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["glibc_max_version"])' "$XYLEM_LOCK")"
else
    IMAGE="${MLP1_TOOLCHAIN_IMAGE:-$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["mlp1_toolchain_image"])' "$ROOT/release-lock.json")}"
    GLIBC_MAX=""
fi
WORKSPACE_ROOT="$(CDPATH= cd -- "$ROOT/.." && pwd)"
REPO_REL="$(basename "$ROOT")"

ROOT_REAL="$("$PYTHON" -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$ROOT")"
OUT_DIR_ABS="$("$PYTHON" -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$OUT_DIR")"
case "$OUT_DIR_ABS" in
    "$ROOT_REAL"/*) OUT_DIR_REL="${OUT_DIR_ABS#"$ROOT_REAL"/}" ;;
    *) echo "OUT_DIR must be under repo root $ROOT_REAL: $OUT_DIR_ABS" >&2; exit 1 ;;
esac

# SOURCE_DATE_EPOCH comes from the runtime lock, never from the wall clock
# (see build-runtime-cpython.sh).
source_date_epoch="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["source_date_epoch"])' "$LOCK")"

so="$OUT_DIR/libraproxy_rchash.so"
stamp_file="$OUT_DIR/.built-from"
want_stamp="$IMAGE $rc_sha $chd_sha $source_date_epoch"

need_build=1
if [ -n "$XYLEM_LOCK" ] && [ -f "$so" ] &&
   [ "$(cat "$stamp_file" 2>/dev/null || true)" = "$want_stamp" ] &&
   [ "$FORCE" != "1" ]; then
    echo "build-rchash: libraproxy_rchash.so already present (FORCE=1 to rebuild)"
    need_build=0
fi

if [ "$need_build" -eq 1 ]; then
    rm -rf "$OUT_DIR"
    rc_work="$OUT_DIR/work/rcheevos"
    chd_work="$OUT_DIR/work/libchdr"
    mkdir -p "$rc_work" "$chd_work"
    tar xzf "$SOURCES_DIR/$rc_filename" -C "$rc_work" --strip-components=1
    tar xzf "$SOURCES_DIR/$chd_filename" -C "$chd_work" --strip-components=1

    docker_args=(--rm)
    if [ -n "$DOCKER_PLATFORM" ]; then
        docker_args+=(--platform "$DOCKER_PLATFORM")
    fi

    # Run as the invoking user, the way Leaf-Itchio-Pak does. Docker Desktop on
    # macOS maps bind-mount ownership to the host user, so a root container looks
    # fine there; on Linux the mount keeps the container's uid, and every later
    # host-side step -- copying the CA bundle in, packaging build/ up -- hits
    # "Permission denied" on a tree it supposedly owns.
    docker run "${docker_args[@]}" \
        --user "$(id -u):$(id -g)" \
        -e SOURCE_DATE_EPOCH="$source_date_epoch" \
        -e OUT_DIR_REL="$OUT_DIR_REL" \
        -v "$WORKSPACE_ROOT:/workspace" \
        -w "/workspace/$REPO_REL" \
        "$IMAGE" \
        bash -euc '
            TC="${TOOLCHAIN_DIR:-/opt/mlp1-toolchain}"
            CC_BIN="${CC:-$TC/bin/aarch64-buildroot-linux-gnu-gcc}"
            RC="$OUT_DIR_REL/work/rcheevos"
            CHD="$OUT_DIR_REL/work/libchdr"
            LZMA=$(ls -d "$CHD"/deps/lzma-*/ | head -1)
            MINIZ=$(ls -d "$CHD"/deps/miniz-*/ | head -1)
            ZSTD=$(ls -d "$CHD"/deps/zstd-*/ | head -1)

            # 3DS support (hash_encrypted.c, aes.c) is excluded: no 3DS on MLP1.
            RC_SRC="$RC/src/rhash/hash.c $RC/src/rhash/hash_rom.c
                    $RC/src/rhash/hash_zip.c $RC/src/rhash/hash_disc.c
                    $RC/src/rhash/cdreader.c $RC/src/rhash/md5.c $RC/src/rc_compat.c"

            CHD_SRC="$(ls "$CHD"/src/*.c | tr "\n" " ")
                     $(ls "$LZMA"/src/*.c | tr "\n" " ")
                     $(ls "$MINIZ"/*.c | tr "\n" " ")"
            # zstd ships here as a single-file decompressor amalgamation.
            ZSTD_SRC="$ZSTD/zstddeclib.c"

            STD_FLAG=""
            if [ "${UMRK_TARGET_OS:-}" = "xylem" ]; then
                STD_FLAG="-std=gnu17"
            fi

            $CC_BIN $STD_FLAG -shared -fPIC -O2 -DNDEBUG -DRC_HASH_NO_ENCRYPTED -DZSTD_DISABLE_ASM \
                -ffunction-sections -fdata-sections -Wl,--gc-sections \
                -o "$OUT_DIR_REL/libraproxy_rchash.so" \
                src/rchash/rchash_glue.c src/rchash/chd_cdreader.c \
                $RC_SRC $CHD_SRC $ZSTD_SRC \
                -I"$RC/include" -I"$RC/src" -I"$RC/src/rhash" \
                -I"$CHD/include" -I"$LZMA/include" -I"$MINIZ" -I"$ZSTD"
        '

    [ -f "$so" ] || { echo "build produced no shared object" >&2; exit 1; }

    # The ABI the pak binds, and the dependency boundary. Only libc is acceptable:
    # anything else would have to be bundled or proven present on the device, the
    # same rule the CPython runtime follows.
    docker run "${docker_args[@]}" --user "$(id -u):$(id -g)" \
        -e OUT_DIR_REL="$OUT_DIR_REL" \
        -e GLIBC_MAX="$GLIBC_MAX" \
        -v "$WORKSPACE_ROOT:/workspace" -w "/workspace/$REPO_REL" "$IMAGE" \
        bash -euc '
            TC="${TOOLCHAIN_DIR:-/opt/mlp1-toolchain}"
            NM_BIN="${NM:-$TC/bin/aarch64-buildroot-linux-gnu-nm}"
            READELF_BIN="${READELF:-$TC/bin/aarch64-buildroot-linux-gnu-readelf}"
            SO="$OUT_DIR_REL/libraproxy_rchash.so"
            missing=0
            for sym in raproxy_hash_file raproxy_hash_buffer raproxy_rchash_version; do
                "$NM_BIN" -D --defined-only "$SO" | grep -q " T $sym$" || {
                    echo "missing exported symbol: $sym" >&2; missing=1; }
            done
            [ $missing -eq 0 ] || exit 1
            if "$READELF_BIN" -d "$SO" | grep NEEDED |
                 grep -vE "libc\.so\.6|ld-linux-aarch64\.so\.1"; then
                echo "unexpected shared-library dependency" >&2
                exit 1
            fi
            # A shared object links happily with undefined symbols, so the checks
            # above would pass a build whose CHD codecs were never compiled in --
            # it would then fail at runtime on the first LZMA-compressed disc.
            # Anything not satisfied by libc is a missing source file.
            if "$NM_BIN" -D --undefined-only "$SO" |
                 grep -vE "GLIBC|^ +w |_ITM_|__gmon_start__|__cxa_finalize"; then
                echo "unresolved symbols: a codec source set is missing" >&2
                exit 1
            fi
            if [ -n "$GLIBC_MAX" ]; then
                "$READELF_BIN" -V --wide "$SO" | python3 -c "
import re, sys
max_v = tuple(int(x) for x in sys.argv[1].split(\".\"))
bad = [m.group(1) for m in re.finditer(r\"GLIBC_([0-9]+(?:\.[0-9]+)*)\", sys.stdin.read())
       if tuple(int(x) for x in m.group(1).split(\".\")) > max_v]
if bad:
    raise SystemExit(f\"libraproxy_rchash.so exceeds GLIBC_{sys.argv[1]}: {sorted(set(bad))}\")
" "$GLIBC_MAX"
            fi
        '

    rm -rf "$OUT_DIR/work"
    if [ -n "$XYLEM_LOCK" ]; then
        printf '%s\n' "$want_stamp" > "$stamp_file"
    fi
fi

actual_sha="$(sha256_of "$so")"
echo "built $so ($(wc -c < "$so" | tr -d ' ') bytes, rcheevos $rc_version + libchdr $chd_version, sha256 $actual_sha)"

if [ -n "$XYLEM_LOCK" ]; then
    expected_sha="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifacts"]["rchash_sha256"])' "$XYLEM_LOCK")"
    if [ "$expected_sha" = "PENDING-FIRST-VERIFIED-BUILD" ]; then
        echo
        echo "build-rchash: $XYLEM_LOCK has no recorded rchash_sha256 yet."
        echo "              Reproduce this build (make verify-rchash-xylem), confirm you get"
        echo "              the same hash, then put it in $XYLEM_LOCK under"
        echo "              artifacts.rchash_sha256: $actual_sha"
        exit 0
    fi
    if [ "$actual_sha" != "$expected_sha" ]; then
        echo "build-rchash: libraproxy_rchash.so sha256 mismatch" >&2
        echo "  built:  $actual_sha" >&2
        echo "  locked: $expected_sha" >&2
        exit 1
    fi
    echo "build-rchash: matches $XYLEM_LOCK"
fi
