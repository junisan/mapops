#!/usr/bin/env bash
#
# mapops.sh — MapOps operations: map download, imports and services.
#
#   ./mapops.sh fetch [--ors] <region...>  Download Geofabrik extracts
#                                   (verifying .md5) and combine them into
#                                   maps/map.osm.pbf (or maps/ors.osm.pbf with --ors)
#   ./mapops.sh import [-y]         Reimport according to the mode (see
#                                   MAPOPS_MODE): Nominatim -> Photon and/or
#                                   ORS graphs. Maintenance window: current
#                                   data is wiped and reimported from maps/
#   ./mapops.sh import --ors-only [-y]  Rebuild only the ORS graphs; Nominatim
#                                   and Photon keep running, untouched
#   ./mapops.sh update [-y] [region...]  fetch + import. Without regions it
#                                   reuses the manifests of the last fetch
#   ./mapops.sh up                  Start the mode's services
#   ./mapops.sh down                Stop the three services and remove their
#                                   containers; the data stays
#   ./mapops.sh status              Inspect services, data and operations
#   ./mapops.sh warm                Load the geocoding data into memory, so that
#                                   the first queries are fast. Runs by itself
#                                   after an import or a restore
#   ./mapops.sh pack [dir]          Package the mode's data into exports/…
#                                   (services stop briefly) as a bundle
#                                   ready to move to another node. dir must
#                                   be new or empty
#   ./mapops.sh restore <dir> [-y]  Restore a bundle on this node (replaces
#                                   current data). Builder node (B) imports
#                                   -> pack -> rsync -> restore on the
#                                   serving node (A): A's downtime shrinks
#                                   to the restore time
#
# Installation mode — MAPOPS_MODE in .env (or as an environment variable,
# which always wins over .env):
#   full       Nominatim + Photon + ORS (default)
#   geocoding  Nominatim + Photon, no ORS
#   photon     Photon only: Nominatim is used for the import and its data
#              is destroyed afterwards
#   ors        ORS only, no geocoding
#
# Other variables (environment or .env):
#   NOMINATIM_PORT, PHOTON_PORT, ORS_PORT  Host ports (17070, 17071, 17072)
#   PHOTON_UID, PHOTON_GID          User that runs Photon (1000:1000)
#   MAPOPS_BUILD=1                  Build the Photon image instead of pulling it
#   MAPOPS_SKIP_DISK_CHECK=1        Skip the free space estimates
#   MAPOPS_ORS_TIMEOUT              Seconds to wait for the ORS graphs (172800)
#   MAPOPS_READY_TIMEOUT            Seconds to wait for a service to be healthy
#                                   after an import or restore (1800)
#   MAPOPS_ALLOW_IMAGE_MISMATCH=1   Restore a bundle made with other versions
#   MAPOPS_WARM_LIMIT_MB            Memory that warm may fill (3/4 of what is
#                                   available); 0 disables it
#   MAPOPS_METRICS_DIR              Write mapops.prom there, for the textfile
#                                   collector of the Prometheus node_exporter
#
# Regions are Geofabrik paths (country or sub-region where available):
#   europe/spain  europe/spain/madrid  europe/spain/andalucia  africa/canary-islands
# and can be combined freely. Available aliases:
#   spain-full  = europe/spain africa/canary-islands
# IMPORTANT: combined extracts must be downloaded the same day (they overlap
# at borders); fetch downloads all of them in a single run.
#
# Rough cost: combining large countries (e.g. Spain+France) produces a
# 150-200GB Nominatim database and roughly a one-day import.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAPS_DIR="$REPO_DIR/maps"
# Lock and state of the running operation. Older versions used an empty
# directory with this name as the lock itself; now what locks is a file inside
STATE_DIR="$REPO_DIR/.mapops-import.lock"
# Pinned by multi-arch digest: both run as root over the data
OSMIUM_IMAGE="iboates/osmium:1.19.0@sha256:b051860d7c60841f9cea53a7a2dc61340f042900f0632d5ab9aca78641e16089"
HELPER_IMAGE="alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2"
HELPER_NAME="mapops-helper"
GEOFABRIK="https://download.geofabrik.de"

# A reader that goes away (| head, a lost terminal) must not cut an operation or
# its cleanup short
trap '' PIPE
log() { printf '\n[mapops] %s\n' "$*" || true; }
die() { printf '\n[mapops] ERROR: %s\n' "$*" >&2 || true; exit 1; }

# The decimal number $1, or failure. Everything that comes from a container, a
# file or the network goes through here before any arithmetic: inside $(( ))
# bash would run a value such as a[$(command)]
num() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 15 ] || return 1
    echo "$((10#$1))"
}

# Text of others, without the control characters that could fool a terminal
printable() { LC_ALL=C tr -cd '\11\12\40-\176'; }

# --- Configuration -----------------------------------------------------------

# Value of variable $2 in the env file $1 (empty when missing). The file is
# read, never executed: a line such as UID=1000 would abort bash
env_value() {
    sed -n -e 's/^[[:space:]]*//' -e 's/^export[[:space:]]\{1,\}//' \
        -e "s/^$2[[:space:]]*=[[:space:]]*//p" "$1" | tail -n 1 | tr -d '\r' \
        | sed -e 's/^"\([^"]*\)".*$/\1/' -e t -e "s/^'\([^']*\)'.*\$/\1/" -e t \
              -e 's/^#.*$//' -e 's/[[:space:]]\{1,\}#.*$//' -e 's/[[:space:]]*$//'
}

# Exported, so that docker compose sees the same values as this script
load_env() {
    local name value
    [ -f "$REPO_DIR/.env" ] || return 0
    for name in MAPOPS_MODE MAPOPS_BUILD MAPOPS_SKIP_DISK_CHECK MAPOPS_ORS_TIMEOUT \
        MAPOPS_READY_TIMEOUT MAPOPS_ALLOW_IMAGE_MISMATCH MAPOPS_METRICS_DIR MAPOPS_WARM_LIMIT_MB \
        NOMINATIM_PORT PHOTON_PORT ORS_PORT PHOTON_UID PHOTON_GID; do
        [ -z "${!name+set}" ] || continue
        value="$(env_value "$REPO_DIR/.env" "$name")"
        # PHOTON_UID/PHOTON_GID used to be called UID/GID
        case "$name" in
            PHOTON_UID|PHOTON_GID) [ -n "$value" ] || value="$(env_value "$REPO_DIR/.env" "${name#PHOTON_}")" ;;
        esac
        [ -z "$value" ] || export "$name=$value"
    done
}
load_env

# These would change which files, or which other containers, the compose
# commands below work on
unset COMPOSE_FILE COMPOSE_ENV_FILES COMPOSE_DISABLE_ENV_FILE COMPOSE_REMOVE_ORPHANS

MODE="${MAPOPS_MODE:-full}"
ORS_HEALTH_URL="http://127.0.0.1:${ORS_PORT:-17072}/ors/v2/health"
ORS_TIMEOUT="$(num "${MAPOPS_ORS_TIMEOUT:-172800}")" || die "MAPOPS_ORS_TIMEOUT must be whole seconds"
READY_TIMEOUT="$(num "${MAPOPS_READY_TIMEOUT:-1800}")" || die "MAPOPS_READY_TIMEOUT must be whole seconds"
WARM_LIMIT_MB=""
if [ -n "${MAPOPS_WARM_LIMIT_MB:-}" ]; then
    WARM_LIMIT_MB="$(num "$MAPOPS_WARM_LIMIT_MB")" || die "MAPOPS_WARM_LIMIT_MB must be a whole number"
fi

case "$MODE" in
    full|geocoding|photon|ors) ;;
    *) die "invalid MAPOPS_MODE: $MODE (use full|geocoding|photon|ors)" ;;
esac

# Which components take part in the current mode
wants_ors()             { [ "$MODE" = full ] || [ "$MODE" = ors ]; }
wants_photon()          { [ "$MODE" != ors ]; }
wants_nominatim_serve() { [ "$MODE" = full ] || [ "$MODE" = geocoding ]; }

mode_services() {
    local s=()
    wants_nominatim_serve && s+=(nominatim)
    wants_photon && s+=(photon)
    wants_ors && s+=(ors)
    echo "${s[@]}"
}

# The mode's components as "service:inner-path:tar-name" triplets
mode_components() {
    wants_nominatim_serve && echo "nominatim:/var/lib/postgresql/16/main:nominatim-data"
    wants_photon && echo "photon:/photon:photon-data"
    wants_ors && echo "ors:/home/ors/graphs:ors-graphs"
    true
}

# --- Docker helpers ----------------------------------------------------------

