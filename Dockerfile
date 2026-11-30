# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

ARG B19_GO_IMAGE=registry.invalid/b19/go:latest
ARG B19_RUST_MUSL_IMAGE=registry.invalid/b19/rust:musl
ARG B19_UBUNTU_HASH=sha256:f3d28607ddd78734bb7f71f117f3c6706c666b8b76cbff7c9ff6e5718d46ff64
ARG BASE_ARCH=amd64

# Helpers built at the host arch and cross-compiled for this cell's TARGETARCH only
FROM --platform=${BASE_ARCH} ${B19_RUST_MUSL_IMAGE} AS b19-tools-rust

ARG B19_COMPILE_CACHE
ARG CCACHE_REMOTE_STORAGE
ARG SCCACHE_REDIS_ENDPOINT
ARG B19_UBUNTU_SERIES
ARG B19_COLOR
ARG B19_FETCH_DOCKER_CACHE
ARG B19_FETCH_LOCAL_CACHE
ARG B19_OFFGRID_MODE
ARG B19_VERBOSITY
ARG BASE_ARCH
ARG LANG=""
ARG M6E_AI=N
ARG M6E_APT_CACHE_HOST=""
ARG M6E_APT_CACHE_PORT=""
ARG M6E_BUILD_DEBUG=""
ARG M6E_NAMESPACE
ARG M6E_NEAR_CACHE_HOST=""
ARG M6E_NEAR_CACHE_PORT=""
ARG M6E_NEAR_CACHE_SCHEME=""
ARG M6E_PROJECT
ARG TARGETARCH

ENV CARGO_INSTALL_ROOT="/export/usr/local"

USER 0

WORKDIR ${B19_HOME}

COPY --chown=${B19_UID}:${B19_GID} .container/compile-rust/   /

RUN --mount=type=bind,from=fetch,source=.,target=/fetch                                             \
    --mount=type=cache,target=${B19_COMPILE_CACHE_PATH},sharing=shared                              \
    --mount=type=cache,target=${B19_DOWNLOAD_PATH},sharing=shared,uid=${B19_UID},gid=${B19_GID}     \
    --mount=type=cache,target=${CARGO_HOME},sharing=locked                                          \
    --mount=type=cache,id=apt-cache-${B19_UBUNTU_SERIES}-${BASE_ARCH},target=/var/cache/apt,sharing=shared       \
    --mount=type=cache,id=apt-index-${B19_UBUNTU_SERIES}-${BASE_ARCH},target=/var/lib/apt/lists,sharing=shared    \
    --mount=type=tmpfs,target=${B19_TEMP_PATH}                                                                     \
    env B19_RUST_CROSS_TARGETS="${TARGETARCH}" TARGETARCH="${BASE_ARCH}" build-stage compile-rust

# hadolint ignore=DL3066 # B19_UID comes from the root
USER ${B19_UID}

FROM --platform=${BASE_ARCH} ${B19_GO_IMAGE} AS b19-tools-go

ARG B19_UBUNTU_SERIES
ARG B19_COLOR
ARG B19_FETCH_DOCKER_CACHE
ARG B19_FETCH_LOCAL_CACHE
ARG B19_OFFGRID_MODE
ARG B19_VERBOSITY
ARG BASE_ARCH
ARG LANG=""
ARG M6E_AI=N
ARG M6E_APT_CACHE_HOST=""
ARG M6E_APT_CACHE_PORT=""
ARG M6E_BUILD_DEBUG=""
ARG M6E_NAMESPACE
ARG M6E_NEAR_CACHE_HOST=""
ARG M6E_NEAR_CACHE_PORT=""
ARG M6E_NEAR_CACHE_SCHEME=""
ARG M6E_PROJECT
ARG TARGETARCH

ENV GOFLAGS="-trimpath '-ldflags=-s -w'"

USER 0

WORKDIR ${B19_HOME}

COPY --chown=${B19_UID}:${B19_GID} .container/compile-go/   /

RUN --mount=type=bind,from=fetch,source=.,target=/fetch                                             \
    --mount=type=cache,target=${B19_DOWNLOAD_PATH},sharing=shared,uid=${B19_UID},gid=${B19_GID}     \
    --mount=type=cache,target=${GOCACHE},sharing=locked                                             \
    --mount=type=cache,target=${GOMODCACHE},sharing=locked                                          \
    --mount=type=cache,id=apt-cache-${B19_UBUNTU_SERIES}-${BASE_ARCH},target=/var/cache/apt,sharing=shared       \
    --mount=type=cache,id=apt-index-${B19_UBUNTU_SERIES}-${BASE_ARCH},target=/var/lib/apt/lists,sharing=shared    \
    --mount=type=tmpfs,target=${B19_TEMP_PATH}                                                                     \
    env B19_GO_CROSS_ARCHES="${TARGETARCH}" TARGETARCH="${BASE_ARCH}" build-stage compile-go

