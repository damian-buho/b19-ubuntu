<!--
SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>

SPDX-License-Identifier: MIT
-->

# b19/Ubuntu

Root of the entire b19 image tier. This is **two things in one repository**:

1. A concrete Ubuntu base image (digest-pinned, non-root, multi-series).
1. The shared **tool + hook library** that every downstream b19 image runs at build time and at container startup. Most of what lives here never executes for *this* image — it is baked in so children inherit it.

Read this file before editing; it states facts established from the source, not
just what the docs claim. Root conventions live in [../../AGENTS.md](../../AGENTS.md)
(B19\_\* series defaults, namespace layout, make orchestration) — not repeated here.

## What this image actually is

- `Dockerfile` `upstream` stage = `ubuntu@${B19_UBUNTU_HASH}` (pinned by **digest**, not tag → reproducible). The digest comes from
    `.container/foundation/deps/ubuntu/{series}.sha256.deps`.
- The image ships as **one layer**. `assembled` copies `upstream` and runs both build stages, whose last foundation hook `990-prune-image.sh` deletes what the image leaves out; `final` is `COPY --from=assembled / /` on `scratch`, which copies the merged tree. A file `dist-upgrade` rewrites or the hook deletes therefore costs nothing, where a layered image keeps the shadowed copy. Image cleanup is an entry in that hook’s list, nowhere else. That `COPY` keeps everything the source layer keeps (ownership, setuid, file capabilities, hardlinks) under both buildx and buildah; POSIX ACLs and BuildKit `user.*` xattrs are already lost at layer export, so a tar pass would not save them. The list keeps `/usr/share/doc/*/copyright` on purpose; the dpkg `01_strip_docs` excludes are a separate thing that only stops packages installed later from adding docs. All `ARG`/`ENV` sit in the filesystem-less `environment` stage that both inherit, so they are declared once; only `USER`, `WORKDIR`, `ENTRYPOINT`, `HEALTHCHECK`, the runtime `B19_VERBOSITY` and the per-series `B19_UBUNTU_SERIES` are set on `final`. Children still build on top in layers as before.
- Setuid/setgid bits are stripped from every regular file by the inheritable hook `always/post/980-strip-setuid.i.sh` (`b19-strip-setuid`) at the end of every build stage that runs as root, children included, except the space-separated paths in `B19_SETUID_ALLOW` (empty by default); `test.d/0610-no-setuid-files.sh` fails an image that still carries one outside the allow-list.
- Binaries `fd`, `gojq`, `minijinja-cli` are **compiled in this image’s own builder stages** (`b19-tools-rust` on `b19/rust:musl`, `b19-tools-go` on `b19/go`), pinned in `.container/compile-rust/deps/build.cargo.deps` and `.container/compile-go/deps/build.go.deps`. The stages run at `BASE_ARCH` and cross-compile only the cell’s `TARGETARCH`, so a QEMU cell never compiles. The builders are `*_IMAGE` copy sources read at their last published tag, so the downstream chain stays acyclic; `fleet` plans them as lead edges.
- Runs as `ubuntu` UID/GID **1000**, home `/app`. Root is only used during the
    `foundation` build stage. The one runtime exception is opt-in: `--user 0` plus `B19_PUID` makes `0010-remap-user` move the account to that UID/GID and `setpriv` back down before secrets load or anything starts. [use-non-root](docs/how-to/use-non-root.md)
- PID 1 is `catatonit -g`; entrypoint is `entrypoint.d`; healthcheck is `healthcheck.d`. These three are **inherited** by every child — children must not redefine them.
- `CMD` is intentionally **absent** (the Dockerfile comment warns against `sleep infinity`). Children set their own `CMD`.

## Build model (the core mechanism)

Two `RUN build-stage <name>` calls drive the whole build:

| Dockerfile call          | User     | Hook dir consumed                           |
| ------------------------ | -------- | ------------------------------------------- |
| `build-stage foundation` | root     | `.container/foundation/build.d/foundation/` |
| `build-stage user`       | uid 1000 | `.container/user/build.d/user/`             |

`build-stage` (`tools.d/build-stage`) sources `process-hooks` once per phase, in
order: **`always/pre` → `pre/` → `on/` → `post/` → `always/post`**. Within a
phase, scripts run in numeric order (`fd … | sort -zn`).