# Bash only handles a signal once the foreground command ends, which can take
# hours: long commands run in the background so that on_signal can stop them
CHILD=""
run() {
    local rc=0
    "$@" &
    CHILD=$!
    wait "$CHILD" || rc=$?
    CHILD=""
    return "$rc"
}

# With explicit -f compose does not auto-load overrides: add them by hand
compose() {
    local files=(-f "$REPO_DIR/docker-compose.yml")
    [ -f "$REPO_DIR/docker-compose.override.yml" ] && files+=(-f "$REPO_DIR/docker-compose.override.yml")
    docker compose "${files[@]}" "$@"
}
compose_import() {
    local files=(-f "$REPO_DIR/importer/docker-compose.yml")
    [ -f "$REPO_DIR/importer/docker-compose.override.yml" ] && files+=(-f "$REPO_DIR/importer/docker-compose.override.yml")
    # Its project directory is importer/, so it would not find the main .env
    [ -f "$REPO_DIR/.env" ] && files+=(--env-file "$REPO_DIR/.env")
    # -p: a COMPOSE_PROJECT_NAME meant for production would put both in the same
    # project, and "down" would take production with it. Through run because its
    # "up" is the only compose command that lasts hours
    run docker compose -p mapops-import "${files[@]}" "$@"
}

# Container for file operations: the data belongs to container users. The fixed
# name guarantees that there is never more than one working on the data
helper() {
    run docker run --rm --name "$HELPER_NAME" --network none "$@"
}

ensure_network() {
    docker network inspect mapops >/dev/null 2>&1 \
        || docker network create --attachable mapops >/dev/null
}

container_id() { docker ps -aq -f "name=^$1\$"; }