# hadolint ignore=DL3066 # B19_UID comes from the root
USER ${B19_UID}

FROM ubuntu@${B19_UBUNTU_HASH} AS upstream

# Config only, no filesystem: shared by the assembly stage and the flat final image
FROM scratch AS environment

ARG B19_CACHE_PATH=/var/cache/b19
ARG B19_COLOR
ARG B19_FETCH_DOCKER_CACHE=Y
ARG B19_FETCH_LOCAL_CACHE=Y
ARG B19_GID=1000
ARG B19_GROUP=ubuntu
ARG B19_HOME="/app"
ARG B19_LOCALES="en_US.UTF-8 uk_UA.UTF-8 es_ES.UTF-8"
ARG B19_OFFGRID_MODE=N
ARG B19_SSH_SCAN_HOSTS="codeberg.org github.com gitlab.com bitbucket.org"
ARG B19_TEMP_PATH="/tmp"
ARG B19_UBUNTU_FALLBACK_MIRRORS_AMD64="https://archive.ubuntu.com/ubuntu/ https://security.ubuntu.com/ubuntu/"
ARG B19_UBUNTU_FALLBACK_MIRRORS_ARM64=https://ports.ubuntu.com/ubuntu-ports
ARG B19_UBUNTU_FALLBACK_MIRRORS_RISCV64=https://ports.ubuntu.com/ubuntu-ports
ARG B19_UBUNTU_MIRROR_AMD64=https://archive.ubuntu.com/ubuntu/
ARG B19_UBUNTU_MIRROR_ARM64=https://ports.ubuntu.com/ubuntu-ports
ARG B19_UBUNTU_MIRROR_RISCV64=https://ports.ubuntu.com/ubuntu-ports
ARG B19_UBUNTU_SERIES
ARG B19_UID=1000
ARG B19_USER=ubuntu
ARG B19_VERBOSITY
ARG M6E_AI=N
ARG M6E_APT_CACHE_HOST=""
ARG M6E_APT_CACHE_PORT=""
ARG M6E_NAMESPACE
ARG M6E_NEAR_CACHE_HOST=""
ARG M6E_NEAR_CACHE_PORT=""
ARG M6E_NEAR_CACHE_SCHEME=""
ARG M6E_PROJECT
ARG M6E_VERSION
ARG TARGETARCH

ARG B19_BIN_PATH=/usr/local/bin

ENV HOME=${B19_HOME}                        \
    XDG_CACHE_HOME=${B19_HOME}/.cache       \
    XDG_CONFIG_HOME=${B19_HOME}/.config     \
    XDG_DATA_HOME=${B19_HOME}/data          \
    XDG_STATE_HOME=${B19_HOME}/.state

