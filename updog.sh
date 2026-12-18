#!/usr/bin/env bash
# Host-side wrapper that behaves like a local `updog` install.
# Python and its dependencies stay in the image; directories, SSL material,
# and the published port are taken from the host on every invocation.
set -euo pipefail

export MSYS_NO_PATHCONV=1

resolve_script_dir() {
    # Subshell so resolving a symlink does not change the caller's cwd.
    # The default served directory is that cwd.
    local source="${BASH_SOURCE[0]}"
    local dir
    while [[ -L "$source" ]]; do
        dir="$(cd "$(dirname "$source")" && pwd -L)"
        source="$(readlink "$source")"
        [[ "$source" != /* ]] && source="${dir}/${source}"
    done
    cd "$(dirname "$source")" && pwd -L
}

SCRIPT_DIR="$(resolve_script_dir)"
PROJECT_DIR="$SCRIPT_DIR"
if command -v cygpath >/dev/null 2>&1; then
    PROJECT_DIR="$(cygpath -w "$SCRIPT_DIR")"
fi

IMAGE="updog-docker:latest"

# Defaults match updog/__main__.py.
DIRECTORY=""
BIND="0.0.0.0"
PORT="9090"
SSL_CERT=""
SSL_KEY=""
SHOW_USAGE_ONLY=0
PASS_ARGS=()
prev_flag=""

for arg in "$@"; do
    if [[ -n "$prev_flag" ]]; then
        case "$prev_flag" in
            -d|--directory) DIRECTORY="$arg" ;;
            -b|--bind) BIND="$arg" ;;
            -p|--port) PORT="$arg" ;;
            --ssl-cert) SSL_CERT="$arg" ;;
            --ssl-key) SSL_KEY="$arg" ;;
            *) PASS_ARGS+=("$prev_flag" "$arg") ;;
        esac
        prev_flag=""
        continue
    fi

    case "$arg" in
        -h|--help|--version)
            SHOW_USAGE_ONLY=1
            PASS_ARGS+=("$arg")
            ;;
        --directory=*) DIRECTORY="${arg#--directory=}" ;;
        --bind=*) BIND="${arg#--bind=}" ;;
        --port=*) PORT="${arg#--port=}" ;;
        --ssl-cert=*) SSL_CERT="${arg#--ssl-cert=}" ;;
        --ssl-key=*) SSL_KEY="${arg#--ssl-key=}" ;;
        --password=*) PASS_ARGS+=("$arg") ;;
        --ssl|--cors|--hide-base-path) PASS_ARGS+=("$arg") ;;
        --*=*) PASS_ARGS+=("$arg") ;;
        --*) prev_flag="$arg" ;;
        -d) prev_flag="-d" ;;
        -d*) DIRECTORY="${arg#-d}" ;;
        -b) prev_flag="-b" ;;
        -b*) BIND="${arg#-b}" ;;
        -p) prev_flag="-p" ;;
        -p*) PORT="${arg#-p}" ;;
        *) PASS_ARGS+=("$arg") ;;
    esac
done

if [[ -n "$prev_flag" ]]; then
    PASS_ARGS+=("$prev_flag")
fi

ensure_image() {
    if [[ "${UPDOG_DOCKER_BUILD:-}" == "1" ]] \
        || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
        echo "updog.sh: building ${IMAGE}..." >&2
        docker compose --project-directory "$PROJECT_DIR" build
    fi
}

compose_run() {
    local -a cmd
    cmd=(docker compose --project-directory "$PROJECT_DIR" run --rm)
    if [[ -t 0 && -t 1 ]]; then
        cmd+=(-it)
    else
        cmd+=(-T)
    fi
    # Extra flags (-p, -v, --user) are appended by the caller via "$@".
    if [[ $# -gt 0 ]]; then
        cmd+=("$@")
    fi
    cmd+=(updog updog)
    if [[ ${#PASS_ARGS[@]} -gt 0 ]]; then
        cmd+=("${PASS_ARGS[@]}")
    fi
    exec "${cmd[@]}"
}

if [[ "$SHOW_USAGE_ONLY" -eq 1 ]]; then
    ensure_image
    compose_run
fi

if [[ -z "$BIND" ]]; then
    BIND="0.0.0.0"
fi

if [[ ! "$PORT" =~ ^[0-9]+$ ]] || (( 10#$PORT < 1 || 10#$PORT > 65535 )); then
    echo "updog.sh: invalid port: ${PORT}" >&2
    exit 1
fi

# Logical absolute path (do not resolve the final symlink) so the path updog
# prints, and the path the upload form posts back, match what the user passed.
to_posix() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -u "$1"
    else
        printf '%s\n' "$1"
    fi
}

abs_dir() {
    local input
    input="$(to_posix "$1")"
    if [[ ! -d "$input" ]]; then
        return 1
    fi
    (cd "$input" && pwd -L)
}

abs_file() {
    local input parent base
    input="$(to_posix "$1")"
    if [[ ! -f "$input" ]]; then
        return 1
    fi
    parent="$(cd "$(dirname "$input")" && pwd -L)"
    base="$(basename "$input")"
    printf '%s/%s\n' "$parent" "$base"
}

to_docker_host_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$1"
    else
        printf '%s\n' "$1"
    fi
}

# Mounting the served directory onto one of these container paths would hide
# python, the updog entrypoint, or /tmp. A subdirectory such as /tmp/<job>
# or /var/tmp/<job> does not, so those stay same-path mounts.
shadows_runtime() {
    local target="$1"
    [[ "$target" != / ]] && target="${target%/}"
    case "$target" in
        /tmp/*|/var/tmp/*)
            return 1
            ;;
        /|/usr|/usr/*|/bin|/bin/*|/sbin|/sbin/*|/lib|/lib/*|/lib64|/lib64/*|/etc|/etc/*|/opt|/opt/*|/var|/var/*|/tmp|/root|/root/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*|/boot|/boot/*|/serve|/serve/*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

if [[ -z "$DIRECTORY" ]]; then
    DIRECTORY="."
fi

if ! ABS_DIR="$(abs_dir "$DIRECTORY")"; then
    echo "updog.sh: the specified directory does not exist: ${DIRECTORY}" >&2
    exit 1
fi
if [[ ! -r "$ABS_DIR" ]]; then
    echo "updog.sh: the specified directory is not readable: ${ABS_DIR}" >&2
    exit 1
fi
if [[ ! -w "$ABS_DIR" ]]; then
    echo "updog.sh: warning: ${ABS_DIR} is not writable; uploads will fail" >&2
fi

CONTAINER_DIR="$ABS_DIR"
if shadows_runtime "$ABS_DIR"; then
    # /serve is not used by the image. The UI then shows /serve instead of the
    # host path; every normal project directory keeps its real path.
    CONTAINER_DIR="/serve"
    if [[ "$CONTAINER_DIR" != "$ABS_DIR" ]]; then
        echo "updog.sh: serving ${ABS_DIR} at container path /serve (mounting it in place would hide the image runtime)" >&2
    fi
fi

ABS_CERT=""
ABS_KEY=""
if [[ -n "$SSL_CERT" ]]; then
    if ! ABS_CERT="$(abs_file "$SSL_CERT")"; then
        echo "updog.sh: SSL certificate does not exist: ${SSL_CERT}" >&2
        exit 1
    fi
fi
if [[ -n "$SSL_KEY" ]]; then
    if ! ABS_KEY="$(abs_file "$SSL_KEY")"; then
        echo "updog.sh: SSL key does not exist: ${SSL_KEY}" >&2
        exit 1
    fi
fi

publish_spec() {
    local bind="$1"
    local port="$2"
    case "$bind" in
        0.0.0.0) printf '%s:%s\n' "$port" "$port" ;;
        ::|::0) printf '[::]:%s:%s\n' "$port" "$port" ;;
        *:*) printf '[%s]:%s:%s\n' "$bind" "$port" "$port" ;;
        *) printf '%s:%s:%s\n' "$bind" "$port" "$port" ;;
    esac
}

PUBLISH="$(publish_spec "$BIND" "$PORT")"

MOUNTS=()
add_mount() {
    # $1 host absolute path, $2 container path, $3 optional mode (ro)
    local docker_host mode_suffix=""
    docker_host="$(to_docker_host_path "$1")"
    if [[ -n "${3:-}" ]]; then
        mode_suffix=":${3}"
    fi
    MOUNTS+=("-v" "${docker_host}:${2}${mode_suffix}")
}

add_mount "$ABS_DIR" "$CONTAINER_DIR"
if [[ -n "$ABS_CERT" ]]; then
    add_mount "$ABS_CERT" "$ABS_CERT" ro
fi
if [[ -n "$ABS_KEY" ]]; then
    add_mount "$ABS_KEY" "$ABS_KEY" ro
fi

RUN_USER=()
# On Docker Desktop for Windows, host UIDs do not map cleanly; stay root there.
# Elsewhere, uploads land owned by the invoking user instead of root.
if [[ -z "${UPDOG_DOCKER_ROOT:-}" ]] && ! command -v cygpath >/dev/null 2>&1; then
    RUN_USER=(--user "$(id -u):$(id -g)")
fi

if [[ "$BIND" != "0.0.0.0" ]]; then
    echo "updog.sh: publishing ${BIND}:${PORT} on the host (updog listens on 0.0.0.0:${PORT} inside the container)" >&2
fi

# Rebuild the flags updog must see *inside* the container. --password, --ssl,
# --cors, and --hide-base-path are already in PASS_ARGS.
INNER=(-d "$CONTAINER_DIR" -b 0.0.0.0 -p "$PORT")
if [[ -n "$ABS_CERT" ]]; then
    INNER+=(--ssl-cert "$ABS_CERT")
fi
if [[ -n "$ABS_KEY" ]]; then
    INNER+=(--ssl-key "$ABS_KEY")
fi
if [[ ${#PASS_ARGS[@]} -gt 0 ]]; then
    PASS_ARGS=("${INNER[@]}" "${PASS_ARGS[@]}")
else
    PASS_ARGS=("${INNER[@]}")
fi

ensure_image

RUN_FLAGS=()
RUN_FLAGS+=(-p "$PUBLISH")
if [[ ${#MOUNTS[@]} -gt 0 ]]; then
    RUN_FLAGS+=("${MOUNTS[@]}")
fi
if [[ ${#RUN_USER[@]} -gt 0 ]]; then
    RUN_FLAGS+=("${RUN_USER[@]}")
fi

compose_run "${RUN_FLAGS[@]}"