# Field $3 (image, user) of service $2 in the resolved configuration of $1
# (compose or compose_import)
service_value() {
    "$1" config | awk -v svc="$2:" -v key="$3:" '
        /^[^ ]/     { section = $1 }
        /^  [^ ]/   { current = $1 }
        section == "services:" && current == svc && /^    [^ ]/ && $1 == key {
            value = $2; gsub(/["\047]/, "", value)
        }
        END { print value }'
}

# Where service $2 of $1 really keeps the path $3: a host directory or a volume
# name. An override can move it out of this directory, and wiping the wrong
# place would be useless at best
data_source() {
    local found
    found="$("$1" config | awk -v svc="$2:" -v path="$3" '
        function rest(line) { sub(/^[^:]*: */, "", line); gsub(/^["\047]|["\047]$/, "", line); return line }
        /^[^ ]/     { section = $1 }
        /^  [^ ]/   { current = $1 }
        section == "services:" && current == svc {
            if ($0 ~ /^ +- type: /) source = ""
            else if ($1 == "source:") { source = rest($0); line = NR }
            # A long path with spaces is folded into several lines: unsupported
            else if ($1 == "target:" && rest($0) == path && line == NR - 1) found = source
        }
        section == "volumes:" && /^    name:/ { name[current] = rest($0) }
        END { if ((found ":") in name) found = name[found ":"]; print found }')"
    [ -n "$found" ] || die "cannot tell where $2 keeps $3: check the volumes in your compose override, and avoid paths with spaces"
    printf '%s\n' "$found"
}

# Pull only what is missing: nothing should be downloaded in the middle of a
# maintenance window, and a node with every image keeps working offline
ensure_image() {
    docker image inspect "$1" >/dev/null 2>&1 && return 0
    log "Pulling $1"
    run docker pull "$1" || die "could not pull $1; nothing has been changed"
}
ensure_photon_image() {
    if [ "${MAPOPS_BUILD:-0}" != 1 ]; then
        docker image inspect "$1" >/dev/null 2>&1 && return 0
        log "Pulling $1"
        run docker pull "$1" && return 0
        log "Could not pull $1: building it here from importer/ instead"
    fi
    run docker build -t "$1" "$REPO_DIR/importer" || die "could not build $1; nothing has been changed"
}
# What production service $1 needs to start
ensure_service_image() {
    local image
    image="$(service_value compose "$1" image)"
    if [ "$1" = photon ]; then ensure_photon_image "$image"; else ensure_image "$image"; fi
}

# "restart: always" revives even stopped containers when docker starts, so the
# only way to keep a service down across a reboot is to remove its container
remove_services() {
    local s
    remember_ors_version
    compose rm -sf "$@" || die "could not stop: $*"
    for s in "$@"; do
        [ -z "$(container_id "$s")" ] \
            || die "a container named $s is still there and is not managed from this directory; remove it (docker rm -f $s) and retry"
    done
}

# Leftovers of a killed import would keep writing into the data directories
remove_importers() {
    local s
    for s in photon-importer nominatim-importer; do
        [ -z "$(container_id "$s")" ] || docker rm -f "$s" >/dev/null || die "could not remove $s"
    done
}

# --- Lock, state and exit ----------------------------------------------------

# Locks file descriptor 9. The docker commands inherit it, so even if this
# script is killed the lock stays until the last of them ends, and a reboot
# always releases it. macOS has no flock command, but its perl can do the same
lock_fd() {
    if command -v flock >/dev/null 2>&1; then
        flock -n 9
    elif command -v perl >/dev/null 2>&1; then
        perl -e 'open(my $f, ">&=", 9) or exit 1; exit(flock($f, 6) ? 0 : 1)'
    else
        die "flock (util-linux) or perl is needed to lock"
    fi
}

OPERATION=""
PACK_STOPPED=0
ORS_REBUILDING=0
TMP_DIR=""
CANCELLED=0

acquire_lock() {
    if [ -d "$STATE_DIR" ] && [ ! -e "$STATE_DIR/lock" ]; then
        log "Found the lock of an older version: if that run was killed, check that the services have complete data"
    fi
    mkdir -p "$STATE_DIR" || die "cannot create $STATE_DIR"
    touch "$STATE_DIR/lock" 2>/dev/null \
        || die "cannot write in $STATE_DIR: use the same user (or sudo) as in previous runs, and check that the disk is not full"
    exec 9>"$STATE_DIR/lock"
    lock_fd || die "another operation is in progress: $(cat "$STATE_DIR/running" 2>/dev/null || echo unknown)"

    if [ -f "$STATE_DIR/running" ]; then
        log "WARNING: the previous operation did not finish ($(cat "$STATE_DIR/running")). Services may be stopped: check ./mapops.sh status"
        write_metrics "$(awk '{print $1}' "$STATE_DIR/running")" 0 0
    fi
    docker rm "$HELPER_NAME" >/dev/null 2>&1 || true
    if [ -n "$(docker ps -q -f "name=^$HELPER_NAME\$" 2>/dev/null || true)" ]; then
        die "a container of an interrupted operation is still working; wait for it, or stop it with: docker rm -f $HELPER_NAME"
    fi

    OPERATION="$1"
    trap on_exit EXIT
    trap 'on_signal 130' INT
    trap 'on_signal 143' TERM
    trap 'on_signal 129' HUP
    echo "$1 since $(date -u +%Y-%m-%dT%H:%M:%SZ), pid $$" > "$STATE_DIR/running" \
        || die "cannot write in $STATE_DIR: is the disk full?"
    write_metrics "$1" 1
}

# The containers of an operation can outlive the docker command that started
# them (tar, for one, is PID 1 in its own and ignores the signals docker
# forwards). The importers are only killed, to keep their logs
kill_workers() {
    docker kill "$HELPER_NAME" >/dev/null 2>&1 || true
    case "$OPERATION" in
        import|update) docker kill photon-importer nominatim-importer >/dev/null 2>&1 || true ;;
    esac
}

on_signal() {
    trap '' INT TERM HUP
    log "Interrupted: stopping the command in progress"
    kill_workers
    if [ -n "$CHILD" ]; then
        kill -TERM "$CHILD" 2>/dev/null || true
        wait "$CHILD" 2>/dev/null || true
    fi
    exit "$1"
}

on_exit() {
    local rc=$?
    trap '' INT TERM HUP
    set +e
    [ "$rc" -eq 0 ] || kill_workers
    if [ "$ORS_REBUILDING" -eq 1 ]; then
        # This container would rebuild from scratch on every start
        docker stop ors >/dev/null 2>&1
        log "ORS is stopped with incomplete graphs (see: docker logs ors). Once fixed, run: ./mapops.sh import --ors-only"
    fi
    if [ "$PACK_STOPPED" -eq 1 ]; then
        log "Restarting services"
        start_services || log "ERROR: the services did not start; run ./mapops.sh up"
    fi
    if [ -n "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
        [ "$OPERATION" != pack ] || rm -f "$STATE_DIR/partial"
    fi
    # Answering "no" is neither a success nor a failure
    local ok=0
    [ "$rc" -ne 0 ] || ok=1
    [ "$CANCELLED" -eq 0 ] || ok=""
    write_metrics "$OPERATION" 0 "$ok"
    rm -f "$STATE_DIR/running"
    exit "$rc"
}

# A service is marked while its data is being replaced. The mark survives
# crashes and reboots, and keeps half-written data from being started or packed
mark_incomplete() {
    echo "$2" > "$STATE_DIR/incomplete-$1" || die "cannot write in $STATE_DIR: is the disk full?"
}
clear_incomplete() { rm -f "$STATE_DIR/incomplete-$1"; }

# ORS deletes the graphs of any other version as soon as it starts. The version
# that made them is that of the container using them or, without a container,
# the one saved here when it was removed
container_ors_version() {
    local image
    image="$(docker inspect -f '{{.Config.Image}}' ors 2>/dev/null)" || return 1
    data_version ors-graphs "$image"
}
save_ors_version() { echo "$1" > "$STATE_DIR/version-ors" || die "cannot write in $STATE_DIR: is the disk full?"; }
remember_ors_version() {
    local version
    if version="$(container_ors_version)"; then save_ors_version "$version"; fi
}
configured_ors_version() { data_version ors-graphs "$(service_value compose ors image)"; }

# Without its configuration ORS does not use the graphs, it deletes them
ors_config_problem() {
    [ -f "$REPO_DIR/ors/config/ors-config.yml" ] || compose config | grep ' ORS_CONFIG_LOCATION: ' >/dev/null \
        || echo "ors/config/ors-config.yml does not exist"
}

# Why ORS must not be started with the graphs it has (empty if it can). When in
# doubt it must not: starting it could delete them
ors_problem() {
    local made ours src found=unknown problem
    problem="$(ors_config_problem)"
    [ -z "$problem" ] || { echo "$problem"; return 0; }
    [ "${MAPOPS_ALLOW_IMAGE_MISMATCH:-0}" != 1 ] || return 0
    ours="$(configured_ors_version)"
    made="$(container_ors_version)" || made="$(cat "$STATE_DIR/version-ors" 2>/dev/null || true)"
    if [ -n "$made" ]; then
        [ "$made" = "$ours" ] \
            || echo "graphs of version $made, which ORS $ours may not be able to read, and would then delete"
        return 0
    fi
    # Nothing to lose in a new installation: ORS builds its first graphs
    if src="$(data_source compose ors /home/ors/graphs)"; then found="$(first_file "$src")" || found=unknown; fi
    [ -z "$found" ] \
        || echo "graphs of an unknown version, and ORS $ours would delete them if it is not theirs. If you are sure that it is, run once: MAPOPS_ALLOW_IMAGE_MISMATCH=1 ./mapops.sh up"
}

# Why the data of service $1 cannot be used (empty if it can)
data_problem() {
    if [ -f "$STATE_DIR/incomplete-$1" ]; then
        cat "$STATE_DIR/incomplete-$1"
    elif [ "$1" = ors ]; then
        ors_problem
    fi
}
incomplete_services() {
    local s problem
    for s in $(mode_services); do
        problem="$(data_problem "$s")"
        [ -z "$problem" ] || echo "$s ($problem)"
    done
}

# Metrics for the textfile collector: operation, running (1|0) and, when it
# ends, success (1|0). The previous file provides the history of the others.
# Never fatal: monitoring must not break an operation
write_metrics() {
    local file="${MAPOPS_METRICS_DIR:-}/mapops.prom" tmp="" old=""
    [ -n "${MAPOPS_METRICS_DIR:-}" ] || return 0
    # The maps of the whole installation, also during an ORS-only import
    local MODE="${MAPOPS_MODE:-full}"
    case "$1" in import|update|fetch|pack|restore) ;; *) return 0 ;; esac
    # Whoever can write in the directory could swap the files while root writes
    if [ -z "$(find "$MAPOPS_METRICS_DIR/" -maxdepth 0 -user "$(id -u)" ! -perm -020 ! -perm -002 2>/dev/null)" ]; then
        log "WARNING: could not write metrics: $MAPOPS_METRICS_DIR must exist, belong to the user that runs this ($(id -un)) and not be writable by group or others"
        return 0
    fi
    # A link planted there could point at any file: drop it, never follow it
    if [ -L "$file" ]; then rm -f "$file" 2>/dev/null || true; fi
    if [ -f "$file" ]; then old="$(cat "$file" 2>/dev/null || true)"; fi
    if [ ! -d "$file" ] && tmp="$(mktemp "$MAPOPS_METRICS_DIR/.mapops.XXXXXX" 2>/dev/null)" \
        && printf '%s\n' "$old" | awk -v op="$1" -v running="$2" -v ok="${3:-}" -v now="$(date +%s)" \
            -v map="$(wants_photon && imported map)" \
            -v ors="$(wants_ors && imported ors)" '
            function head(name, help) { printf "# HELP %s %s\n# TYPE %s gauge\n", name, help, name }
            /^mapops_last_operation_success\{/         { success[$1] = $2 }
            /^mapops_last_success_timestamp_seconds\{/ { when[$1] = $2 }
            /^mapops_last_failure_timestamp_seconds\{/ { failed[$1] = $2 }
            /^mapops_operation_start_timestamp_seconds / { start = $2 }
            END {
                label = "{operation=\"" op "\"}"
                if (running == 1 || start == "") start = now
                if (ok != "") success["mapops_last_operation_success" label] = ok
                if (ok == 1) when["mapops_last_success_timestamp_seconds" label] = now
                if (ok != "" && ok == 0) failed["mapops_last_failure_timestamp_seconds" label] = now
                head("mapops_operation_in_progress", "1 while a mapops.sh operation runs")
                print "mapops_operation_in_progress" label, running
                head("mapops_operation_start_timestamp_seconds", "Start of the last operation")
                print "mapops_operation_start_timestamp_seconds", start
                head("mapops_last_operation_success", "Result of the last finished run")
                for (s in success) print s, success[s]
                head("mapops_last_success_timestamp_seconds", "End of the last successful run")
                for (s in when) print s, when[s]
                head("mapops_last_failure_timestamp_seconds", "End of the last failed run")
                for (s in failed) print s, failed[s]
                head("mapops_map_timestamp_seconds", "Date of the imported map (map: geocoding, ors: routing)")
                if (map != "") print "mapops_map_timestamp_seconds{map=\"map\"}", map
                if (ors != "") print "mapops_map_timestamp_seconds{map=\"ors\"}", ors
            }' > "$tmp" \
        && chmod 0644 "$tmp" && mv -f "$tmp" "$file" 2>/dev/null; then
        return 0
    fi
    [ -z "$tmp" ] || rm -f "$tmp"
    log "WARNING: could not write metrics to $file"
}

confirm() {
    local answer=""
    CANCELLED=1 # also when a signal ends the question
    read -r -p "$1 [y/N] " answer || true
    case "$answer" in
        [yY]|[yY][eE][sS]) CANCELLED=0 ;;
        *) die "operation cancelled" ;;
    esac
}

# --- Disk space --------------------------------------------------------------

gb() { echo "$(($1 / 1048576))GB"; }
file_kb() { echo "$(($(wc -c < "$1") / 1024 + 1))"; }

# "free used device" in KB of a data directory or volume. Measured from a
# container because the host user may not be able to read it
measure() {
    docker run --rm --network none -v "$1:/d:ro" "$HELPER_IMAGE" sh -c \
        'df -Pk /d | awk "NR==2{printf \"%s \", \$4}"; du -sk /d | awk "{printf \"%s \", \$1}"; df -Pk /d | awk "NR==2{print \$1}"' </dev/null
}

# Name of any file in a data directory or volume; nothing if there is no data
first_file() {
    docker run --rm --network none -v "$1:/d:ro" "$HELPER_IMAGE" sh -c \
        'find /d -type f ! -name .gitkeep | head -n 1' </dev/null
}

# Reads "needed-KB source" lines. The data already there is about to be wiped,
# so it counts as free; components on the same device share its space
check_space() {
    [ "${MAPOPS_SKIP_DISK_CHECK:-0}" = "1" ] && return 0
    local need src facts free used device all="" short
    while read -r need src; do
        facts="$(measure "$src")" || die "could not measure the space of $src"
        read -r free used device <<< "$facts"
        if ! free="$(num "$free")" || ! used="$(num "$used")"; then die "could not measure the space of $src"; fi
        all="$all$need $free $used $device"$'\n'
    done
    short="$(printf '%s' "$all" | awk '
        { need[$4] += $1; free[$4] = $2; used[$4] += $3 }
        END { for (d in need) if (free[d] + used[d] < need[d]) { printf "%.0f %.0f\n", free[d] + used[d], need[d]; exit } }')"
    [ -z "$short" ] || no_space "${short% *}" "${short#* }"
    log "Disk space OK"
}

no_space() {
    die "not enough disk: $(gb "$1") available, ~$(gb "$2") estimated; nothing has been changed. Set MAPOPS_SKIP_DISK_CHECK=1 to force"
}

# The same for a plain directory ($1) of the host that needs $2 KB
check_dir_space() {
    [ "${MAPOPS_SKIP_DISK_CHECK:-0}" = "1" ] && return 0
    local free
    free="$(num "$(df -Pk "$1" | awk 'NR==2{print $4}')")" || die "could not measure the space of $1"
    [ "$free" -ge "$2" ] || no_space "$free" "$2"
}

# --- fetch -------------------------------------------------------------------

# Expand region aliases into Geofabrik paths
expand_regions() {
    local expanded=()
    for r in "$@"; do
        case "$r" in
            spain-full) expanded+=("europe/spain" "africa/canary-islands") ;;
            *)          expanded+=("$r") ;;
        esac
    done
    printf '%s\n' "${expanded[@]}"
}