# hadolint ignore=DL3064 # security theater
ENV B19_BENCHMARK_ENABLED=true                                                    \
    B19_BENCHMARK_PATH=/benchmark.d                                               \
    B19_BENCHMARK_LOCK_TIMEOUT=3600                                               \
    B19_BENCHMARK_RESULTS_PATH="/tmp/benchmark.d"                                 \
    B19_BIN_PATH="${B19_BIN_PATH}"                                                \
    B19_BOOTSTRAP_ENABLED=true                                                    \
    B19_BOOTSTRAP_LOCK_PATH=${XDG_DATA_HOME}/.bootstrap                           \
    B19_BOOTSTRAP_LOCK_TIMEOUT=""                                                 \
    B19_BOOTSTRAP_PATH=/bootstrap.d                                               \
    B19_BOOTSTRAP_TIMEOUT=3600                                                    \
    B19_BUILD_ALWAYS_ENABLED=true                                                 \
    B19_BUILD_PATH=/build.d                                                       \
    B19_CACHE_CHECK_ENABLED=true                                                  \
    B19_CACHE_GUARD_ENABLED=true                                                  \
    B19_CACHE_GUARD_STAMP=.b19-cache-stamp                                        \
    B19_CACHE_GUARD_TIMEOUT=""                                                    \
    B19_CACHE_CHECK_TIMEOUT=2                                                     \
    B19_CACHE_PATH="${B19_CACHE_PATH}"                                            \
    B19_CA_DISTRUST=""                                                            \
    B19_CA_DISTRUST_ENABLED=true                                                  \
    B19_COMMAND_PATH=/command.d                                                   \
    B19_COMMAND_TIMEOUT=""                                                        \
    B19_DEPS_PATH=/deps                                                           \
    B19_DOCKER_GID=995                                                            \
    B19_DOWNLOAD_ATTEMPTS=3                                                       \
    B19_DOWNLOAD_DISK_CACHE=64m                                                   \
    B19_DOWNLOAD_MAX_TRIES=4                                                      \
    B19_DOWNLOAD_PATH=${B19_CACHE_PATH}/download                                  \
    B19_DOWNLOAD_RETRY_CODES="1 2 6 22 29"                                        \
    B19_DOWNLOAD_RETRY_WAIT=16                                                    \
    B19_ENTRYPOINT_PATH=/entrypoint.d                                             \
    B19_ENTRYPOINT_VERBOSITY=                                                     \
    B19_EXEC_PASSTHROUGH=false                                                    \
    B19_EXEC_STOP_TIMEOUT=20                                                      \
    B19_FETCH_DOCKER_CACHE=${B19_FETCH_DOCKER_CACHE}                              \
    B19_FETCH_LOCAL_CACHE=${B19_FETCH_LOCAL_CACHE}                                \
    B19_GID="${B19_GID}"                                                          \
    B19_GROUP="${B19_GROUP}"                                                      \
    B19_HEALTH_CHECK_TIMEOUT=3                                                    \
    B19_HEALTH_CURL_TIMEOUT=8                                                     \
    B19_HEALTH_DISK_WARN_PERCENT=90                                               \
    B19_HEALTH_DRAIN_FILE=/tmp/b19-draining                                       \
    B19_HEALTH_EGRESS=false                                                       \
    B19_HEALTH_ENABLED=true                                                       \
    B19_HEALTH_EXIT_AFTER=""                                                      \
    B19_HEALTH_EXIT_GRACE=90                                                      \
    B19_HEALTH_HOURLY_INTERVAL=3600                                               \
    B19_HEALTH_INTERVAL_CHECK_DISK_BUDGET=300                                     \
    B19_HEALTH_LOCK_TIMEOUT=4                                                     \
    B19_HEALTH_NETWORK_URL="https://www.w3.org https://www.google.com"            \
    B19_HEALTH_PATH=/healthcheck.d                                                \
    B19_HEALTH_PING_TARGETS="9.9.9.9 1.1.1.1 8.8.8.8"                             \
    B19_HEALTH_REACH_PORT_SAFE=443                                                \
    B19_HEALTH_RETRY_INTERVAL=60                                                  \
    B19_HEALTH_TIER_TIMEOUT=300                                                   \
    B19_HOME="${B19_HOME}"                                                        \
    B19_I18N_ENABLED=true                                                         \
    B19_LINEAGE_FILE=${B19_HOME}/.lineage                                         \
    B19_LOCALES=${B19_LOCALES}                                                    \
    B19_LOG_FORMAT=text                                                           \
    B19_LOG_FORMATS_PATH=/log-formats.d                                           \
    B19_MOUNTINFO_PATH=/proc/self/mountinfo                                       \
    B19_OFFGRID_MODE=${B19_OFFGRID_MODE}                                          \
    B19_OVERLAYS_PATH=/overlays/                                                  \
    B19_PGID=""                                                                   \
    B19_PORT_CHECK_ENABLED=true                                                   \
    B19_PREFIX=/usr/local                                                         \
    B19_PUID=""                                                                   \
    B19_READY_PORT=""                                                             \
    B19_REPORTD_FAT_FILES_AMOUNT=64                                               \
    B19_RUN_BACKOFF_MAX=60                                                        \
    B19_POSTURE_STRICT_PATHS=""                                                  \
    B19_RUNTIME_MODE=docker-compose                                               \
    B19_RUNTIME_PATH=/run/b19                                                     \
    B19_SECRETS_ENABLED=true                                                      \
    B19_SECRETS_PATH="/run/secrets"                                               \
    B19_SETUID_ALLOW=""                                                           \
    B19_SHELL_ENABLED=true                                                        \
    B19_SHELL_PATH="/shell.d"                                                     \
    B19_SINGLE_COMMAND_IMAGE=N                                                    \
    B19_TEMP_PATH="${B19_TEMP_PATH}"                                              \
    B19_TEMPLATES_PATH=/templates                                                 \
    B19_TEST_ENABLED=true                                                         \
    B19_TEST_PATH=/test.d                                                         \
    B19_TEST_RESULTS_PATH="${B19_TEMP_PATH}/test.d"                               \
    B19_TEST_SCRIPT_TIMEOUT=600                                                   \
    B19_TEST_TIMEOUT=300                                                          \
    B19_TOOLS_PATH=/tools.d                                                       \
    B19_UID="${B19_UID}"                                                          \
    B19_USER="${B19_USER}"                                                        \
    DEBIAN_FRONTEND=noninteractive                                                \
    DO_NOT_TRACK=1                                                                \
    ENVIRONMENT=production                                                        \
    LANG=C.UTF-8                                                                  \
    PARALLEL_HOME="${B19_TEMP_PATH}"                                              \
    PATH="${B19_BIN_PATH}:/tools.d:/command.d:${PATH}"                            \
    TERM=xterm-256color                                                           \
    TMPDIR="${B19_TEMP_PATH}"                                                     \
    TZ=UTC                                                                        \
    USER=${B19_USER}

