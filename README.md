# Leaf-RAOfflineProxy-Pak

Leaf managed-service pak packaging [misantronic/RAOfflineProxy](https://github.com/misantronic/RAOfflineProxy)
for your Miniloong Pocket 1 (`mlp1-xylem`) or RG DS Plus (`rgdsplus-xylem`) on
Leaf 1.0, per `umrk-workspace/plans/RAOfflineProxy/README.md`.

## Supported devices

- Miniloong Pocket 1 on Leaf 1.0 (`mlp1-xylem`)
- RG DS Plus on Leaf 1.0 (`rgdsplus-xylem`)

Leaf 0.14 gets no more updates; the last version for it is
[0.1.2](https://github.com/Utility-Muffin-Research-Kitchen/Leaf-RAOfflineProxy-Pak/releases/tag/v0.1.2).

**Status:** 0.1.1 and 0.1.0 (real) and 0.0.1 (inert floor) are published in
the Pak Rat catalog, all immutable. 0.1.1 is the refreshed upstream pin plus the
patch data bundled standalone Flycast loads offline, gated to Leaf/Jawaka
`0.12.0`. The 0.1.0 row keeps its `0.10.0` minimum, so older Leaf releases keep
being offered 0.1.0. 0.1.2, released on GitHub, corrects the setup wording in
the pak (Hardcore off and the service on before the first online launch), with
the same `0.12.0` gate. 0.1.3 is an unpublished candidate that adds the Xylem
packages; the stock `mlp1` package is no longer released. A version is published
only by a deliberate tag and catalog change, never from this README.

## Layout

- `release-lock.json` — pak-level pin: versions, minimum Leaf/Jawaka floor
  (`0.12.0`), toolchain image digest, sibling commits. `pak.json` and
  `floor/requirements/` carry the same pair; `make test-version-metadata`
  fails when any copy disagrees.
- `locks/upstream.lock.json` — upstream tag/commit/archive hash plus the
  production import-graph exclusions.
- `locks/runtime.lock.json` — CPython / liblzma / CA bundle pins and the
  system-library ABI boundary.
- `locks/xylem.lock.json`: Xylem toolchain digest, Xylem Catastrophe commit and
  tree hash, glibc 2.42 ceiling, Xylem system Python requirement, and trimmed
  Xylem ABI allowlist.
- `pakrat.json`: Pak Rat catalog entries for `mlp1-xylem` and
  `rgdsplus-xylem`.
- `xylem/`: Xylem `launch.sh.in` and `service-run.in` templates (Wayland and
  `/mnt/sdcard` fallbacks; runs Xylem's `/usr/bin/python3`; no floor package).
- `scripts/audit-abi-xylem.sh`: verifies every Xylem package has no bundled
  runtime, `libpython`, `liblzma`, or `__pycache__`, and every ELF has no
  RPATH/RUNPATH, only allowed SONAMEs, and glibc symbols at or below 2.42.
- `patches/app/*.patch` — the focused Leaf patch over the upstream tag
  (`-p1` at the extracted tarball root):
  - `storage.py.patch` — SQLite `DELETE`/`EXTRA` enforced by read-back,
    startup `integrity_check`, quarantine-and-refuse on corruption, JSON
    fallback disabled; learned logins looked up per user, or the most
    recent sign-in, never whichever row the table returns first.
  - `award_signing.py.patch` — the signing key is synced to the card before
    the first award that depends on it.
  - `config.py.patch` — strips upstream's distro detection and its
    RetroArch/PPSSPP/Dolphin/batocera/ROCKNIX config readers; the state
    directory comes from `RAOFFLINEPROXY_CONFIG_DIR` and the port is fixed.
    `assemble-app.sh` fails if any shipped module names such a reader or
    path again.
  - `network.py.patch` — 500 ms reachability probe bound; failed probes are
    cached, not repeated before every request.
  - `flusher.py.patch` — flushes use only tokens learned from proxied
    traffic (no RetroArch cfg reads); single-account guard: pending awards
    flush with their owner's own token or wait.
  - `proxy_service.py.patch` — 4-worker bounded gate with non-daemon
    threads and `block_on_close`; fixed `/leaf/health` before normal
    dispatch; sparse pending-award connectivity sweeps (no idle polling);
    upstream PID/inode/self-update machinery removed; per-account queue
    guard; no image-download scheduling after pass-through.
- `src/raofflineproxy/leaf_service.py` — supervised foreground entry
  (`-m raofflineproxy.leaf_service`): lease-fd validation, required-env
  checks, fixed config, SIGTERM/SIGINT drain. Overlaid at assembly.
- `scripts/fetch-sources.sh` — lock-verified source downloads into
  `workdir/sources/` (fails on mismatch; never fetches unpinned refs).
- `scripts/build-runtime-cpython.sh` — private CPython runtime built in the
  pinned `mlp1-toolchain` container, pruned/flattened/stripped, with a
  PYTHONHOME relocation proof.
- `scripts/assemble-app.sh` — re-derives `build/mlp1/app/raofflineproxy`
  from the lock: extract, allow-list prune, patch, overlay, byte-compile,
  and import-graph qualification.
- `pak.json`, `launch.sh`, `src/service-run` — real service manifest, inert
  foreground UI launcher, supervised Python entry, and dual Leaf/Jawaka gate.
- `floor/`, `scripts/package_floor.py` — stable-id inert compatibility floor.
- `scripts/package_mlp1.py` — deterministic real pak assembly, license
  inventory, symlink/case-collision rejection, and ZIP output.
- `scripts/package_check.py` — manifest, layout, excluded-module, host-path,
  and ZIP regular-file checks.
- `ports/mlp1/Makefile`, `src/ui_main.c` — minimal Catastrophe information and
  floor screens; `res/icon.png` is the bundled Catastrophe icon with its MIT
  license recorded in the package.
- `scripts/device/r0-offline-spike.sh` — on-device R0 evidence script
  (offline simulation, queue/durability checks).
- `docs/r0-evidence.md` — device evidence and measurements for R0.

`workdir/` and `build/` are ignored build products; everything re-derives
from the locks.

## Locked sibling bootstrap

The build reads sibling checkouts next to this one, and each is pinned by
commit in `release-lock.json`. Nothing tracks a branch: a sibling at any other
commit is a different input, and the build refuses it.

| Sibling | Lock key | Used for |
| --- | --- | --- |
| `Catastrophe` | `catastrophe_commit` (tree `catastrophe_tree`) | the pak's UI and floor screens; a build input |
| `Jawaka` | `jawaka_commit` | the real Pak Rat client `make catalog-selection-smoke` drives; test only |
| `Leaf` | `leaf_commit` | the local-feed generator for the same smoke; test only |

A fresh bootstrap, from an empty directory:

```sh
git clone https://github.com/Utility-Muffin-Research-Kitchen/Leaf-RAOfflineProxy-Pak.git
lock() { python3 -c 'import json,sys; print(json.load(open("Leaf-RAOfflineProxy-Pak/release-lock.json"))[sys.argv[1]])' "$1"; }
for repo in Catastrophe Jawaka Leaf; do
  key="$(echo "$repo" | tr '[:upper:]' '[:lower:]')_commit"
  git clone "https://github.com/Utility-Muffin-Research-Kitchen/$repo.git"
  git -C "$repo" checkout --detach "$(lock "$key")"
done
cd Leaf-RAOfflineProxy-Pak
make test-package          # needs Docker and the pinned mlp1-toolchain image
```

`make ui-mlp1` (and every `mlp1` package build) runs
`scripts/verify-catastrophe.sh`: your Catastrophe checkout must be at
`catastrophe_commit` with no local changes, and a plain directory must hash to
`catastrophe_tree`. Point `CATASTROPHE_DIR` at a worktree of the pinned commit
if your Catastrophe checkout is elsewhere.

For `mlp1-xylem` and `rgdsplus-xylem`, the build fetches the pinned Xylem
Catastrophe commit into `build/deps/Catastrophe-xylem` automatically, or uses
`../Catastrophe-xylem` if present. You can override the checkout with
`XYLEM_CATASTROPHE_DIR` and the toolchain container with `XYLEM_IMAGE`. The
Xylem packages do not bundle CPython or a CA file: they use Xylem's own
`/usr/bin/python3` (3.11 or newer, shipped by the image's PortMaster floor) and
`/etc/ssl/certs/ca-certificates.crt`. One `libraproxy_rchash.so` is built once
and shared by both boards; only `raofflineproxy-ui` is built per board.

## Corresponding source

`make dist-source` writes `build/dist/raofflineproxy-<version>-source.tar.gz`:
this repository at `HEAD`, every archive the locks name (upstream
RAOfflineProxy, CPython, xz, the CA bundle, rcheevos, libchdr; CPython, xz, and
the CA bundle are for `mlp1` only) and both locked
Catastrophe trees, with a `corresponding-source.json` listing each input's
hash. It refuses a working tree with uncommitted changes. You can rebuild all
packages from the extracted archive alone:

```sh
tar -xzf raofflineproxy-<version>-source.tar.gz
cd raofflineproxy-<version>-source/Leaf-RAOfflineProxy-Pak
make package-mlp1 package-floor-mlp1 package-mlp1-xylem package-rgdsplus-xylem
```

The toolchains are the `mlp1-toolchain` image in `release-lock.json` and the
`xylem-toolchain` image in `locks/xylem.lock.json`. `make test-dist-source`
extracts the archive with downloads disabled and checks the inputs, both
Catastrophe trees, and the assembled app against your checkout. With
`DIST_SOURCE_REBUILD=1`, as CI runs it, it rebuilds all four packages offline
and requires identical ZIPs.

## Commands

```sh
scripts/fetch-sources.sh                    # verify/download all pinned sources
scripts/build-runtime-cpython.sh            # build mlp1 runtime -> build/mlp1/runtime
scripts/assemble-app.sh                     # patched app -> build/mlp1/app
make package-platform PLATFORM=mlp1         # stage and zip mlp1
make package-platform PLATFORM=mlp1-xylem   # stage and zip mlp1-xylem (under dist/)
make package-platform PLATFORM=rgdsplus-xylem # stage and zip rgdsplus-xylem (under dist/)
make dist-pakrat                            # build the two packages of a release into dist/ with SHA-256 sums
make package-floor-mlp1                     # inert floor assembly (mlp1 only)
make test-package test-version-gate         # structural, ABI, and gate checks for all platforms
make test-version-metadata                  # check locks, pak.json, and pakrat.json agree
make test-app-imports                       # strict DeprecationWarning/SyntaxWarning import check
make test-network-fixtures test-account-guard test-precache-fixtures
make test-chd-reader                        # CHD track layout on synthetic discs
make test-state-compat                      # 0.1.0 state: upgrade and rollback
make catalog-selection-smoke                # real Pak Rat client, version ladder
make dist-source test-dist-source           # corresponding source and rebuild
```

## Runtime contract (implemented in the patch set)

- Listener `127.0.0.1:8080`, origin `https://retroachievements.org`, neither
  configurable.
- Durable state only under the dir named by `RAOFFLINEPROXY_CONFIG_DIR`
  (the pak maps it to `$USERDATA_PATH/RAOfflineProxy`): SQLite cache,
  pending awards, cached tokens, award-signing secret, logs.
- `/leaf/health` is answered before normal dispatch, never touches SQLite,
  and only after the listener serves and requests can complete.
- The service never reads or writes RetroArch configuration and never
  resolves credentials from config files.
- SQLite runs `journal_mode=DELETE`, `synchronous=EXTRA` (verified by
  read-back), startup `integrity_check`, quarantine-and-refuse on
  corruption — pending awards are never silently reset.
- Offline leaderboard submissions are refused explicitly, never queued: a
  leaderboard entry has no achievement id, so queueing one would insert an
  `achievementId=0` row and collide with that column's `UNIQUE` constraint.
- Only rows still awaiting a flush constrain the single-account rule, on both
  the queue side and the flush side.

## Version gating

`min_leaf_version` is the enforced gate, in the Pak Rat catalog and again at
runtime via `lib/leaf-version-gate.sh` (sourced by both `launch.sh` and
`bin/service-run`). It is enforced twice on purpose: the catalog gate stops a
fetch, but does nothing about a pak already on the card when Leaf is rolled
back or the card is moved to another device.

`min_jawaka_version` is declared in `pak.json` and recorded by Jawaka's
discovery, but is **not** a hard runtime gate. Nothing on the device publishes
an installed Jawaka version — `release.json` carries `schema`, `product`,
`platform`, `version`, `release_id`, `installed_at` and `source`, and no
component exports `UMRK_JAWAKA_VERSION` — so requiring one would fail closed on
every real install. Jawaka ships inside the Leaf release payload, so the Leaf
version already pins it. If a future Leaf publishes `jawaka_version`, the gate
picks it up and enforces it automatically.

## License

GPL-3.0-only, copyright Utility Muffin Research Kitchen. See [LICENSE](LICENSE)
for the license text and [NOTICE](NOTICE) for the third-party inventory.

The patch series in `patches/` and the Leaf-owned modules in `src/` modify
misantronic's GPL-3.0-only RAOfflineProxy, so the combined work is GPL-3.0-only
rather than MIT like the other UMRK paks.

`Catastrophe-LICENSE.txt` is a verbatim copy of Catastrophe's own MIT
license and keeps that project's copyright line unchanged — it is a
third-party license reproduction, not this repo's attribution.