md5_of() {
    if command -v md5sum >/dev/null 2>&1; then
        md5sum "$1" | awk '{print $1}'
    else
        md5 -q "$1"
    fi
}

# Redirects included: never leave https, and give up on stalled transfers
download() {
    run curl -fL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 30 \
        --speed-limit 1000 --speed-time 120 "$@"
}

cmd_fetch() {
    local target=map manifest_file=manifest.txt
    if [ "${1:-}" = "--ors" ]; then
        target=ors; manifest_file="manifest-ors.txt"; shift
    fi
    [ "$#" -ge 1 ] || die "fetch needs at least one region (e.g. europe/spain, europe/spain/madrid or the spain-full alias)"
    local regions=() region
    while IFS= read -r r; do regions+=("$r"); done < <(expand_regions "$@")
    for region in "${regions[@]}"; do
        [[ "$region" =~ ^[a-z0-9][a-z0-9_-]*(/[a-z0-9][a-z0-9_-]*)*$ ]] \
            || die "invalid region: '$region' (expected a Geofabrik path such as europe/spain)"
    done
    [ "${#regions[@]}" -eq 1 ] || ensure_image "$OSMIUM_IMAGE"

    # Removed first in case it is a link: nothing may be written through it
    local src="$MAPS_DIR/src"
    rm -rf "$src"
    mkdir -p "$src"
    TMP_DIR="$src"

    # The merge needs room for the extracts and for the result
    local total=0 size
    for region in "${regions[@]}"; do
        size="$(curl -fsSLI --proto '=https' --proto-redir '=https' --max-time 60 "$GEOFABRIK/${region}-latest.osm.pbf" \
            | tr -d '\r' | awk 'tolower($1) == "content-length:" {n = $2} END {print n}')" \
            || die "region not available: $GEOFABRIK/${region}-latest.osm.pbf"
        size="$(num "$size")" || size=0 # not announced: go on without the estimate
        total=$((total + size / 1024))
    done
    [ "${#regions[@]}" -eq 1 ] || total=$((total * 2))
    check_dir_space "$MAPS_DIR" "$total"

    local files=()
    local manifest_lines=()
    local fetch_date
    fetch_date="$(date -u +%Y-%m-%d)"

    for region in "${regions[@]}"; do
        local name url file
        name="$(echo "$region" | tr '/' '_')"
        url="$GEOFABRIK/${region}-latest.osm.pbf"
        file="$src/${name}-latest.osm.pbf"

        log "Downloading $url"
        download -o "$file" "$url" || die "could not download $url"
        download -sS -o "$file.md5" "$url.md5" || die "could not download $url.md5"

        local expected actual
        expected="$(awk 'NR==1{print $1}' "$file.md5")"
        actual="$(md5_of "$file")"
        [ -n "$actual" ] && [ "$expected" = "$actual" ] || die "md5 mismatch for $region (expected $expected, got $actual)"
        log "md5 OK for $region ($actual)"

        files+=("$file")
        manifest_lines+=("$region $actual")
    done

    local result="${files[0]}"
    if [ "${#files[@]}" -gt 1 ]; then
        log "Merging ${#files[@]} extracts with osmium"
        local args=()
        for f in "${files[@]}"; do
            args+=("/src/$(basename "$f")")
        done
        result="$src/merged.osm.pbf"
        helper -u "$(id -u):$(id -g)" -v "$src:/src" \
            --entrypoint osmium "$OSMIUM_IMAGE" \
            merge "${args[@]}" -o /src/merged.osm.pbf --overwrite \
            || die "osmium merge failed"
        [ -s "$result" ] || die "osmium merge produced no map"
    fi

    {
        echo "date: $fetch_date"
        echo "regions:"
        for line in "${manifest_lines[@]}"; do echo "  $line"; done
    } > "$src/$manifest_file"

    # Same filesystem: the renames are atomic, and replace links instead of
    # writing through them
    replace_file "$result" "$MAPS_DIR/${target}.osm.pbf"
    replace_file "$src/$manifest_file" "$MAPS_DIR/$manifest_file"

    rm -rf "$src"
    TMP_DIR=""
    log "Done: maps/${target}.osm.pbf ($(du -h "$MAPS_DIR/${target}.osm.pbf" | awk '{print $1}')). Manifest at maps/$manifest_file"
}

replace_file() {
    [ ! -d "$2" ] || die "$2 is a directory"
    mv -f "$1" "$2"
}

# --- import ------------------------------------------------------------------

confirm_import() {
    local affected=""
    if wants_photon; then
        affected="   - The current Nominatim and Photon data is WIPED
   - nominatim and photon stay down for the whole import
     (hours or days depending on the map size)"
        wants_nominatim_serve || affected="$affected
   - Photon mode: the Nominatim data is destroyed again after the import"
    fi
    if wants_ors; then
        affected="$affected
   - The ORS graphs are WIPED and rebuilt; ors stays down meanwhile"
    fi
    cat <<EOT

  WARNING [mode: $MODE]: the import is destructive and runs as a maintenance window:
$affected

EOT
    confirm "Continue?"
}

# Shell code that empties /d and fails if it cannot. Only nominatim-data loses
# its .gitkeep too: Postgres initdb refuses to initialise a non-empty directory
wipe_script() {
    local keep=.gitkeep
    [ "$1" != nominatim-data ] || keep=""
    local entries="find /d -mindepth 1 -maxdepth 1 ! -name '$keep'"
    echo "$entries -exec rm -rf {} + && [ -z \"\$($entries)\" ]"
}

# $1 = component, $2 = its data
wipe_data() {
    log "Wiping $1 ($2)"
    helper -v "$2:/d" "$HELPER_IMAGE" sh -c "$(wipe_script "$1")" || die "could not wipe $1"
}

# A bind source that docker had to create would belong to root
ensure_source() {
    case "$1" in /*) mkdir -p "$1" ;; esac
}

# $1 = service, $2 = its data, $3 = the user it runs as (empty: root)
check_writable() {
    [ -n "$3" ] || return 0
    helper --user "$3" -v "$2:/d" "$HELPER_IMAGE" test -w /d \
        || case "$2" in
            /*) die "$1 runs as $3 and cannot write to $2; nothing has been changed. Fix it with: sudo chown -R $3 '$2'" ;;
            *)  die "$1 runs as $3 and cannot write to the docker volume $2; nothing has been changed. Change the owner of its files" ;;
        esac
}

# Never print the values: they are credentials
check_vars_env() {
    local file="$REPO_DIR/importer/vars.env" name value password=""
    [ -f "$file" ] || die "importer/vars.env does not exist; copy it from importer/vars.env.example"
    for name in NOMINATIM_PASSWORD DB_PASSWORD PHOTON_LANGUAGES; do
        value="$(env_value "$file" "$name")"
        [ -n "$value" ] || die "$name is missing or empty in importer/vars.env (see importer/vars.env.example)"
        [ "$value" != CHANGE_ME ] || die "$name still has the example value in importer/vars.env; set your own password"
        case "$name" in
            NOMINATIM_PASSWORD) password="$value" ;;
            DB_PASSWORD) [ "$value" = "$password" ] || die "DB_PASSWORD and NOMINATIM_PASSWORD differ in importer/vars.env" ;;
        esac
    done
}

# Map that ORS builds from: its own one only if the configuration names it
ors_map() {
    if grep -Eq '^[^#]*ors\.osm\.pbf' "$REPO_DIR/ors/config/ors-config.yml"; then
        echo "$MAPS_DIR/ors.osm.pbf"
    else
        echo "$MAPS_DIR/map.osm.pbf"
    fi
}

# Reading it whole takes minutes; finding out in the middle of the import that
# it is truncated costs the service
check_map() {
    [ -s "$1" ] || die "maps/${1##*/} does not exist or is empty; run first: ./mapops.sh fetch"
    log "Checking maps/${1##*/}"
    helper -v "$MAPS_DIR:/maps:ro" --entrypoint osmium "$OSMIUM_IMAGE" \
        fileinfo -e "/maps/${1##*/}" >/dev/null \
        || die "maps/${1##*/} is damaged or incomplete; nothing has been changed. Download it again"
}