FROM environment AS assembled

ARG M6E_AI=N
ARG M6E_APT_CACHE_HOST=""
ARG M6E_APT_CACHE_PORT=""
ARG M6E_NAMESPACE
ARG M6E_NEAR_CACHE_HOST=""
ARG M6E_NEAR_CACHE_PORT=""
ARG M6E_NEAR_CACHE_SCHEME=""
ARG M6E_PROJECT
ARG TARGETARCH

# hadolint ignore=DL3067 # the upstream rootfs is the base of the assembly
COPY --from=upstream / /

USER 0

WORKDIR ${B19_HOME}

COPY --from=b19-tools-rust   /export/usr/local/bin/fd.${TARGETARCH}              /usr/local/bin/fd
COPY --from=b19-tools-go     /usr/local/bin/gojq.${TARGETARCH}                   /usr/local/bin/gojq
COPY --from=b19-tools-rust   /export/usr/local/bin/minijinja-cli.${TARGETARCH}   /usr/local/bin/minijinja-cli
COPY --from=b19-tools-rust   /etc/ssl/certs/ca-certificates.crt                  /etc/apt/b19-bootstrap-ca.crt

COPY .container/foundation/  /

RUN --mount=type=bind,from=fetch,source=.,target=/fetch                                                         \
    --mount=type=cache,target=${B19_DOWNLOAD_PATH},sharing=shared,uid=${B19_UID},gid=${B19_GID}                 \
    --mount=type=cache,id=apt-cache-${B19_UBUNTU_SERIES}-${TARGETARCH},target=/var/cache/apt,sharing=shared     \
    --mount=type=cache,id=apt-index-${B19_UBUNTU_SERIES}-${TARGETARCH},target=/var/lib/apt/lists,sharing=shared  \
    --mount=type=tmpfs,target=${B19_TEMP_PATH}                                                                  \
    build-stage foundation

# hadolint ignore=DL3066 # B19_UID comes from the root
USER ${B19_UID}

COPY .container/user/app/              /app/
COPY .container/user/benchmark.d/      /benchmark.d/
COPY .container/user/build.d/          /build.d/
COPY .container/user/entrypoint.d/     /entrypoint.d/
COPY .container/user/healthcheck.d/    /healthcheck.d/
COPY .container/user/report.d/         /report.d/
COPY .container/user/shell.d/          /shell.d/
COPY .container/user/tools.d/          /tools.d/
COPY --chown="${B19_UID}:${B19_GID}"   .container/user/test.d/         /test.d/

ARG M6E_VERSION
RUN --mount=type=bind,from=fetch,source=.,target=/fetch                                             \
    --mount=type=cache,target=${B19_DOWNLOAD_PATH},sharing=shared,uid=${B19_UID},gid=${B19_GID}     \
    --mount=type=tmpfs,target=${B19_TEMP_PATH}                                                      \
    build-stage user

# One layer: apt upgrades and the prune hook leave no shadowed copies behind
FROM environment AS final

# hadolint ignore=DL3067 # the pruned assembly is the whole single-layer image
COPY --from=assembled / /

# Per-series value, set after the per-series COPY (AGENTS.md, buildah cache)
ENV B19_UBUNTU_SERIES=${B19_UBUNTU_SERIES}

# hadolint ignore=DL3066 # B19_UID comes from the root
USER ${B19_UID}

WORKDIR ${B19_HOME}

ENV B19_VERBOSITY=warn

ENTRYPOINT      ["/usr/bin/catatonit", "-g", "--", "entrypoint.d"]
HEALTHCHECK --start-period=90s --start-interval=1s --interval=10s --timeout=5s --retries=3 \
            CMD ["healthcheck.d"]
# Don't use CMD ["sleep", "infinity"] here