**`always` is a reserved stage name.** `build.d/always/{pre,post}` runs on
*every* `build-stage` call whatever the stage is called — the fleet uses ~20
names (`base`, `root`, `user`, `compile-go`, `fetch`, …), and a downstream image
may invent more. Setup that must hold for all of them (build-host CA trust)
lives there once instead of being copied per stage; `*.i.sh` makes it ride the
whole lineage. `B19_BUILD_ALWAYS_ENABLED=false` opts a stage out. `${STAGE}` is
the real stage inside these hooks, `${SCOPE}` the directory being run.

**`export` is reserved too.** A builder stage runs `build-stage export` as root;
each base under it may ship `build.d/export/post/<low number>-*.i.sh` writing
its runtime into `/export`, the project adds `500-*.sh` for its application, and
the final `FROM b19/ubuntu` stage does `COPY --from=<builder> /export/ /`. `ENV`
does not cross that `COPY`, so a base ships its defaults as an `entrypoint.d`
hook. [use-build.d](docs/how-to/use-build.d.md#export-hooks-export)

**The inheritance rule (most important fact in this repository):** after running a
phase, `process-hooks` *deletes* every `*.sh` **except** `*.i.sh`. So:

- `*.sh` hooks = run once for the current image, then gone. Use for one-off setup (install apt, locales, create user, cleanup).
- `/build.d` is root-owned, so the `user` stage cannot delete its one-shot `*.sh`: `process-hooks` skips the delete, and `always/pre/005-purge-stale-user-hooks.i.sh` removes every leftover non-`.i.sh` under `/build.d/user` at the start of the next ROOT stage. A child copies `user/build.d/` without `--chown`.
- `*.i.sh` hooks = **inheritable**; they survive into the image layer. Foundation seeds them into `build.d/base/`, `build.d/root/`, and `build.d/user/` so a downstream image that does `COPY .container/base/ /` + `RUN build-stage base` re-runs them automatically. See `scaffold/Dockerfile.template` for the downstream pattern (it consumes the `base` stage, not `foundation`).

Consequence: `build.d/foundation/` is where *this* image is assembled;
`build.d/{base,root,user}/` is the library *children* execute. Put reusable build
logic in `*.i.sh` under base/root/user; put image-local logic in `*.sh` under
foundation.

## Runtime lifecycle

`catatonit -g` → `entrypoint.d` runs numbered hooks from `.container/user/entrypoint.d/`:
set-signals → set-verbosity → remap-user → load-secrets → set-cpu-count → check-ports → print-lineage →
copy-overlay → parallel-j2 (render `.j2`) → select-command → validate-secrets →
bootstrap → run-command → start → finalize. A bare `docker run img <cmd>` is
CLAIMED at 2000 (`ENTRYPOINT_COMMAND_EXECUTED=Y`) and RUN at 4000, so it passes
the same secret validation and bootstrap as a service; the debug escape hatches
are `B19_SECRETS_ENABLED=false`, `B19_BOOTSTRAP_ENABLED=false` or `--entrypoint
bash`. A `<cmd>` the image does NOT carry fails closed with `127`
at 2000 instead of falling through to bootstrap/start and finishing green. An
image wrapping ONE program takes its SUBCOMMAND as argv (`docker run img
validate`), so that first arg is expected not to be a command: it sets
`B19_SINGLE_COMMAND_IMAGE=Y` and consumes `"$@"` in its own `5000-start.sh`.
9000-finalize still exits `127` when nothing ran the argv, so the mode cannot
resurrect the silent green. `B19_ENTRYPOINT_VERBOSITY` lowers the hooks up to 3000 and
4000 restores `B19_VERBOSITY` for the payload, so a tool runner keeps `b19-run`
output at `info` without the lifecycle lines. Every
stage and hook is toggleable at runtime via `B19_*` env (no rebuild) — see
[docs/features.d/feature-toggles.md](docs/features.d/feature-toggles.md).

## The runner family (one pattern, eight runners)

All lifecycle subsystems are the *same* numbered-script runner: drop a numbered
`*.sh` into the dir, it is auto-discovered, sorted, and executed; layers merge via
overlay. Runners: `entrypoint.d`, `healthcheck.d`, `test.d`, `bootstrap.d`,
`build.d`, `benchmark.d`, `report.d`, `shell.d`. Overview:
[docs/features.d/runner-family.md](docs/features.d/runner-family.md).

## Directory map

```text
.container/
  foundation/            # root-stage payload, COPYed to / then `build-stage foundation`
    tools.d/             # the b19 CLI library (on PATH in every image) — see below
    build.d/
      foundation/        # *.sh: assemble THIS image (apt, locales, user…)
      base/ root/        # *.i.sh: inheritable build hooks for downstream stages
    command.d/ etc/ locale/ overlays/ deps/
  user/                  # uid-1000 payload, COPYed to / then `build-stage user`
    entrypoint.d/ healthcheck.d/ bootstrap.d/ test.d/
    benchmark.d/ report.d/ shell.d/
    build.d/user/        # *.i.sh: inheritable user-stage build hooks
    app/                 # .signals, .forbidden-ports.txt
docs/                    # deep references (see index below)
docs/features.d/         # one capability per file, user-facing framing
scaffold/                # Dockerfile.template + deps skeleton for new downstream images
reports/                 # lint/scan/bridge outputs (generated; do not hand-edit)
.makefile/               # m6e submodules: core, b19, container (build framework)
```

## tools.d — the b19 CLI library

These are on `PATH` (`/tools.d`) in this and every downstream image. Prefer them
over raw shell so logging, i18n, caching, and offgrid guards apply uniformly:

- `b19-log <level> <tag> [msg]` — leveled (error/warn/info/debug), color-aware, honors `NO_COLOR`. Piped input (how `b19-exec` routes process output) skips level filtering — the level only picks the color, so payload output always reaches the console. A colored line encodes the level as its COLOUR, which a captured log drops on the floor — so the plain (`NO_COLOR`) path prints the level as its own column. That is what makes a warn findable in `reports/*.log` and quotable by m6e-run’s warning reveal; payload passthrough keeps the bare shape. `B19_LOG_FORMAT=json` writes one JSON object per line instead, and a piped line that already is one passes unchanged. [docs](docs/how-to/use-b19-log.md)
- `b19-log-format <level> <tag>` — what `b19-exec` runs per stream: plain `b19-log` unless `B19_LOG_FORMAT=json`, then one long-lived `gojq` over `/etc/b19/log-format.jq` and the regular expression rules in `/log-formats.d/`. A line that has been parsed keeps its native form in `raw`, which Alloy restores as the body for CrowdSec. A payload object never gains a `tag`, since Alloy reads a tag as “this body is a b19 record”. `gojq` runs under `setsid` because Go honours no inherited ignore of `TERM`, so `catatonit -g` would kill it at `docker stop` and lose the last lines. A failing `gojq` hands the stream to `b19-log`. Rule files skip `decomment`, which would cut a `#` inside a rule. [docs](docs/how-to/use-b19-log.md#parsing-a-services-own-lines)
- `b19-run [--timeout S] [--retries N] [--backoff S] [--reveal Y|N] <tag> <msg> -- <cmd>` — timed wrapper with opt-in timeout and jittered retries; success output hidden unless verbose (`--reveal` overrides), failure always shown. Its plain progress line carries the same level/tag columns as `b19-log`. [timeouts](docs/how-to/use-timeouts.md) [docs](docs/how-to/use-b19-run.md)
- `b19-exec [opts] -- <cmd>` — long-running services; routes stdout/stderr through the logger and supervises the command in its own session, recorded as `${B19_RUNTIME_PATH}/b19-exec/<name>.pid`; `--background --name N [--optional]` starts a second daemon and returns, the payload stops first and daemons follow newest first, and a required daemon’s exit stops the payload with its code; `--stop NAME` ends one recorded command now, skipping that order through a `<name>.stop` marker, and exits `3` when the name is not running; `--passthrough` (`B19_EXEC_PASSTHROUGH=true`) hands output to the container unchanged. [docs](docs/how-to/use-b19-exec.md)
- `b19-fetch <tag> <url> <file> [sha512]` — three-tier cached download (`.fetch/` → BuildKit cache → aria2c), SHA-512 verified, offgrid-aware; one `flock` per cached file (`<file>.lock` beside it) spans the cache check, the download and the copy out, so a parallel build never reads a file mid-download. A lock another uid left unwritable is opened read-only (`flock` works on a read fd) with a `warn` naming its owner. [docs](docs/how-to/use-b19-fetch.md)
- `b19-assert <equals|matches> <tag> <expected|regex> <actual>` — one-line test check; logs expected and found values, exits `1` on a mismatch and `2` on misuse.
- `b19-i18n` — sourced to get `_()` / `_p()` gettext helpers (TEXTDOMAIN `b19`). A C, POSIX or English locale has no catalog, so it installs plain printf helpers instead and forks no `gettext`.
- `b19-log-filter` — sourced to shadow `b19-log` with a function that drops lines below `B19_VERBOSITY` without a process (read per call, since `set-verbosity` changes it mid-run). `healthcheck.d`, `entrypoint.d`, `bootstrap.d` and `process-hooks` source it; a runner that logs many filtered lines should too.
- `b19-skip` — sourced for `b19_skip_key <file>` and `b19_skipped <level> <tag> <prefix> <file>`, the `B19_<RUNNER>_SKIP_<NAME>=true` mute. `healthcheck.d` and `test.d` source it.
- `b19-cache-guard <tag> <dir> <ttl> -- <cmd>` — refreshes a cache dir when it is empty or older than `<ttl>`, under `flock`; `M6E_SHARED_CACHE=Y` leaves staleness to the cache’s external writer, and an unwritable dir degrades to a warning.
- `build-stage`, `process-hooks` — the build hook engine described above.
- `trust-ca-certificates install|remove` — trusts the build host’s CA bundle for one build stage. [docs](docs/how-to/use-b19-fetch.md)
- `b19-ca-distrust list|bundle|system` — the distrusted SHA-256 set (`/etc/b19/ca-distrust.d/*.sha256` plus `B19_CA_DISTRUST`); `system` deselects matches in `/etc/ca-certificates.conf`, `bundle` filters a vendored PEM bundle. A runtime with its own store cuts it from `list`. [docs](docs/how-to/use-ca-distrust.md)
- `b19-load-secrets` / `b19-exec-with-secrets`, `b19-resolve-dep`,
    `read-lineage`/`write-lineage`, `detect-cpu-count`, `detect-memory` (`MEMTOTAL_KB`, capped by the cgroup limit), `check-ports`,
    `install-apt`, `j2-render`/`parallel-j2`/`save-j2`, `keyscan`, `setup-ssh`.
- `b19-is-immutable [PATH]` — exit 0 when PATH (default `/`) sits on a read-only mount, 1 when not, 2 on misuse, read from `B19_MOUNTINFO_PATH`, resolving symlinks. Not `test -w`, which also fails on plain permissions.
- `b19-materialize` — merges `B19_TEMPLATES_PATH` and the chosen overlay into `B19_RUNTIME_PATH`, later layer wins per final path; fails closed on a read-only root whose runtime path is unwritable, since a build-time render drops every runtime value.

## Non-obvious facts / gotchas

- **CLAUDE.md → AGENTS.md.** `CLAUDE.md` is just `@AGENTS.md`; edit this file.
- **`save-j2 "${B19_HOME}"` empties the home of templates.** Only that exact directory harvests: `*.j2` and `*.data.*` move to `B19_TEMPLATES_PATH` and the final path becomes a link into `B19_RUNTIME_PATH`. The original `*.j2` path stays a link into `B19_TEMPLATES_PATH`, so a hook reads a template at any point of the start, even before `0500`; `j2-render` and `parallel-j2` still accept that path. A hook that writes a companion at runtime must write under `${B19_RUNTIME_PATH}${B19_HOME}`.
- **A tmpfs takes the mode of the directory it covers, not its owner.** Docker mounts `--tmpfs /run/b19` as `root:root`, so `/run/b19` ships `3777`; at `775` uid 1000 cannot write it. The setgid bit puts every entry below it in group 0 and `b19-materialize` makes its own entries `g+rwX`, so a foreign uid with `--group-add 0` re-materializes a build-time tree; one without group 0 keeps the build-time render with a `warn`. An existing file in that sticky top is rewritten in place with `dd conv=nocreat`, never renamed or opened with `O_CREAT`: the sticky bit lets only its owner rename over it, and `protected_regular` refuses `O_CREAT` even to root. A child that ships its own file under `B19_TEMPLATES_PATH` gets it rendered at startup, so a build-only template lives elsewhere.
- **Multi-series matrix.** Builds across `B19_UBUNTU_SERIES` ∈ {`resolute`, `noble`} (`projectfile.yaml` → `org.projectfile.ci.matrix`). Image name is series-qualified: `b19/ubuntu:<series>`. Anything series-specific belongs in
    `deps/ubuntu/<series>.*` or `.j2` templates, never hardcoded.
- **deps are declarative.** Add a `*.deps` file under the right `deps/` path and the m6e build auto-discovers it (URL/version/SHA-512, arch-aware) — no Makefile edit. A `git+<url>#<ref>` `url.deps` declares a repository the build clones instead of a file it downloads: no `hash.deps`, `M6E_UPSTREAM__REF` carries the tag. [docs/how-to/use-dependencies.md](docs/how-to/use-dependencies.md).
- **`b19-resolve-dep` clobbers.** It always writes the same `M6E_UPSTREAM_VERSION` / `M6E_UPSTREAM__*` names, and hooks are SOURCED in one shell, so the last `eval` in the stage wins. A hook that reads those values MUST `eval "$(b19-resolve-dep <name>)"` itself — an earlier hook’s resolve is not yours. Silent when the value only feeds a `-X` ldflag: the linker drops an unknown target and the binary keeps its default.
- **A tool image runs under a FOREIGN uid on GHA.** `run-tool` passes the runner’s `--user 1001:1001 --group-add 0`, so only the `other` bits and the `root` group reach a file; the forge runner maps the uid with podman `keep-id` and never shows it. Anything a build hook leaves for runtime READING must be world-readable — `mktemp` creates `0600` and `mv` keeps it, so `chmod 0644` before the rename (`b19-prepare-volumes`). A runtime read or write the uid cannot make degrades to a warning naming the path and uid, never a failure (`check-mounts`, `j2-render`, which needs the DIRECTORY writable since `minijinja-cli -o` renames a temp file). Probe with `docker run --user 1001:1001 --group-add 0` before calling a runtime path done. `test.d/0620-foreign-uid-posture.sh` pins the static half in every image: every file under the read-at-runtime trees (`B19_DEPS_PATH`, the runner dirs, `B19_BIN_PATH`, …) is `o+r`, and `B19_HOME`, the XDG homes and `B19_RUNTIME_PATH` are group `root` with `g+wx`, non-recursively, since a child’s own tree under the home is not a runtime write target. The code trees (`B19_BIN_PATH`, which is `/usr/local/bin`, and every hook and runner dir) are the opposite: root-owned with no group or other write, so a child installs into them from a root stage (`base`), never from `user`; `PATH` carries no directory under the home. A mount point is not checked (its source owns it), nor a directory listed in `B19_POSTURE_STRICT_PATHS`, which a child sets when its daemon refuses a group-writable path (sshd `StrictModes`, tor `DataDirectory`).
- **`NUMPROCS` is unset inside a healthcheck.** `entrypoint.d/0200-set-cpu-count.sh` exports it into the entrypoint’s process tree; the daemon spawns each HEALTHCHECK probe as a fresh process, which inherits nothing. `tools.d/healthcheck.d` sources `detect-cpu-count` itself for this reason — any other parallel runner spawned outside the entrypoint tree must do the same, never trust an inherited `NUMPROCS`. Each check’s fresh `bash` inherits `NUMPROCS`, the loaded secrets and the exported `_`/`_e`/`_p` from it, so it re-sources nothing but `b19-i18n`, and the exported `b19-log` filter drops its lines below verbosity without a process. `healthcheck.d` lists checks with `list_scripts` (leading number, then name), never `fd | sort`.
- **`healthcheck.d` buffers its stderr and prints the verdict first.** Docker keeps only the first 4096 bytes of a probe’s output, so the log waits in an unlinked file and is cut to fit after the failed names. A check’s state change (pass→fail, fail→pass, new reason) is one `warn` line to `B19_HEALTH_LOG_TARGET` (PID 1’s stderr), kept in `${B19_TEMP_PATH}/healthcheck.d/reported.<name>`.
- **`healthcheck.d` reports not ready while `bootstrap.d` runs.** The runner writes its pid to `${B19_RUNTIME_PATH}/bootstrap.d.pid`, and the probe fails while that pid lives, so a temporary server a bootstrap script starts on the service port (o9s/mongodb’s replica-set init) never marks the container healthy before the real one listens. The gate keys on bootstrap, never on a `b19-exec` payload record: a dozen fleet images start their payload without `b19-exec`.
- **One check list, three runner names.** A check marks its signal in its filename: `*.live.sh` is liveness, any other `*.sh` readiness. The runner keys its selection, state dir and lock on `$0`: `healthcheck.d` runs all (Docker’s one `HEALTHCHECK`, the gates, `B19_HEALTH_EXIT_AFTER`), `readycheck.d` every non-`.live` check with the gates, `livecheck.d` the `.live` ones with no gate. `readycheck.d` and `livecheck.d` are disjoint, so under Kubernetes no check runs or logs twice. `b19_skip_key` drops `.live`, so a skip variable survives a rename. A liveness check probes the process only, never a dependency or the network.
- **A `test.d` probe of `healthcheck.d` MUST set its own `B19_TEMP_PATH`.** The probe lock is `${B19_TEMP_PATH}/healthcheck.d.lock`, and Docker’s live `HEALTHCHECK` fires every second during the start period, so a probe on the default path waits behind it and, past `B19_HEALTH_LOCK_TIMEOUT`, answers with the live probe’s last verdict without running a single check. Each probe keeps its check output in its own `run.<pid>` directory and writes every state file through a temp file and `mv`.
- **A `test.d` call of `b19-exec` MUST set its own `B19_RUNTIME_PATH`.** `test.d` runs inside the live container, and a payload’s exit stops every daemon recorded under that path. A live payload of any name makes a second one run untracked, but a child with daemons and no payload yet is unprotected, and a test’s `--background` names collide with the real ones.
- **`test.d` doubles must not rely on executing files under `/tmp`.** That mount can be noexec, so a stub script there fails with `Permission denied` (exit 126) and the test silently exercises the real tool instead. Define the doubles as shell functions and `export -f` them into the child shell — see `test.d/0210-b19-fetch-near-cache.sh`.
- **A hook child that reads stdin starves the hook list.** `process-hooks` feeds its `while read` loop from a process-substitution pipe on fd 0, and `b19-run` passes stdin through — a child like `npm` that drains stdin (r8e/shields: `npm run build`/`npm prune`) consumes the queued hook paths, so every hook after it silently never runs and the stage still exits 0. Guard such calls with `< /dev/null` in the hook.
- **A hook that SOURCES a `tools.d` command ends the stage.** Hooks share one shell, so the `exit 0` a command like `parallel-j2` takes on its no-op path ends `build-stage` with status 0, and every later hook (`980-strip-setuid`, `always/post`) silently never runs; call tools as commands, source only the `b19-i18n`-style libraries.
- **An entrypoint trap cannot forward to a running payload.** Bash runs a trap only after the foreground command ends, and `5000-start.sh` runs `b19-exec` in the foreground, so every signal is forwarded by `b19-exec` itself. Its command sits in its own session, outside `catatonit -g`’s group, so nothing else reaches it and each signal arrives once; a hook that starts a daemon with a bare `&` is outside that contract.
- **`$(< file)` on a vanished file kills the shell under `set -e` on noble.** Bash 5.2 (noble) exits at once with status 1 and no message, `|| return` and `2>/dev/null` notwithstanding; 5.3 (resolute) does not. A `/proc/PID/stat` read races the reaper, so read it with `{ read -r x < "/proc/$pid/stat"; } 2>/dev/null || …` (`b19-exec` `proc_field`).
- **`wait -n` can sleep through a child’s exit** (`b19-exec` and `healthcheck.d` each keep a heartbeat child in the wait list for it). Bash 5.3 `wait_for_any_job` checks for a running job in one SIGCHLD-blocked section and calls the blocking `waitpid(-1)` in another; a child that exits during the check is reaped by the handler on unblock, and the wait then sleeps until some other child exits. Logger procsubs never do, so a supervisor hung on an exited `b19-exec -- true` until the 600 s test timeout. `b19-exec` keeps a `sleep` heartbeat in its wait list so a missed exit is found within `HEARTBEAT_SECONDS`, and skips `wait -n` once the command is gone (Bash 5.2 reaps it inside a trap). Plain `wait PID` checks and blocks in one section and is safe. Reproduce with `strace --inject=rt_sigprocmask:delay_enter=…` and a child that exits during the held call.
- **`B19_DISK_BUDGET_` is a scanned prefix.** `healthcheck.d/hourly/0100-check-disk-budget.sh` reads every variable under it as `B19_DISK_BUDGET_<VAR>=<size>`, `<VAR>` naming the variable that holds the path, so no setting may ever be named under it; its knobs are `B19_HEALTH_DISK_*`. [disk budgets](docs/how-to/use-healthcheck.d.md#disk-budgets)
- **i18n is mandatory.** User-facing strings go through `_()`/`_p()`; update
    `.container/{stage}/locale/*.pot|*.po` (es, uk). Don’t add English-only output. Tests are the one exclusion: `test.d` starts every script under `LC_ALL=C.UTF-8`, because compose forwards the host’s `LANG` and every image generates `B19_LOCALES`, so a check matching an English message would otherwise fail on a translated host.
- **`always/pre` runs on a bare base.** In the `foundation` stage it precedes `500-install-apt`, so nothing from `common.apt.deps` (`curl`, `aria2c`) exists yet; a tool it calls must degrade to Bash built-ins. A probe that cannot run exits `127`, which callers treat as fatal, never as “cache down”.
- **offgrid is real.** `B19_OFFGRID_MODE=Y` must stay honored: any new network access needs a guard + cache path. Reference: [use-offgrid](docs/how-to/use-offgrid.md).
- **`update-apt` retries the whole `apt-get update`, not just apt’s own `Acquire::Retries`.** `archive.ubuntu.com`’s GeoDNS redirect lands on whatever official mirror is nearest (e.g. `ubuntu.mirrors.ovh.net` for OVH-hosted runners), and that mirror’s rsync is not atomic — a build can catch it mid-sync and get a transient `BADSIG` on `InRelease` that self-heals within seconds. `Acquire::Retries` does not reliably cover a signature-verification failure, so `update-apt` wraps the call in its own backoff loop instead of loosening `--error-on=any`. Known limitation: retries run per build inside the `flock`-serialized shared apt-lists cache, so a long bad-mirror window makes every queued build pay its own retry cost rather than the problem being solved once — a pinned/self-hosted mirror or an atomic snapshot service (e.g. `snapshot.ubuntu.com`) would remove this at the root; not yet done.
- **The sources name a mirror list, not a mirror.** `URIs: mirror+file:/etc/apt/mirrors/ubuntu.list`, rendered from `B19_UBUNTU_MIRROR_<ARCH>` (`priority:1`) plus `B19_UBUNTU_FALLBACK_MIRRORS_<ARCH>`, so a mirror whose index is ahead of its pool (OVH served `apache2-utils …2ubuntu2.8` in `resolute-security` while its pool held `.7`, 2026-11-12) costs one `Ign:` line and the deb comes from the next mirror. That covers a failed download only; a `BADSIG` index is still the `update-apt` retry loop’s job. Every mirror is `https://`, and the bare upstream has no CA store: until `ca-certificates` installs, apt verifies against `/etc/apt/b19-bootstrap-ca.crt`, copied from the `b19-tools-rust` builder’s store (`pre/150-trust-bootstrap-ca.sh`), and `990-prune-image.sh` drops it. `test.d/0100-check-apt-mirrors.sh` fails on any `http://` source, so a build override naming an `http://` mirror fails the image.
- **`--max-tries` does not cover most bad HTTP statuses.** aria2c 1.37 classifies only 503 (and network errors) as retryable; 500/502/504 all collapse into exit 22 and abort on the FIRST attempt, so `B19_DOWNLOAD_MAX_TRIES` never applies to them. Measured against a local server: 500 → 1 request, 503 → 4 requests, 404 → 1 request. The `--retry-on-*` options that would change this do not exist in 1.37. `b19-fetch` therefore wraps the whole download in its own `B19_DOWNLOAD_ATTEMPTS` loop with jittered backoff, retrying only `B19_DOWNLOAD_RETRY_CODES`; a 404 or checksum mismatch still fails on the spot. When a near cache was in use, the loop ends in ONE final run against the origin URLs (never mixed with the cache URLs in one aria2c call) before it gives up, so a cache that is up but refuses or fails a host costs the attempt budget, not the build. This matters most on GHA, where no near cache fronts `github.com` release downloads.
- **No certificate lives in this repository.** Trust for a privately fronted near cache comes from the build host via `M6E_CA_CERTIFICATES`, rides the `fetch` build context, and is dropped again inside the same `RUN` — see [docs/how-to/use-b19-fetch.md](docs/how-to/use-b19-fetch.md). Never commit a `.crt` here or bake one into a layer: it is environment data, it reaches only one image lineage, and it silently expires with the issuing proxy.
- **`setup-docker-sources` arms a test.** Adding the Docker apt repository also renames `/test.d/0900-docker-connect.sh.disabled` to `.sh`, so every downstream image that ships the Docker CLI asserts `docker system info` at `make container-test` time. It skips, logging the path, when nothing is configured to answer: a `unix://` `DOCKER_HOST` (the default) with no socket, or a `tcp://` one with `DOCKER_TLS_VERIFY` set and no `ca.pem` under `DOCKER_CERT_PATH`. A configured daemon that does not answer still fails it.
- **A per-build value never goes in the `environment` `ENV` block.** buildah `--layers` caches `ENV SERIES=${S}` by its text, which is the same for every `S` ([buildah#5575](https://github.com/podman-container-tools/buildah/issues/5575)), so a stage of only `ARG`/`ENV` is reused whole and keeps the first build’s value. `B19_UBUNTU_SERIES` is therefore set in `final`, after the per-series `COPY`; `RUN` steps read the `ARG` directly.
- **Defaults live in the Dockerfile** `ENV`/`ARG` block — not in templates (root rule: no duplicate defaults). The Dockerfile `ENV` is the source of truth for every `B19_*` runtime default; [docs/how-to/configure-environment.md](docs/how-to/configure-environment.md) documents them.
- **`reports/` is generated.** Treat as build output.
- Defaults you’ll rely on: home `/app`, prefix `/usr/local`, temp `/tmp` (tmpfs during build), parallelism via `NUMPROCS`, XDG paths under `/app`, build download cache under `/var/cache/b19`.
- **Keep `--mount=type=cache` targets out of `${B19_HOME}`, and never `chown -R` / `chmod -R` the home from a build hook.** buildah `--layers` ≤1.42 ([#6747](https://github.com/containers/buildah/issues/6747), fix PR [#6981](https://github.com/containers/buildah/pull/6981) unmerged) restores the mtime of the directory that holds a cache mount when it removes that mount. The differ then reads the directory as unchanged and omits its tar entry, but it still writes the changed children. Extraction gives the orphaned parent `root:root 755`, and the next stage cannot write its own home. Measured on 1.42.1, with a cache mounted below the home: a new **file** directly in the home is safe; a change to a **pre-existing** file in the home triggers it; a new **directory** inside a pre-existing subdirectory triggers it as well. `b19-prepare-volumes` does the last one, so a plain `mkdir -p` is enough to trigger it — a recursive `chown` is not necessary. `${B19_DOWNLOAD_PATH}` sits under `${B19_CACHE_PATH}` to keep the home clear of cache mounts.
- **A posture heal inside that RUN is a no-op** (measured, 1.42.1): the values already match, buildah restores the directory mtime on mount cleanup, and its tar filter drops the pulled-up parent regardless. A separate `RUN` step re-asserts it, and so does a commit outside the build — the latter is what the post-build `M6E_BUILDAH_HEAL` in the buildah backends does, so shipped images and `test.d` stay correct.
- **BuildKit hits the same symptom, GHA-only.** `docker buildx build` has its own analogous layer-differ gap, so any GHA-published b19 image (buildx is the GHA backend; Forgejo uses buildah) can ship the identical corrupted `${B19_HOME}` — measured directly on a published `b19/crystal` image (`ubuntu:ubuntu 755` instead of `ubuntu:root 775`). `M6E_BUILDX_HEAL` in `m6e/container/scripts/backends/buildx/buildx-build` and `projectfile/actions/container-build/buildx/build.sh` heals it the same way, as a plain `docker build` layer (never `docker buildx build`, which resolves `FROM` against whatever builder the caller has active via `buildx use` — invisible to an image only `docker load` put in the daemon).

## Docs index

How-to articles live in `docs/how-to/`, one per `docs/features.d/` fragment —
the fragment is the pitch, the article is the guide (fragment stem `x.md` pairs
with `docs/how-to/use-x.md`). Read the matching one before touching a subsystem:

- Build time: [use-build.d](docs/how-to/use-build.d.md) · [use-dependencies](docs/how-to/use-dependencies.md) · [use-apt-cache](docs/how-to/use-apt-cache.md) · [use-pinned-base](docs/how-to/use-pinned-base.md)
- Runtime: [use-entrypoint.d](docs/how-to/use-entrypoint.d.md) · [use-timeouts](docs/how-to/use-timeouts.md) · [use-bootstrap.d](docs/how-to/use-bootstrap.d.md) · [use-healthcheck.d](docs/how-to/use-healthcheck.d.md) · [use-test.d](docs/how-to/use-test.d.md)
- Command-line tools: [use-b19-log](docs/how-to/use-b19-log.md) · [use-b19-run](docs/how-to/use-b19-run.md) · [use-b19-exec](docs/how-to/use-b19-exec.md) · [use-b19-fetch](docs/how-to/use-b19-fetch.md) · [use-tools](docs/how-to/use-tools.md)
- Platform: [configure-environment](docs/how-to/configure-environment.md) — every `B19_*` var, start here · [use-runner-family](docs/how-to/use-runner-family.md) · [use-signals](docs/how-to/use-signals.md) · [use-secrets](docs/how-to/use-secrets.md) · [use-cpu-detection](docs/how-to/use-cpu-detection.md) · [use-lineage](docs/how-to/use-lineage.md) · [use-xdg-paths](docs/how-to/use-xdg-paths.md) · [use-non-root](docs/how-to/use-non-root.md)
- Configuration: [use-templating](docs/how-to/use-templating.md) · [use-overlays](docs/how-to/use-overlays.md) · [use-i18n](docs/how-to/use-i18n.md) · [use-offgrid](docs/how-to/use-offgrid.md) · [use-port-validation](docs/how-to/use-port-validation.md) · [use-shell-hooks](docs/how-to/use-shell-hooks.md)
- [MAKEFILE.md](docs/how-to/MAKEFILE.md) — available make targets (or run `make help`).

Per-capability summaries (the "what does this give me" view) live in
[docs/features.d/](docs/features.d/): one short fragment per feature, assembled
into `FEATURES.md`, each pairing with its how-to article above.