ors_ready() {
    [[ "$(curl -fsS --noproxy '*' --max-time 10 "$ORS_HEALTH_URL" 2>/dev/null)" = *'"status"'*'"ready"'* ]]
}

# $1 = service, $2 = seconds. Fails when it stops, restarts repeatedly or
# does not become ready in time
wait_ready() {
    local start=$SECONDS facts state restarts health
    while true; do
        facts="$(docker inspect -f '{{.State.Status}} {{.RestartCount}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$1" 2>/dev/null || echo "missing 0 none")"
        read -r state restarts health <<< "$facts"
        case "$state" in
            missing|exited|dead) log "ERROR: $1 is not running ($state); check 'docker logs $1'"; return 1 ;;
        esac
        restarts="$(num "$restarts")" || restarts=0
        if [ "$restarts" -ge 3 ]; then
            log "ERROR: $1 keeps crashing ($restarts restarts); check 'docker logs $1'"; return 1
        fi
        if [ "$1" = ors ]; then
            if ors_ready; then return 0; fi
        elif [ "$state" = running ]; then
            case "$health" in healthy|none) return 0 ;; esac
        fi
        if [ $((SECONDS - start)) -ge "$2" ]; then
            log "ERROR: $1 is not ready after $2 seconds; check 'docker logs $1'"; return 1
        fi
        run sleep 10
    done
}

wait_services() {
    local s failed=""
    for s in "$@"; do
        log "Waiting for $s to be ready"
        wait_ready "$s" "$READY_TIMEOUT" || failed="$failed $s"
    done
    [ -z "$failed" ] || die "the data is in place, but these services are not working:$failed"
}

NOMINATIM_SRC=""
PHOTON_SRC=""

# Everything that can go wrong before touching the services or their data
prepare_import() {
    local map="$MAPS_DIR/map.osm.pbf" ors_pbf="" ors_src="" user needs=""
    ensure_image "$HELPER_IMAGE"
    ensure_image "$OSMIUM_IMAGE"

    if wants_photon; then
        check_vars_env
        check_map "$map"
        ensure_image "$(service_value compose_import nominatim-importer image)"
        ensure_photon_image "$(service_value compose_import photon-importer image)"

        NOMINATIM_SRC="$(data_source compose_import nominatim-importer /var/lib/postgresql/16/main)"
        PHOTON_SRC="$(data_source compose_import photon-importer /photon)"
        [ "$PHOTON_SRC" = "$(data_source compose photon /photon)" ] \
            || die "photon and photon-importer keep their data in different places; make both compose overrides match"
        if wants_nominatim_serve; then
            ensure_image "$(service_value compose nominatim image)"
            [ "$NOMINATIM_SRC" = "$(data_source compose nominatim /var/lib/postgresql/16/main)" ] \
                || die "nominatim and nominatim-importer keep their data in different places; make both compose overrides match"
        fi
        ensure_source "$NOMINATIM_SRC"
        ensure_source "$PHOTON_SRC"
        user="$(service_value compose_import photon-importer user)"
        [ "$user" = "$(service_value compose photon user)" ] \
            || die "photon and photon-importer run as different users; make both compose files match"
        check_writable photon "$PHOTON_SRC" "$user"
        # Without a local copy, the photon image is the one already prepared
        [ "$(service_value compose photon image)" = "$(service_value compose_import photon-importer image)" ] \
            || ensure_image "$(service_value compose photon image)"
        # Rough estimates from the PBF size: Nominatim ~36x, Photon ~4x
        needs="$(($(file_kb "$map") * 36)) $NOMINATIM_SRC
$(($(file_kb "$map") * 4)) $PHOTON_SRC
"
    fi
    if wants_ors; then
        [ -f "$REPO_DIR/ors/config/ors-config.yml" ] || die "ors/config/ors-config.yml does not exist (see the examples in ors/config/)"
        ors_pbf="$(ors_map)"
        if ! wants_photon || [ "$ors_pbf" != "$map" ]; then check_map "$ors_pbf"; fi
        ensure_image "$(service_value compose ors image)"
        ors_src="$(data_source compose ors /home/ors/graphs)"
        ensure_source "$ors_src"
        check_writable ors "$ors_src" "$(service_value compose ors user)"
        needs="$needs$(($(file_kb "$ors_pbf") * 10)) $ors_src
"
    fi
    check_space < <(printf '%s' "$needs")
}

# The import runs with fsync off, and tar never syncs: until this ends, a power
# cut could still damage the new data
flush_data() {
    log "Flushing the data to disk"
    helper "$HELPER_IMAGE" sync || die "could not flush the data to disk"
}

# Date of the map behind the data in use, for the metrics and the bundles
record_map() { date -r "$2" +%s > "$STATE_DIR/imported-$1" || true; }
imported() { num "$(cat "$STATE_DIR/imported-$1" 2>/dev/null)" || true; }

import_geocoding() {
    log "Removing previous importers (if any)"
    compose_import down
    remove_importers

    log "Stopping nominatim and photon (maintenance window)"
    remove_services nominatim photon

    mark_incomplete nominatim "import started on $(date -u +%Y-%m-%d)"
    mark_incomplete photon "import started on $(date -u +%Y-%m-%d)"
    wipe_data nominatim-data "$NOMINATIM_SRC"
    wipe_data photon-data "$PHOTON_SRC"

    log "Importing: Nominatim, then Photon (unattended, may take hours)"
    compose_import up --no-build --exit-code-from photon-importer photon-importer \
        || die "the import failed; nominatim and photon remain down. Check 'docker logs nominatim-importer' and 'docker logs photon-importer', then run the import again or restore a bundle"

    log "Import finished; removing importers"
    compose_import down
    flush_data

    record_map map "$MAPS_DIR/map.osm.pbf"
    clear_incomplete photon
    clear_incomplete nominatim

    if wants_nominatim_serve; then
        compose up -d nominatim photon
        return 0
    fi
    compose up -d photon
    # Photon mode: the Nominatim data is no longer needed once Photon works
    if wait_ready photon "$READY_TIMEOUT"; then
        mark_incomplete nominatim "its data is not kept in photon mode"
        wipe_data nominatim-data "$NOMINATIM_SRC"
    else
        log "Keeping the Nominatim data in $NOMINATIM_SRC, in case Photon has to be imported again"
    fi
}

import_ors() {
    log "Rebuilding ORS graphs"
    # Until the graphs are complete the container must not restart by itself:
    # after a crash or a reboot it would start over, again and again
    mark_incomplete ors "graph rebuild started on $(date -u +%Y-%m-%d)"
    ORS_REBUILDING=1
    REBUILD_GRAPHS=True compose up --no-start --force-recreate ors
    docker update --restart=no ors >/dev/null
    docker start ors >/dev/null
    log "Waiting for ORS to rebuild its graphs (this can take hours)..."
    wait_ready ors "$ORS_TIMEOUT" || die "the ORS graphs were not rebuilt"

    # Recreate with the normal settings so a restart does not rebuild again
    flush_data
    record_map ors "$(ors_map)"
    save_ors_version "$(configured_ors_version)"
    REBUILD_GRAPHS=False compose up -d --force-recreate ors
    ORS_REBUILDING=0
    clear_incomplete ors
}

cmd_import() {
    local yes=0 ors_only=0
    for arg in "$@"; do
        case "$arg" in
            -y) yes=1 ;;
            --ors-only) ors_only=1 ;;
            *) die "usage: import [--ors-only] [-y]" ;;
        esac
    done
    if [ "$ors_only" -eq 1 ]; then
        wants_ors || die "the $MODE mode does not include ORS"
    fi
    # An ORS-only import is just an import in ors mode, for this function and
    # the ones it calls
    local MODE="$MODE"
    [ "$ors_only" -eq 0 ] || MODE=ors

    [ "$yes" -eq 1 ] || confirm_import
    prepare_import

    ensure_network
    [ "$ors_only" -eq 1 ] || remove_other_modes
    if wants_photon; then import_geocoding; fi
    if wants_ors; then import_ors; fi
    # shellcheck disable=SC2046
    wait_services $(mode_services)
    warm_caches || log "WARNING: the caches were not fully loaded; the first queries may be slow"

    log "Done [mode: $MODE]. The services are ready:"
    if wants_nominatim_serve; then log "  curl 'http://localhost:${NOMINATIM_PORT:-17070}/search?q=Madrid&format=json'"; fi
    if wants_photon; then log "  curl 'http://localhost:${PHOTON_PORT:-17071}/api?q=Gran+Via'"; fi
    if wants_ors; then log "  curl '$ORS_HEALTH_URL'"; fi
}

# Fetch again the regions of a manifest ($1), with the given fetch options
refetch() {
    local manifest="$1" regions=()
    shift
    while IFS= read -r line; do
        regions+=("$(echo "$line" | awk '{print $1}')")
    done < <(grep '^  ' "$MAPS_DIR/$manifest")
    [ "${#regions[@]}" -gt 0 ] || die "maps/$manifest lists no regions"
    log "Regions from maps/$manifest: ${regions[*]}"
    cmd_fetch "$@" "${regions[@]}"
}

cmd_update() {
    local yes_flag=() regions=()
    for arg in "$@"; do
        if [ "$arg" = "-y" ]; then yes_flag=(-y); else regions+=("$arg"); fi
    done

    if [ "${#regions[@]}" -gt 0 ]; then
        cmd_fetch "${regions[@]}"
    else
        local main=0 ors=0
        if wants_ors && [ -f "$MAPS_DIR/manifest-ors.txt" ]; then ors=1; fi
        # Without a map of its own, ORS uses the main one
        if [ -f "$MAPS_DIR/manifest.txt" ] && { wants_photon || [ "$ors" -eq 0 ]; }; then main=1; fi
        [ "$((main + ors))" -gt 0 ] || die "no regions given and no previous manifests in maps/"
        [ "$main" -eq 0 ] || refetch manifest.txt
        [ "$ors" -eq 0 ] || refetch manifest-ors.txt --ors
    fi

    cmd_import ${yes_flag[@]+"${yes_flag[@]}"}
}

# --- pack / restore ----------------------------------------------------------

docker_arch() { docker version --format '{{.Server.Arch}}'; }

# Lines of a section ("images", "components"…) of the bundle.txt in $1
bundle_section() {
    printable < "$1/bundle.txt" | awk -v head="$2:" '
        /^[^ ]/ { inside = ($0 == head); next }
        inside  { sub(/^ +/, ""); print }'
}

bundle_value() { printable < "$1/bundle.txt" | awk -v key="$2:" '$1 == key && !found {print $2; found = 1}'; }

# Image that wrote a component. Older bundles list the images without saying
# which component each one belongs to
bundle_image() {
    local repo
    case "$2" in
        nominatim-data) repo=nominatim ;;
        photon-data)    repo=photon ;;
        *)              repo=openrouteservice ;;
    esac
    bundle_section "$1" images | awk -v name="$2" -v repo="$repo" '
        NF == 2 && $1 == name     { exact = $2 }
        NF == 1 && index($1, repo) { guess = $1 }
        END { print (exact != "" ? exact : guess) }'
}

# The part of an image version that decides whether its data is compatible:
# Nominatim patch releases and Photon packaging revisions do not change it
data_version() {
    local tag="${2%%@*}"
    tag="${tag##*:}"
    case "$1" in
        nominatim-data) echo "$tag" | cut -d. -f1,2 ;;
        photon-data)    echo "${tag%-*}" ;;
        *)              echo "$tag" ;;
    esac
}

pack_one() {
    local src="$1" name="$2" outdir="$3"
    log "Packing $name (from $src)"
    # The bundle holds a whole database: only the user running this can read it
    helper -v "$src:/d:ro" -v "$outdir:/out" "$HELPER_IMAGE" sh -c \
        "umask 077; tar czf '/out/$name.tar.gz' -C /d . && chown $(id -u):$(id -g) '/out/$name.tar.gz'" \
        || die "failed packing $name"
}

cmd_pack() {
    [ "$#" -le 1 ] || die "usage: pack [dir]"
    umask 077
    local outdir="${1:-$REPO_DIR/exports/mapops-$(date +%Y%m%d-%H%M)}" blocked
    ensure_image "$HELPER_IMAGE"
    blocked="$(incomplete_services)"
    [ -z "$blocked" ] || die "there is data that cannot be used, nothing worth packing: $blocked"

    # An existing bundle is never touched. The work goes to a partial directory
    # and only a complete bundle gets the final name
    mkdir -p "$(dirname "$outdir")"
    outdir="$(cd "$(dirname "$outdir")" && pwd)/$(basename "$outdir")"
    if [ -e "$outdir" ] || [ -L "$outdir" ]; then
        rmdir "$outdir" 2>/dev/null || die "$outdir already exists and is not an empty directory"
    fi
    # A killed run leaves its own behind, with the path saved. Any other one
    # with the same name is not ours to delete
    local partial="$outdir.partial" old
    old="$(cat "$STATE_DIR/partial" 2>/dev/null || true)"
    case "$old" in /*.partial) rm -rf "$old" "$STATE_DIR/partial" ;; esac
    mkdir "$partial" || die "cannot create $partial; if it exists, move it away"
    TMP_DIR="$partial"
    echo "$TMP_DIR" > "$STATE_DIR/partial" || die "cannot write in $STATE_DIR: is the disk full?"

    local comps=() sources=() images="" sizes="" total=0 c name service src used image i
    while IFS= read -r c; do comps+=("$c"); done < <(mode_components)
    for c in "${comps[@]}"; do
        service="${c%%:*}"; name="${c##*:}"
        # Everything needed to start it again, before stopping it
        ensure_service_image "$service"
        case "$(docker inspect -f '{{.State.Status}}' "$service" 2>/dev/null || true)" in
            restarting) die "$service keeps crashing; check 'docker logs $service'" ;;
            running)
                if [ "$service" = ors ] && ! ors_ready; then
                    die "ors is not ready, and its graphs may be half built; nothing has been changed. Try again later"
                fi ;;
        esac
        src="$(data_source compose "$service" "$(echo "$c" | cut -d: -f2)")"
        case "$src" in /*) [ -d "$src" ] || die "there is no $name to pack ($src does not exist)" ;; esac
        [ -n "$(first_file "$src")" ] || die "there is no $name to pack (no files found in $src)"
        used="$(num "$(measure "$src" | awk '{print $2}')")" || die "could not measure $name"
        # The container knows which version really works on the data; the
        # compose file may already be a newer one
        image="$(docker inspect -f '{{.Config.Image}}' "$service" 2>/dev/null)" \
            || image="$(service_value compose "$service" image)"
        sources+=("$src")
        images="$images  $name $image"$'\n'
        sizes="$sizes  $name $used"$'\n'
        total=$((total + used))
    done
    # Compressed, the data takes less than half
    check_dir_space "$TMP_DIR" "$((total / 2))"

    {
        echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "mode: $MODE"
        echo "arch: $(docker_arch)"
        for i in map ors; do
            if [ -n "$(imported "$i")" ]; then echo "imported-$i: $(imported "$i")"; fi
        done
        echo "images:"
        printf '%s' "$images"
        echo "components:"
        for c in "${comps[@]}"; do echo "  ${c##*:}"; done
        echo "sizes-kb:"
        printf '%s' "$sizes"
    } > "$TMP_DIR/bundle.txt"
    for i in manifest.txt manifest-ors.txt; do
        if [ -f "$MAPS_DIR/$i" ]; then cp "$MAPS_DIR/$i" "$TMP_DIR/"; fi
    done

    log "Stopping services for a consistent snapshot"
    # From here on on_exit starts them again, whatever happens. After a reboot
    # docker does it: packing only reads the data
    PACK_STOPPED=1
    # shellcheck disable=SC2046
    compose stop $(mode_services) || die "could not stop the services"
    for c in "${comps[@]}"; do
        [ -z "$(docker ps -q -f "name=^${c%%:*}\$")" ] || die "${c%%:*} is still running"
    done
    for ((i = 0; i < ${#comps[@]}; i++)); do
        pack_one "${sources[$i]}" "${comps[$i]##*:}" "$TMP_DIR"
    done

    log "Restarting services"
    local started=1
    start_services || started=0
    PACK_STOPPED=0

    log "Computing checksums"
    helper -v "$TMP_DIR:/out" "$HELPER_IMAGE" sh -c \
        "umask 077; cd /out && sha256sum *.txt *.tar.gz > SHA256SUMS && chown $(id -u):$(id -g) SHA256SUMS" \
        || die "could not compute the checksums"
    mv "$TMP_DIR" "$outdir"
    TMP_DIR=""
    rm -f "$STATE_DIR/partial"

    log "Bundle ready at $outdir ($(du -sh "$outdir" | awk '{print $1}')):"
    sed 's/^/  /' "$outdir/bundle.txt"
    [ "$started" -eq 1 ] || die "the bundle is complete, but the services did not start; run ./mapops.sh up"
}

# $1 = bundle, rest = files to check. Everything is read before touching the
# current data
verify_bundle() {
    local dir="$1" f
    shift
    log "Verifying the bundle (reads it whole)"
    if [ -f "$dir/SHA256SUMS" ]; then
        for f in "$@"; do
            awk -v f="$f" '$2 == f || $2 == "*" f {found = 1} END {exit !found}' "$dir/SHA256SUMS" \
                || die "SHA256SUMS does not cover $f; nothing has been changed"
        done
        # Only the needed files: the rest may not have been copied
        # shellcheck disable=SC2016
        helper -v "$dir:/in:ro" "$HELPER_IMAGE" sh -c \
            'cd /in && for f in "$@"; do awk -v f="$f" "\$2 == f || \$2 == \"*\" f" SHA256SUMS; done > /tmp/sums && sha256sum -c /tmp/sums' sh "$@" \
            || die "the bundle is damaged; nothing has been changed. Copy it again"
    else
        for f in "$@"; do
            case "$f" in *.tar.gz) ;; *) continue ;; esac
            helper -v "$dir:/in:ro" "$HELPER_IMAGE" sh -c "gzip -t '/in/$f' && tar tzf '/in/$f' >/dev/null" \
                || die "$f is damaged; nothing has been changed. Copy it again"
        done
    fi
    # Restoring an empty component would wipe good data to put nothing there
    for f in "$@"; do
        case "$f" in *.tar.gz) ;; *) continue ;; esac
        helper -v "$dir:/in:ro" "$HELPER_IMAGE" sh -c \
            "[ -n \"\$(tar tzf '/in/$f' 2>/dev/null | grep -v -e '/\$' -e '/\.gitkeep\$' | head -n 1)\" ]" \
            || die "$f has no data in it; nothing has been changed"
    done
}

restore_one() {
    local src="$1" name="$2" dir="$3" user="$4"
    log "Restoring $name (into $src)"
    # Reset the owner the service expects (it may differ between nodes).
    # Nominatim has no user: its files already ship as postgres, the same uid
    # on both nodes
    local chown=true
    [[ "$user" =~ ^[0-9]+(:[0-9]+)?$ ]] && chown="chown -R $user /d"
    helper -v "$src:/d" -v "$dir:/in:ro" "$HELPER_IMAGE" \
        sh -c "$(wipe_script "$name") && tar xzf '/in/$name.tar.gz' -C /d && $chown" \
        || die "failed restoring $name; its service stays down. Run the restore again, or an import"
}

cmd_restore() {
    local dir="" yes=0 arg
    for arg in "$@"; do
        if [ "$arg" = "-y" ]; then yes=1
        elif [ -z "$dir" ]; then dir="$arg"
        else die "usage: restore <bundle-directory> [-y]"; fi
    done
    [ -n "$dir" ] || die "usage: restore <bundle-directory> [-y]"
    [ -d "$dir" ] || die "directory $dir does not exist"
    dir="$(cd "$dir" && pwd)"
    # A link could make root read, or copy into maps/, any file of this node
    [ -z "$(find "$dir" -type l)" ] || die "the bundle contains symbolic links; refusing it"
    [ -f "$dir/bundle.txt" ] || die "not a mapops bundle (bundle.txt missing in $dir)"

    local bundle_arch here_arch
    bundle_arch="$(bundle_value "$dir" arch)"
    here_arch="$(docker_arch)"

    local comps=() skipped=() names="" files=(bundle.txt) c name theirs ours
    while IFS= read -r c; do
        name="${c##*:}"
        if ! bundle_section "$dir" components | grep -x "$name" >/dev/null; then
            skipped+=("$name (not in the bundle)")
            continue
        fi
        [ -f "$dir/$name.tar.gz" ] \
            || die "incomplete bundle: bundle.txt lists $name but $name.tar.gz is missing; nothing has been changed"
        if [ "$name" = "nominatim-data" ] && [ "$bundle_arch" != "$here_arch" ]; then
            die "the bundle is ${bundle_arch:-unknown} and this node is $here_arch: nominatim-data (binary Postgres files) is not portable across architectures. Pack without nominatim (MAPOPS_MODE=photon) or reimport here"
        fi
        theirs="$(bundle_image "$dir" "$name")"
        ours="$(service_value compose "${c%%:*}" image)"
        if [ -z "$theirs" ] || [ "$(data_version "$name" "$theirs")" != "$(data_version "$name" "$ours")" ]; then
            [ "${MAPOPS_ALLOW_IMAGE_MISMATCH:-0}" = 1 ] \
                || die "$name was packed with ${theirs:-an unknown image} and this node runs $ours; nothing has been changed. Use the same version on both nodes, restore with a MAPOPS_MODE that leaves it out, or set MAPOPS_ALLOW_IMAGE_MISMATCH=1 if you know the data is compatible"
            log "WARNING: $name was packed with ${theirs:-an unknown image} and this node runs $ours"
        fi
        comps+=("$c")
        names="$names $name"
        files+=("$name.tar.gz")
    done < <(mode_components)
    [ "${#comps[@]}" -gt 0 ] || die "the bundle contains no component of the current mode ($MODE)"
    for c in manifest.txt manifest-ors.txt; do
        if [ -f "$dir/$c" ]; then files+=("$c"); fi
    done

    case "$names " in *" ors-graphs "*)
        theirs="$(ors_config_problem)"
        [ -z "$theirs" ] || die "$theirs; nothing has been changed. Copy the one of the node that made the bundle" ;;
    esac

    log "Bundle: $dir"
    printable < "$dir/bundle.txt" | sed 's/^/  /'
    [ "${#skipped[@]}" -eq 0 ] || log "Skipping: ${skipped[*]}"
    if [ "$yes" -ne 1 ]; then
        confirm "The current data of$names will be REPLACED. Continue?"
    fi

    ensure_image "$HELPER_IMAGE"
    verify_bundle "$dir" "${files[@]}"

    local sources=() users=() services=() needs="" src user size service i
    for c in "${comps[@]}"; do
        service="${c%%:*}"; name="${c##*:}"
        services+=("$service")
        ensure_service_image "$service"
        src="$(data_source compose "$service" "$(echo "$c" | cut -d: -f2)")"
        user="$(service_value compose "$service" user)"
        ensure_source "$src"
        sources+=("$src")
        users+=("$user")
        # Older bundles do not record the size: assume it compressed to a third
        size="$(bundle_section "$dir" sizes-kb | awk -v name="$name" '$1 == name {print $2}')"
        size="$(num "$size")" || size="$(($(file_kb "$dir/$name.tar.gz") * 3))"
        needs="$needs$size $src"$'\n'
    done
    check_space < <(printf '%s' "$needs")

    ensure_network
    log "Stopping services"
    remove_importers
    remove_services "${services[@]}"
    # All marked before the first wipe and cleared after the last extraction:
    # the components of a bundle belong together
    for service in "${services[@]}"; do
        mark_incomplete "$service" "restore started on $(date -u +%Y-%m-%d)"
    done
    for ((i = 0; i < ${#comps[@]}; i++)); do
        restore_one "${sources[$i]}" "${comps[$i]##*:}" "$dir" "${users[$i]}"
    done
    flush_data
    for c in manifest.txt manifest-ors.txt; do
        [ -f "$dir/$c" ] || continue
        cp "$dir/$c" "$MAPS_DIR/.$c.tmp"
        replace_file "$MAPS_DIR/.$c.tmp" "$MAPS_DIR/$c"
    done
    for service in "${services[@]}"; do
        # Older bundles do not tell the date of the map: better none than a guess
        case "$service" in
            photon) bundle_value "$dir" imported-map > "$STATE_DIR/imported-map" ;;
            ors)    bundle_value "$dir" imported-ors > "$STATE_DIR/imported-ors"
                    save_ors_version "$(data_version ors-graphs "$(bundle_image "$dir" ors-graphs)")" ;;
        esac
        clear_incomplete "$service"
    done

    cmd_up
    wait_services "${services[@]}"
    warm_caches || log "WARNING: the caches were not fully loaded; the first queries may be slow"
    log "Restore finished [mode: $MODE]"
}

# --- Services ----------------------------------------------------------------

start_services() {
    # Compose fails when the reader of its output is gone: try again without it
    # shellcheck disable=SC2046
    compose up -d $(mode_services) || compose up -d $(mode_services) >/dev/null 2>&1
}

other_services() {
    local s
    for s in nominatim photon ors; do
        case " $(mode_services) " in *" $s "*) ;; *) echo "$s" ;; esac
    done
}

# Stopped containers of services outside the mode would come back with docker
remove_other_modes() {
    local others
    others="$(other_services)"
    [ -n "$others" ] || return 0
    remember_ors_version
    # shellcheck disable=SC2086
    compose rm -f $others
}

# Running ones may be there on purpose: only tell
report_other_modes() {
    local s
    for s in $(other_services); do
        [ -z "$(docker ps -q -f "name=^$s\$")" ] \
            || log "NOTE: $s is running but is not part of the $MODE mode, so nothing here manages it. To stop it, run ./mapops.sh down and then up"
    done
}

cmd_up() {
    ensure_network
    remove_other_modes
    local s ready=() blocked
    # Before starting anything: afterwards ORS would already have its container
    blocked="$(incomplete_services)"
    for s in $(mode_services); do
        case $'\n'"$blocked" in *$'\n'"$s ("*) ;; *) ready+=("$s") ;; esac
    done
    if [ "${#ready[@]}" -gt 0 ]; then
        case " ${ready[*]} " in *" photon "*) ensure_service_image photon ;; esac
        log "Starting [$MODE]: ${ready[*]}"
        compose up -d "${ready[@]}"
        log "They may take minutes to be ready: check with ./mapops.sh status"
        case " ${ready[*]} " in
            *" ors "*) save_ors_version "$(configured_ors_version)" ;;
        esac
    fi
    report_other_modes
    [ -z "$blocked" ] || die "not started or updated, because their data cannot be used:
$blocked
Fix it if it says how, run ./mapops.sh import (import --ors-only if it is just ors) or restore a bundle"
}

cmd_down() {
    log "Stopping services"
    remove_services nominatim photon ors
}

# As the superuser, through the local socket: no password involved
nominatim_sql() {
    run docker exec -u postgres nominatim psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 -d nominatim \
        -c "SET statement_timeout = '1h'" -c "SET client_min_messages = warning" -c "$1"
}

# What a query needs, most valuable first, so that an interrupted or partial
# load is still useful: indexes (read page by page, they are what makes a cold
# query slow) and then tables
WARM_LIST="
    WITH tables AS (
        SELECT to_regclass('public.' || name)::oid AS id, position
        FROM unnest(ARRAY['word', 'search_name', 'placex', 'place_addressline']) WITH ORDINALITY AS t(name, position)
    ), relations AS (
        SELECT indexrelid AS id, 1 AS step, position FROM pg_index JOIN tables ON indrelid = id
        UNION ALL
        SELECT id, 2, position FROM tables WHERE id IS NOT NULL
    )
    SELECT id, pg_relation_size(id) / 1024, pg_size_bytes(current_setting('shared_buffers')) / 1024, id::regclass
    FROM relations ORDER BY step, position, pg_relation_size(id), relations.id"

# Loads up to $1 KB and leaves in WARM_USED what it took. One relation at a
# time and sequentially, the only fast way to read a rotating disk. The first
# ones go into shared_buffers, the rest into the page cache of the system
WARM_USED=0
warm_nominatim() {
    local list id kb shared name mode
    WARM_USED=0
    nominatim_sql "CREATE EXTENSION IF NOT EXISTS pg_prewarm" || return 1
    list="$(nominatim_sql "$WARM_LIST")" || return 1
    while read -r id kb shared name; do
        [ -n "$id" ] || continue
        id="$(num "$id")" && kb="$(num "$kb")" && shared="$(num "$shared")" || return 1
        name="$(printable <<< "$name")"
        if [ "$((WARM_USED + kb))" -gt "$1" ]; then
            echo "  $name: $((kb / 1024)) MB, skipped (over the memory limit)"
            continue
        fi
        mode="read"
        [ "$((WARM_USED + kb))" -gt "$shared" ] || mode=buffer
        echo "  $name: $((kb / 1024)) MB"
        nominatim_sql "SELECT pg_prewarm($id::regclass, '$mode')" >/dev/null || return 1
        WARM_USED=$((WARM_USED + kb))
    done <<< "$list"
}

warm_query() { run curl -fsS --noproxy '*' --max-time 60 -o /dev/null "http://127.0.0.1:$1"; }

# Only reads, so it can run at any time with the services in use, and needs no
# lock (its container has a name of its own). Returns 1 instead of exiting: a
# cold cache is not a failed import
warm_caches() {
    local HELPER_NAME=mapops-warm rc=0 limit available src
    wants_photon || return 0
    if [ -n "$WARM_LIMIT_MB" ]; then
        limit=$((WARM_LIMIT_MB * 1024))
    else
        # Of the machine that runs docker, which on macOS is a virtual one. A
        # quarter stays free for everything else; 1GB when unknown
        available="$(docker run --rm --network none "$HELPER_IMAGE" awk '/^MemAvailable:/ {print $2}' /proc/meminfo)" || available=""
        available="$(num "$available")" || available=1398101
        limit=$((available * 3 / 4))
    fi
    [ "$limit" -gt 0 ] || { log "Not loading the caches (MAPOPS_WARM_LIMIT_MB=0)"; return 0; }

    log "Loading data into memory: up to $((limit / 1024)) MB, it can take several minutes"
    WARM_USED=0
    if wants_nominatim_serve; then
        # Leave Photon its share
        if warm_nominatim "$((limit * 2 / 3))"; then
            warm_query "${NOMINATIM_PORT:-17070}/search?q=main+street&format=json&limit=5" || rc=1
            warm_query "${NOMINATIM_PORT:-17070}/reverse?lat=0&lon=0&format=json" || rc=1
        else
            rc=1
        fi
    fi
    src="$(data_source compose photon /photon)" || return 1
    # shellcheck disable=SC2016
    helper -v "$src:/d:ro" "$HELPER_IMAGE" sh -c '
        kb="$(du -sk /d | cut -f 1)"
        if [ "$kb" -gt "$1" ]; then
            echo "  photon: $((kb / 1024)) MB, skipped (over the memory limit)"
        else
            echo "  photon: $((kb / 1024)) MB"
            find /d -type f -exec cat {} + > /dev/null
        fi' sh "$((limit - WARM_USED))" || rc=1
    warm_query "${PHOTON_PORT:-17071}/api?q=main+street&limit=5" || rc=1
    return "$rc"
}

cmd_warm() {
    wants_photon || die "the $MODE mode has nothing to load"
    trap 'on_signal 130' INT
    trap 'on_signal 143' TERM
    trap 'on_signal 129' HUP
    ensure_image "$HELPER_IMAGE"
    warm_caches || die "the caches were not fully loaded (are the services running?)"
    log "Done"
}

cmd_status() {
    local pid blocked
    echo "mode: $MODE  (services: $(mode_services))"
    if [ -f "$STATE_DIR/running" ]; then
        pid="$(sed 's/.*pid //' "$STATE_DIR/running")"
        if ps -p "$pid" >/dev/null 2>&1; then
            echo "operation in progress: $(cat "$STATE_DIR/running")"
        else
            echo "INTERRUPTED operation: $(cat "$STATE_DIR/running")"
        fi
    fi
    blocked="$(incomplete_services)"
    [ -z "$blocked" ] || printf 'INCOMPLETE data (import or restore again):\n%s\n' "$blocked"
    report_other_modes
    echo
    docker ps -a --filter name='^(nominatim|photon|ors|nominatim-importer|photon-importer)$' \
        --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
    echo
    for d in nominatim-data photon-data ors/graphs maps; do
        [ -d "$REPO_DIR/$d" ] && printf '%-16s %s\n' "$d:" "$(du -sh "$REPO_DIR/$d" 2>/dev/null | awk '{print $1}')"
    done
    for m in manifest.txt manifest-ors.txt; do
        if [ -f "$MAPS_DIR/$m" ]; then
            echo; echo "maps/$m:"; printable < "$MAPS_DIR/$m" | sed 's/^/  /'
        fi
    done
}

# The header comment of this file
usage() { awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }

command="${1:-}"
[ "$#" -eq 0 ] || shift
case "$command" in
    fetch|import|update|up|down|pack|restore)
        acquire_lock "$command"
        "cmd_$command" "$@" ;;
    warm)   cmd_warm ;;
    status) cmd_status ;;
    help|-h|--help) usage ;;
    *) usage; exit 1 ;;
esac
