#!/usr/bin/env bash
#
# Tests of mapops.sh: ./tests/mapops_test.sh
#
# Nothing real is touched: they work on temporary directories, with fake docker
# and curl commands first in PATH. The fake docker keeps its "containers" as
# files and runs the file operations of the helper container directly on the
# temporary data. The scenarios change its behaviour with FAKE_* variables.
#
# Each scenario is a t_* function that runs in its own process, several at a
# time. To run only some: ./tests/mapops_test.sh t_metrics t_warm

set -u

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/mapops.sh"
JOBS="${JOBS:-8}"
umask 022

# "--run dir scenario" is how the script calls itself (see the end)
if [ "${1:-}" = --run ]; then
    WORK="$2"
else
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/mapops-test.XXXXXX")"
    WORK="$(cd "$WORK" && pwd -P)"
    trap 'rm -rf "$WORK"' EXIT
fi
BIN="$WORK/bin"

# --- Fake commands -----------------------------------------------------------

write_fakes() {
mkdir "$BIN"

cat > "$BIN/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$FAKE/log"
state() { sed -n "s/^$2=//p" "$FAKE/containers/$1" 2>/dev/null; }
image_of() { config production | awk -v s="$1:" '/^  [^ ]/{current=$1} current==s && $1=="image:"{print $2}'; }
create() {
    printf 'status=%s\nrestart=%s\nrebuild=%s\nimage=%s\n' "$2" "$3" "${4:-False}" "$(image_of "$1")" > "$FAKE/containers/$1"
    [ "$1 $2" != "ors running" ] || start_ors
}
# Like the real one, it deletes the graphs of another version
start_ors() {
    local version
    version="$(state ors image)"; version="${version##*:}"
    if [ "$(state ors rebuild)" = True ]; then echo new > "$REPO/ors/graphs/g"
    elif [ "$(cat "$REPO/ors/graphs/version" 2>/dev/null)" != "$version" ]; then echo destroyed > "$REPO/ors/graphs/g"
    fi
    echo "$version" > "$REPO/ors/graphs/version"
}
set_state() { sed "s/^$2=.*/$2=$3/" "$FAKE/containers/$1" > "$FAKE/c.tmp" && mv "$FAKE/c.tmp" "$FAKE/containers/$1"; }

config() { # production | import
    local sfx="" p="$REPO" src
    [ "$1" = import ] && sfx=-importer
    echo "name: x"
    echo "services:"
    for s in nominatim photon ors; do
        [ "$1$s" = importors ] && continue
        echo "  $s$sfx:"
        case "$s" in
            nominatim) echo "    image: mediagis/nominatim:${FAKE_NOMINATIM:-5.3.3}"; src="$p/nominatim-data"; dst=/var/lib/postgresql/16/main ;;
            photon) echo "    image: ghcr.io/junisan/photon:1.3.0-1"; [ "${FAKE_OTHER_USER:-}" != "$1" ] || PHOTON_UID=7; echo "    user: ${PHOTON_UID:-1000}:${PHOTON_GID:-1000}"; src="$p/photon-data"; dst=/photon ;;
            ors) echo "    image: openrouteservice/openrouteservice:${FAKE_ORS:-v10.2.0}"; echo "    user: 1000:1000"; src="$p/ors/graphs"; dst="/home/ors/graphs${FAKE_NO_GRAPHS_MOUNT:-}" ;;
        esac
        echo "    ports:"
        echo "      - mode: ingress"
        echo "        target: 8080"
        echo "    volumes:"
        if { [ "$s" = photon ] && [ "${FAKE_PHOTON_VOLUME:-}" = "$1" ]; } || { [ "$s" = nominatim ] && { [ "${FAKE_VOLUME:-}" = both ] || [ "${FAKE_VOLUME:-}" = "$1" ]; }; }; then
            printf '      - type: volume\n        source: db\n        target: %s\n' "$dst"
        else
            printf '      - type: bind\n        source: %s\n        target: %s\n        bind: {}\n' "$src" "$dst"
        fi
    done
    [ -z "${FAKE_VOLUME:-}" ] || printf 'volumes:\n  db:\n    name: real-db\n    external: true\n'
}

compose() {
    [ -z "${COMPOSE_FILE:-}${COMPOSE_ENV_FILES:-}${COMPOSE_DISABLE_ENV_FILE:-}${COMPOSE_REMOVE_ORPHANS:-}" ] || echo "polluted compose" >> "$FAKE/log"
    local kind=production cmd force=0 start=1 name
    while :; do case "$1" in
        -f) case "$2" in */importer/*) kind=import ;; esac; shift 2 ;;
        --env-file|-p) shift 2 ;;
        *) break ;;
    esac; done
    cmd="$1"; shift
    case "$kind $cmd" in
        *" config") config "$kind" ;;
        "import down") [ -n "${FAKE_FOREIGN_IMPORTER:-}" ] || rm -f "$FAKE/containers/"*-importer ;;
        "import up")
            create nominatim-importer running no; create photon-importer running no
            # Postgres refuses a directory with anything in it
            [ -z "$(ls -A "$REPO/nominatim-data")" ] || { echo "initdb: directory not empty"; exit 1; }
            echo half > "$REPO/nominatim-data/PG"; echo half > "$REPO/photon-data/idx"
            touch "$FAKE/importing"
            if [ -n "${FAKE_IMPORT_HOLD:-}" ]; then
                trap 'echo stopped > "$FAKE/import-stopped"; exit 130' TERM
                while [ ! -f "$FAKE/release" ]; do /bin/sleep 0.1; done
            fi
            [ -z "${FAKE_IMPORT_FAIL:-}" ] || exit 1
            echo new > "$REPO/nominatim-data/PG"; echo new > "$REPO/photon-data/idx"
            touch "$FAKE/imported" ;;
        "production stop") [ -z "${FAKE_STOP_IGNORED:-}" ] || exit 0
            for name; do [ ! -f "$FAKE/containers/$name" ] || set_state "$name" status exited; done; exit "${FAKE_STOP_FAIL:-0}" ;;
        "production rm")
            [ "$1" = -sf ] && force=1; shift
            [ -z "${FAKE_RM_FAIL:-}" ] || exit 0
            for name; do
                [ "$force" = 0 ] && [ "$(state "$name" status)" = running ] || rm -f "$FAKE/containers/$name"
            done ;;
        "production up")
            # The real one fails too when nobody reads its output
            echo "Container starting" || exit 1
            for name; do case "$name" in
                --no-start) start=0 ;;
                -*) ;;
                *)  if [ "$start" = 1 ]; then create "$name" running always "${REBUILD_GRAPHS:-False}"
                    else create "$name" created always "${REBUILD_GRAPHS:-False}"; fi ;;
            esac; done ;;
    esac
}

run_helper() {
    local d="" in="" out="" src="" maps="" entry="" script
    while :; do case "$1" in
        --rm) shift ;;
        --entrypoint) entry="$2"; shift 2 ;;
        --name|--network|--user|-u) [ "$1" != --user ] || local user="$2"; shift 2 ;;
        -v) case "$2" in
                *:/d|*:/d:ro) d="${2%%:*}" ;; *:/in:ro) in="${2%%:*}" ;; *:/out) out="${2%%:*}" ;;
                *:/src) src="${2%%:*}" ;; *:/maps:ro) maps="${2%%:*}" ;;
            esac; shift 2 ;;
        *) break ;;
    esac; done
    shift # image
    case "$d" in ""|/*) ;; *) d="$FAKE/volumes/$d"; mkdir -p "$d" ;; esac
    if [ "$entry" = osmium ]; then
        case "$1" in
            merge) echo merged > "$src/merged.osm.pbf" ;;
            fileinfo) grep -qv TRUNCATED "$maps/${3#/maps/}" ;;
        esac
        exit
    fi
    [ "$1" != awk ] || { echo "${FAKE_AVAILABLE-4000}"; exit; }
    [ "$1" != sync ] || exit "${FAKE_SYNC_FAIL:-0}"
    if [ "$1" = test ]; then [ "${FAKE_READONLY:-}" != "$(basename "$d")" ]; exit; fi
    [ "$1 $2" = "sh -c" ] || exit 99
    script="$3"; shift 3
    if [ -n "${FAKE_HELPER_HOLD:-}" ] && [[ "$script" = *"tar czf"* ]]; then
        touch "$FAKE/packing"
        while [ ! -f "$FAKE/killed" ]; do /bin/sleep 0.1; done
        exit 137
    fi
    case "$script" in
        *"tar czf"*) [ -z "${FAKE_PACK_FAIL:-}" ] || { echo partial > "$out/$FAKE_PACK_FAIL.tar.gz"; case "$script" in *"$FAKE_PACK_FAIL"*) exit 1 ;; esac; } ;;
        *"rm -rf"*) [ -z "${FAKE_WIPE_FAIL:-}" ] || script="${script/-exec rm -rf \{\} +/}" ;;
    esac
    # Two passes: a replaced path must not be replaced again
    script="$(printf '%s' "$script" | sed -E -e 's#/tmp/sums#@SUMS@#g' -e 's#/in([^a-z]|$)#@IN@\1#g' \
        -e 's#/out([^a-z]|$)#@OUT@\1#g' -e 's#/d([^a-z]|$)#@D@\1#g' \
        | sed -e "s#@SUMS@#$FAKE/sums#g" -e "s#@IN@#$in#g" -e "s#@OUT@#$out#g" -e "s#@D@#$d#g")"
    sh -c "$script" "$@"
}

case "$1" in
    compose) shift; compose "$@" ;;
    run) shift; run_helper "$@" ;;
    version) echo "${FAKE_ARCH:-amd64}" ;;
    pull) case "$*" in *"${FAKE_MISSING:-none}"*) exit 1 ;; esac
        case "$2" in *photon*) [ -z "${FAKE_PULL_FAIL:-}" ] ;; *) [ "${FAKE_PULL_FAIL:-}" != all ] ;; esac ;;
    build) exit "${FAKE_BUILD_FAIL:-0}" ;;
    image) case "$*" in *"${FAKE_MISSING:-none}"*) exit 1 ;; esac
        [ -z "${FAKE_PULL_FAIL:-}${FAKE_NO_IMAGES:-}" ] ;;
    ps) name="$(printf '%s' "$*" | sed -n 's/.*name=^\([a-z-]*\)\$.*/\1/p')"
        [ -f "$FAKE/containers/$name" ] || exit 0
        case "$2" in -aq) echo id ;; -q) [ "$(state "$name" status)" != running ] || echo id ;; esac ;;
    inspect) name="${!#}"
        [ -f "$FAKE/containers/$name" ] || exit 1
        case "$*" in
            *Config.Image*) state "$name" image ;;
            *"{{.State.Status}} ors"|*"{{.State.Status}} nominatim"|*"{{.State.Status}} photon") state "$name" status ;;
            *) if [ "$name" = ors ] && [ -n "${FAKE_ORS_CRASH:-}" ]; then echo "restarting ${FAKE_ORS_CRASH} none"
               else echo "$(state "$name" status) 0 ${FAKE_HEALTH:-healthy}"; fi ;;
        esac ;;
    exec) case "$*" in
            *"pg_relation_size"*) [ -z "${FAKE_RELATIONS:-}" ] || { printf '%s\n' "$FAKE_RELATIONS"; exit; }
                printf '11 100 150 word_idx\n12 100 150 "Odd; Name"\n13 9000 150 huge\n14 10 150 word\n' ;;
            *) exit "${FAKE_WARM_FAIL:-0}" ;;
        esac ;;
    update) set_state ors restart no ;;
    start) set_state ors status running; start_ors ;;
    kill) case "$*" in *mapops-helper*) touch "$FAKE/killed" ;; esac ;;
    stop) set_state "$2" status exited ;;
    rm) if [ "$2" = -f ]; then rm -f "$FAKE/containers/$3"
        elif [ "$(state "$2" status)" = running ]; then exit 1; else rm -f "$FAKE/containers/$2"; fi ;;
esac
STUB

cat > "$BIN/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$FAKE/log"
url="${!#}" out=""
case "$url" in *health*) [ -z "${FAKE_ORS_NEVER:-}" ] || exit 22; echo '{"status":"ready"}'; exit ;; esac
case "$*" in *"-fsSLI"*) printf 'HTTP/2 200\r\nContent-Length: %s\r\n' "${FAKE_SIZE:-10}"; exit ;; esac
while [ $# -gt 0 ]; do [ "$1" != -o ] || out="$2"; shift; done
case "$url" in
    *.md5) if command -v md5sum >/dev/null; then md5sum "${out%.md5}" > "$out"; else echo "$(md5 -q "${out%.md5}")  f" > "$out"; fi
           [ -z "${FAKE_BAD_MD5:-}" ] || echo "0000  f" > "$out" ;;
    *) echo "NEWMAP $url" > "$out"; [ -z "${FAKE_DOWNLOAD_FAIL:-}" ] || exit 18 ;;
esac
STUB

printf '#!/bin/sh\nexec /bin/sleep 0.05\n' > "$BIN/sleep"
# Giving files to other users needs root, which the tests must not need
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "chown $*" >> "$FAKE/log"\n' > "$BIN/chown"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "Filesystem blocks used free cap mount"\necho "/dev/fake 1 1 ${FAKE_FREE:-999999999} 1%% /"\n' > "$BIN/df"
command -v sha256sum >/dev/null || printf '#!/bin/sh\nexec shasum -a 256 "$@"\n' > "$BIN/sha256sum"
chmod +x "$BIN"/*
}
export REAL_CHOWN="${REAL_CHOWN:-$(command -v chown)}"
export PATH="$BIN:$PATH"
unset MAPOPS_MODE MAPOPS_METRICS_DIR MAPOPS_WARM_LIMIT_MB MAPOPS_BUILD MAPOPS_SKIP_DISK_CHECK REBUILD_GRAPHS \
    MAPOPS_ALLOW_IMAGE_MISMATCH NOMINATIM_PORT PHOTON_PORT ORS_PORT PHOTON_UID PHOTON_GID
export MAPOPS_ORS_TIMEOUT=1 MAPOPS_READY_TIMEOUT=1

# --- Test helpers ------------------------------------------------------------

FAILED=0 RC=0

# A running installation with old data and a map
scenario() {
    CASE="$1"
    export REPO="$WORK/$NAME/repo" FAKE="$WORK/$NAME/fake"
    mkdir -p "$REPO"/{maps,importer,nominatim-data,photon-data,ors/graphs,ors/config} "$FAKE"/{containers,volumes}
    cp "$SCRIPT" "$REPO/mapops.sh"
    touch "$REPO/docker-compose.yml" "$REPO/importer/docker-compose.yml" "$REPO/photon-data/.gitkeep" "$FAKE/log"
    echo "source_file: files/map.osm.pbf" > "$REPO/ors/config/ors-config.yml"
    printf 'NOMINATIM_PASSWORD=s3cret-value\nDB_PASSWORD="s3cret-value"\nPHOTON_LANGUAGES=es,en\n' > "$REPO/importer/vars.env"
    echo OLDMAP > "$REPO/maps/map.osm.pbf"
    printf 'date: 2020-01-02\nregions:\n  europe/spain abc\n' > "$REPO/maps/manifest.txt"
    echo old > "$REPO/nominatim-data/PG"; echo old > "$REPO/photon-data/idx"; echo old > "$REPO/ors/graphs/g"
    echo v10.2.0 > "$REPO/ors/graphs/version"
    local s
    for s in "nominatim mediagis/nominatim:5.3.3" "photon ghcr.io/junisan/photon:1.3.0-1" "ors openrouteservice/openrouteservice:v10.2.0"; do
        printf 'status=running\nrestart=always\nrebuild=False\nimage=%s\n' "${s#* }" > "$FAKE/containers/${s%% *}"
    done
}

# Run mapops.sh with the bash that runs the tests; output in $FAKE/out
m() { RC=0; "$BASH" "$REPO/mapops.sh" "$@" > "$FAKE/out" 2>&1 < /dev/null || RC=$?; }

fail() { FAILED=$((FAILED + 1)); echo "FAIL [$CASE] $1"; sed 's/^/    | /' "$FAKE/out" | tail -n 12; }
ok()       { [ "$RC" -eq 0 ] || fail "expected success, got $RC"; }
refused()  { [ "$RC" -ne 0 ] || fail "expected a failure"; }
says()     { grep -q -- "$1" "$FAKE/out" || fail "output lacks: $1"; }
silent()   { ! grep -q -- "$1" "$FAKE/out" || fail "output has: $1"; }
called()   { grep -q -- "$1" "$FAKE/log" || fail "not called: $1"; }
uncalled() { ! grep -q -- "$1" "$FAKE/log" || fail "called: $1"; }
has()      { [ "$(cat "$REPO/$1" 2>/dev/null)" = "$2" ] || fail "$1 is '$(cat "$REPO/$1" 2>/dev/null)', expected '$2'"; }
absent()   { [ ! -e "$1" ] || fail "$1 should not exist"; }
data()     { has nominatim-data/PG "$1"; has photon-data/idx "$1"; has ors/graphs/g "$1"; }
container() { grep -q "^$2=$3\$" "$FAKE/containers/$1" 2>/dev/null || fail "container $1: expected $2=$3"; }
serving()  { local s; for s in nominatim photon ors; do container "$s" status running; container "$s" restart always; container "$s" rebuild False; done; }
untouched() { data old; serving; }
wait_for() { local i=0; until [ -e "$1" ]; do i=$((i + 1)); [ "$i" -lt 300 ] || { fail "timeout: $1"; return; }; /bin/sleep 0.1; done; }
# Let a held import end, and run the rest once its lock is free
released() {
    local i
    touch "$FAKE/release"; wait_for "$FAKE/imported"
    for i in 1 2 3 4 5 6 7 8 9; do
        "$@"
        grep -q "operation is in progress" "$FAKE/out" || return 0
        /bin/sleep "0.$i"
    done
}
# Containers that docker would start again after a reboot
revived()  { grep -l '^restart=always' "$FAKE/containers/"* 2>/dev/null | while read -r f; do grep -q '^status=created' "$f" || basename "$f"; done | tr '\n' ' '; }
metric()   { grep -qE "^$1\$" "$PROM/mapops.prom" || fail "metric missing: $1"; }

# --- Configuration -----------------------------------------------------------

t_environment_wins_over_env() {
scenario "environment wins over .env"
printf 'MAPOPS_MODE=full\nORS_PORT=1111\n' > "$REPO/.env"
export MAPOPS_MODE=ors ORS_PORT=2222; m import -y; unset MAPOPS_MODE ORS_PORT
ok; says "mode: ors"; called "127.0.0.1:2222/"; has nominatim-data/PG old
}

t_env_with_uid_quotes_comments_and_crlf() {
scenario ".env with UID, quotes, comments and CRLF"
printf 'UID=1001\nGID=1002\nexport MAPOPS_MODE="geocoding"  # comment\r\n' > "$REPO/.env"
m import -y; ok; says "mode: geocoding"; called "chown\|--user 1001:1002"
}

t_env_is_not_executed() {
scenario ".env is not executed"
echo "MAPOPS_MODE=\$(touch $FAKE/executed)" > "$REPO/.env"
m status; refused; absent "$FAKE/executed"
}

t_help() {
scenario "help"
m help; ok; says "fetch \[--ors\]"; says "one-day import"; silent "set -euo"
m; refused
}

# --- fetch -------------------------------------------------------------------

t_fetch_replaces_the_map_only_when_complete() {
scenario "fetch replaces the map only when complete"
export FAKE_DOWNLOAD_FAIL=1; m fetch europe/spain; unset FAKE_DOWNLOAD_FAIL
refused; has maps/map.osm.pbf OLDMAP
mkdir "$FAKE/md5"; for c in md5 md5sum; do printf '#!/bin/sh\n' > "$FAKE/md5/$c"; chmod +x "$FAKE/md5/$c"; done
PATH="$FAKE/md5:$PATH" m fetch europe/spain; refused; says "md5 mismatch"; has maps/map.osm.pbf OLDMAP
export FAKE_BAD_MD5=1; m fetch europe/spain; unset FAKE_BAD_MD5
refused; has maps/map.osm.pbf OLDMAP; absent "$REPO/maps/src"
echo victim > "$FAKE/victim"; rm "$REPO/maps/manifest.txt"; ln -s "$FAKE/victim" "$REPO/maps/manifest.txt"
m fetch europe/spain africa/canary-islands
ok; has maps/map.osm.pbf merged; [ "$(cat "$FAKE/victim")" = victim ] || fail "wrote through a link"
grep -q "africa/canary-islands" "$REPO/maps/manifest.txt" || fail "manifest not updated"
called "proto-redir =https"
}

t_fetch_refuses_odd_regions_and_lack_of_space() {
scenario "fetch refuses odd regions and lack of space"
for r in ../etc 'europe/../x' 'europe//spain' -o 'Europe/spain' 'a b' 'europe/spain?x'; do m fetch "$r"; refused; done
uncalled "^curl"
export FAKE_FREE=100 FAKE_SIZE=999999; m fetch europe/spain; unset FAKE_FREE FAKE_SIZE
refused; says "not enough disk"; has maps/map.osm.pbf OLDMAP
}

# --- import ------------------------------------------------------------------

t_import() {
scenario "import"
m import -y; ok; data new; serving; says "Done"
absent "$REPO/.mapops-import.lock/running"; absent "$REPO/.mapops-import.lock/incomplete-ors"
}

t_nothing_is_touched_when_a_precondition_fails() {
scenario "nothing is touched when a precondition fails"
export FAKE_PULL_FAIL=all; m import -y; unset FAKE_PULL_FAIL; refused; untouched
export FAKE_PULL_FAIL=1 FAKE_BUILD_FAIL=1; m import -y; unset FAKE_PULL_FAIL FAKE_BUILD_FAIL; refused; untouched
export FAKE_READONLY=photon-data; m import -y; unset FAKE_READONLY; refused; says "chown -R 1000:1000"; untouched
export FAKE_FREE=1; m import -y; unset FAKE_FREE; refused; says "not enough disk"; untouched
echo TRUNCATED > "$REPO/maps/map.osm.pbf"; m import -y; refused; says "damaged"; untouched
echo OLDMAP > "$REPO/maps/map.osm.pbf"
for bad in 's/=.*s3cret.*/=CHANGE_ME/' 's/^DB_PASSWORD=.*/DB_PASSWORD=/' 's/^DB_PASSWORD=.*/DB_PASSWORD=other-secret/' '/PHOTON_LANGUAGES/d'; do
    cp "$REPO/importer/vars.env" "$FAKE/vars"
    sed "$bad" "$FAKE/vars" > "$REPO/importer/vars.env"
    m import -y; refused; says "importer/vars.env"; silent secret; silent s3cret; untouched
    cp "$FAKE/vars" "$REPO/importer/vars.env"
done
m import; refused; says "cancelled"; untouched
echo "source_file: files/ors.osm.pbf" > "$REPO/ors/config/ors-config.yml"
m import -y; refused; says "ors.osm.pbf does not exist"; untouched
echo TRUNCATED > "$REPO/maps/ors.osm.pbf"; m import -y; refused; says "ors.osm.pbf is damaged"; untouched
echo "source_file: files/map.osm.pbf" > "$REPO/ors/config/ors-config.yml"
FAKE_PHOTON_VOLUME=import m import -y; refused; says "photon and photon-importer keep"; untouched
FAKE_OTHER_USER=import m import -y; refused; says "different users"; untouched
}

t_a_failed_pull_falls_back_to_building_photon() {
scenario "a failed pull falls back to building Photon"
export FAKE_PULL_FAIL=1; m import -y; ok; called "docker build"; data new; unset FAKE_PULL_FAIL
}

t_disk_check_counts_the_data_to_be_wiped() {
scenario "disk check counts the data to be wiped"
dd if=/dev/zero of="$REPO/nominatim-data/big" bs=1024 count=2000 2>/dev/null
export FAKE_FREE=10; m import -y; ok; unset FAKE_FREE
}

t_failed_import() {
scenario "failed import"
export FAKE_IMPORT_FAIL=1; m import -y; unset FAKE_IMPORT_FAIL
refused; called "docker kill photon-importer"; [ "$(revived)" = "ors " ] || fail "would come back after a reboot: $(revived)"
m up; refused; says "nominatim (import started"; container ors status running; absent "$FAKE/containers/photon"
m pack; refused; says "nothing worth packing"
m import -y; ok; serving; m up; ok
}

t_wipe_and_stop_failures_are_fatal() {
scenario "wipe and stop failures are fatal"
export FAKE_RM_FAIL=1; m import -y; unset FAKE_RM_FAIL; refused; data old
export FAKE_WIPE_FAIL=1; m import -y; unset FAKE_WIPE_FAIL; refused; says "could not wipe"; uncalled "importer.*up"
}

t_photon_mode() {
scenario "photon mode"
export MAPOPS_MODE=photon; m import -y; ok
has photon-data/idx new; absent "$REPO/nominatim-data/PG"; container photon status running; absent "$FAKE/containers/nominatim"
unset MAPOPS_MODE; m up; refused; says "nominatim (its data"
}

t_photon_mode_asks_only_once_before_starting() {
scenario "photon mode asks only once, before starting"
RC=0; echo y | MAPOPS_MODE=photon "$BASH" "$REPO/mapops.sh" import > "$FAKE/out" 2>&1 || RC=$?
ok; container photon status running
}

t_ors_only() {
scenario "ORS only"
sed 's/running/exited/' "$FAKE/containers/photon" > "$FAKE/x"; cp "$FAKE/x" "$FAKE/containers/photon"
m import --ors-only -y; ok; container photon status exited; uncalled "compose.* rm "
m up; ok; : > "$FAKE/log"; m import --ors-only -y; ok; has ors/graphs/g new; has nominatim-data/PG old; has photon-data/idx old; serving
uncalled "importer"; uncalled "rm -sf"
MAPOPS_MODE=geocoding m import --ors-only -y; refused
}

t_ors_never_ready_or_crashing() {
scenario "ORS never ready or crashing"
export FAKE_ORS_NEVER=1; m import --ors-only -y; refused; says "not ready after 1 seconds"; says "import --ors-only"
container ors status exited; container ors restart no
m up; refused; says "ors (graph rebuild"; container photon status running
export FAKE_ORS_CRASH=5; m import --ors-only -y; refused; says "keeps crashing"
unset FAKE_ORS_NEVER FAKE_ORS_CRASH; m import --ors-only -y; ok; serving
}

t_unhealthy_geocoding_is_not_a_success() {
scenario "unhealthy geocoding is not a success"
export FAKE_HEALTH=unhealthy; m import -y; unset FAKE_HEALTH; refused; silent "Done \[mode"; says "not working: nominatim photon"
}

t_data_in_a_volume() {
scenario "data in a volume"
export FAKE_VOLUME=both; mkdir "$FAKE/volumes/real-db"; echo old > "$FAKE/volumes/real-db/PG"
rm "$REPO/nominatim-data/PG"
m import -y; ok; absent "$FAKE/volumes/real-db/PG"
export FAKE_VOLUME=import; m import -y; unset FAKE_VOLUME; refused; says "different places"
}

t_update_reuses_the_main_manifest_in_ors_mode() {
scenario "update reuses the main manifest in ors mode"
export MAPOPS_MODE=ors; m update -y; unset MAPOPS_MODE; ok; called "europe/spain-latest"; has ors/graphs/g new
m update europe/andorra -y; ok; called "europe/andorra-latest"
}

t_warm() {
scenario "warm"
m warm; ok; called "exec -u postgres nominatim psql"; called "17071/api"; says "photon: "
called "pg_prewarm(11::regclass, 'buffer')"; called "pg_prewarm(12::regclass, 'read')"
uncalled "pg_prewarm(13"; says "huge: 8 MB, skipped"; called "pg_prewarm(14"
FAKE_AVAILABLE="" m warm; ok; says "up to 1023 MB"
: > "$FAKE/log"; MAPOPS_WARM_LIMIT_MB=0 m warm; ok; uncalled "docker exec"
MAPOPS_WARM_LIMIT_MB=lots m warm; refused
MAPOPS_MODE=photon m warm; ok; : > "$FAKE/log"
MAPOPS_MODE=photon m import -y; ok; uncalled "docker exec"; called "17071/api"
MAPOPS_MODE=ors m warm; refused; says "nothing to load"; uncalled "docker exec"
}

t_a_failed_warm_does_not_fail_the_import() {
scenario "a failed warm does not fail the import"
export FAKE_WARM_FAIL=1; m warm; refused
m import -y; unset FAKE_WARM_FAIL; ok; says "WARNING: the caches"; says "Done \[mode"; serving
}

t_data_that_did_not_reach_the_disk_is_not_started() {
scenario "data that did not reach the disk is not started"
export FAKE_SYNC_FAIL=1; m import -y; unset FAKE_SYNC_FAIL; refused; says "flush"
m up; refused; says "nominatim (import started"
rm "$REPO"/.mapops-import.lock/incomplete-*
export FAKE_SYNC_FAIL=1; m import --ors-only -y; unset FAKE_SYNC_FAIL; refused; container ors status exited
m up; refused; says "ors (graph rebuild"
}

# --- Lock and interruptions --------------------------------------------------

t_leftover_lock_of_the_old_version() {
scenario "leftover lock of the old version"
mkdir "$REPO/.mapops-import.lock"; m up; ok; m up; ok
}

t_one_operation_at_a_time_and_signals_reach_docker() {
scenario "one operation at a time, and signals reach docker"
export FAKE_IMPORT_HOLD=1
"$BASH" "$REPO/mapops.sh" update -y > "$FAKE/first" 2>&1 < /dev/null & pid=$!
wait_for "$FAKE/importing"
[ "$(revived)" = "ors " ] || fail "would come back after a reboot: $(revived)"
for c in up down pack "fetch europe/spain" "restore x" "import -y"; do
    # shellcheck disable=SC2086
    m $c; refused; says "in progress: update since"
done
m status; ok; says "operation in progress"
m warm; ok    # needs no lock
kill -TERM "$pid"; RC=0; wait "$pid" || RC=$?
[ "$RC" -eq 143 ] || fail "SIGTERM gave $RC"
[ -f "$FAKE/import-stopped" ] || fail "compose was not stopped"
called "docker kill photon-importer nominatim-importer"
unset FAKE_IMPORT_HOLD; m up; refused; says "nominatim (import started"
m import -y; ok; serving
}

t_killed_run() {
scenario "killed run"
export FAKE_IMPORT_HOLD=1
"$BASH" "$REPO/mapops.sh" import -y > "$FAKE/first" 2>&1 < /dev/null & pid=$!
wait_for "$FAKE/importing"
{ kill -KILL "$pid"; wait "$pid"; } 2>/dev/null
m up; refused; says "in progress"    # its compose command is still working
m status; says "INTERRUPTED"; says "INCOMPLETE"
unset FAKE_IMPORT_HOLD; released m up; refused; says "did not finish"; says "nominatim (import started"
m import -y; ok; serving
}

t_up_and_down() {
scenario "up and down"
m down; ok; [ -z "$(revived)" ] || fail "would come back after a reboot: $(revived)"
m up; ok; serving
sed 's/running/exited/' "$FAKE/containers/ors" > "$FAKE/x"; mv "$FAKE/x" "$FAKE/containers/ors"
MAPOPS_MODE=geocoding m up; ok; absent "$FAKE/containers/ors"
export FAKE_RM_FAIL=1; m down; unset FAKE_RM_FAIL; refused
}

# --- pack / restore ----------------------------------------------------------

t_pack_and_restore() {
scenario "pack and restore"
B="$REPO/exports/b"
m pack "$B"; ok; serving; absent "$B.partial"
for f in bundle.txt SHA256SUMS nominatim-data.tar.gz photon-data.tar.gz ors-graphs.tar.gz manifest.txt; do [ -f "$B/$f" ] || fail "no $f"; done
case "$(ls -ld "$B")" in drwx------*) ;; *) fail "bundle readable by others" ;; esac
grep -q "ors-graphs openrouteservice/openrouteservice:v10.2.0" "$B/bundle.txt" || fail "image not mapped"
m pack "$B"; refused; says "not an empty directory"; [ -f "$B/SHA256SUMS" ] || fail "damaged the bundle"
echo changed > "$REPO/nominatim-data/PG"; echo extra > "$REPO/photon-data/extra"
echo victim > "$FAKE/victim"; rm "$REPO/maps/manifest.txt"; ln -s "$FAKE/victim" "$REPO/maps/manifest.txt"
m restore "$B" -y; ok; data old; serving; absent "$REPO/photon-data/extra"
[ "$(cat "$FAKE/victim")" = victim ] || fail "wrote through a link"
called "chown -R 1000:1000 $REPO/photon-data"; called "chown -R 1000:1000 $REPO/ors/graphs"; uncalled "chown -R.*nominatim-data"
}

t_a_bad_bundle_never_touches_the_data() {
scenario "a bad bundle never touches the data"
B="$REPO/b"; G="$REPO/good"; m pack "$G"; ok
bundle() { rm -rf "$B"; cp -R "$G" "$B"; : > "$FAKE/log"; }
nothing() { refused; says "$1"; untouched; uncalled "compose.* rm "; }
bundle; echo x >> "$B/photon-data.tar.gz"; m restore "$B" -y; nothing damaged
bundle; rm "$B/SHA256SUMS"; head -c 40 "$G/photon-data.tar.gz" > "$B/photon-data.tar.gz"; m restore "$B" -y; nothing damaged
bundle; rm "$B/nominatim-data.tar.gz"; m restore "$B" -y; nothing "incomplete bundle"
bundle; grep -v photon-data "$G/SHA256SUMS" > "$B/SHA256SUMS"; m restore "$B" -y; nothing "does not cover"
bundle; rm "$B/manifest.txt"; ln -s /etc/passwd "$B/manifest.txt"; m restore "$B" -y; nothing "symbolic links"
bundle; FAKE_ARCH=arm64 m restore "$B" -y; nothing "architectures"
bundle; FAKE_ORS=v11.0.0 m restore "$B" -y; nothing "was packed with"
bundle; FAKE_FREE=0 MAPOPS_MODE=full m restore "$G" -y; ok   # fits in the space it frees
bundle; m restore "$B"; nothing cancelled
ESC="$(printf '\033')"; bundle; rm "$B/SHA256SUMS"; echo "note: ${ESC}[2J" >> "$B/bundle.txt"
m restore "$B"; nothing cancelled; says "note: \[2J"; silent "$ESC"
echo "  x${ESC}[2J" >> "$REPO/maps/manifest.txt"; m status; ok; says "x\[2J"; silent "$ESC"
bundle; rm "$B/SHA256SUMS"; sed 's/^  photon-data [0-9]*$/  photon-data 99999999999/' "$G/bundle.txt" > "$B/bundle.txt"
m restore "$B" -y; nothing "not enough disk"
bundle; mkdir -p "$FAKE/empty/sub"; touch "$FAKE/empty/.gitkeep"; tar czf "$B/photon-data.tar.gz" -C "$FAKE/empty" .
# shellcheck disable=SC2035
(cd "$B" && sha256sum *.txt *.tar.gz > SHA256SUMS); m restore "$B" -y; nothing "no data in it"
bundle; mv "$REPO/ors/config/ors-config.yml" "$FAKE/"; m restore "$B" -y; nothing "ors-config.yml does not exist"
}

t_bundles_of_older_versions() {
scenario "bundles of older versions"
B="$REPO/b"; m pack "$B"; ok; rm "$B/SHA256SUMS"
old_bundle() { printf 'date: x\nmode: full\narch: amd64\nimages:\n  openrouteservice/openrouteservice:%s\n  ghcr.io/junisan/photon:1.3.0\n  mediagis/nominatim:5.3\ncomponents:\n  nominatim-data\n  photon-data\n  ors-graphs\n' "$1" > "$B/bundle.txt"; }
old_bundle v10.2.0; m restore "$B" -y; ok
old_bundle v9.10.0; m restore "$B" -y; refused; says "MAPOPS_ALLOW_IMAGE_MISMATCH"; untouched
MAPOPS_MODE=geocoding m restore "$B" -y; ok
MAPOPS_ALLOW_IMAGE_MISMATCH=1 m restore "$B" -y; ok; says "WARNING: ors-graphs"
}

t_failed_restore() {
scenario "failed restore"
B="$REPO/b"; m pack "$B"; ok
export FAKE_WIPE_FAIL=1; m restore "$B" -y; unset FAKE_WIPE_FAIL
refused; [ -z "$(revived)" ] || fail "would come back after a reboot: $(revived)"
m up; refused; says "restore started"
m restore "$B" -y; ok; serving
export FAKE_SYNC_FAIL=1; m restore "$B" -y; unset FAKE_SYNC_FAIL; refused; says "flush"
m up; refused; says "restore started"
}

t_failed_pack() {
scenario "failed pack"
for f in nominatim-data ors-graphs; do
    FAKE_PACK_FAIL=$f m pack "$REPO/b"; refused; serving; absent "$REPO/b"; absent "$REPO/b.partial"
done
FAKE_STOP_FAIL=1 m pack "$REPO/b"; refused; serving; absent "$REPO/b"
for image in nominatim photon openrouteservice; do
    FAKE_BUILD_FAIL=1 FAKE_MISSING="$image" m pack "$REPO/b"; refused; says "nothing has been changed"
done
FAKE_ORS_NEVER=1 m pack "$REPO/b"; refused; says "ors is not ready"
sed 's/running/restarting/' "$FAKE/containers/photon" > "$FAKE/x"; cp "$FAKE/x" "$FAKE/containers/photon"
: > "$FAKE/log"; m pack "$REPO/b"; refused; says "photon keeps crashing"; uncalled "compose.* stop"; m up; ok
FAKE_STOP_IGNORED=1 m pack "$REPO/b"; refused; says "still running"; absent "$REPO/b"
FAKE_FREE=0 m pack "$REPO/b"; dd if=/dev/zero of="$REPO/nominatim-data/big" bs=1024 count=2000 2>/dev/null
FAKE_FREE=1 m pack "$REPO/c"; refused; says "not enough disk"; serving; uncalled "compose.* stop .*c.partial"
}

# --- Another ORS version -----------------------------------------------------

t_graphs_of_another_ors_version_are_never_deleted() {
scenario "graphs of another ORS version are never deleted"
printf 'status=running\nrestart=always\nrebuild=False\nimage=openrouteservice/openrouteservice:v9.10.0\n' > "$FAKE/containers/ors"
echo v9.10.0 > "$REPO/ors/graphs/version"
m up; refused; says "ors (graphs of version v9.10.0"; says "import --ors-only"
has ors/graphs/g old; container ors image "openrouteservice/openrouteservice:v9.10.0"; container photon status running
m status; ok; says "graphs of version v9.10.0"
m pack "$REPO/b"; refused; says "v9.10.0"; has ors/graphs/g old; uncalled "compose.* stop"
MAPOPS_MODE=geocoding m pack "$REPO/b"; ok; has ors/graphs/g old
m down; ok; absent "$FAKE/containers/ors"    # the version must survive the container
m up; refused; says "graphs of version v9.10.0"; has ors/graphs/g old; container photon status running
FAKE_ORS=v9.10.0 m up; ok; has ors/graphs/g old    # back to the old version
m down; ok; m import --ors-only -y; ok; has ors/graphs/g new; m down; ok; m up; ok; has ors/graphs/g new
MAPOPS_MODE=full m pack "$REPO/v10"; ok
# Another mode removes a stopped ors
printf 'status=exited\nrestart=always\nrebuild=False\nimage=openrouteservice/openrouteservice:v9.10.0\n' > "$FAKE/containers/ors"
MAPOPS_MODE=geocoding m up; ok; absent "$FAKE/containers/ors"; m up; refused; says "graphs of version v9.10.0"
# A restore brings its own version
m restore "$REPO/v10" -y; ok; rm "$FAKE/containers/ors"; m up; ok; has ors/graphs/g new
}

t_ors_without_configuration() {
scenario "ORS without configuration"
rm "$REPO/ors/config/ors-config.yml" "$FAKE/containers/ors"
m up; refused; says "ors-config.yml does not exist"; absent "$FAKE/containers/ors"; container photon status running
MAPOPS_ALLOW_IMAGE_MISMATCH=1 m up; refused; absent "$FAKE/containers/ors"; has ors/graphs/g old
}

t_graphs_of_unknown_origin() {
scenario "graphs of unknown origin"
rm "$FAKE/containers/ors"; m up; refused; says "unknown version"; has ors/graphs/g old; absent "$FAKE/containers/ors"
FAKE_NO_GRAPHS_MOUNT=1 m up; refused; says "unknown version"; absent "$FAKE/containers/ors"
MAPOPS_ALLOW_IMAGE_MISMATCH=1 m up; ok; m down; ok; m up; ok; has ors/graphs/g old
m down; rm -f "$REPO/.mapops-import.lock/version-ors" "$REPO"/ors/graphs/*; touch "$REPO/ors/graphs/.gitkeep"
m up; ok    # a new installation
# Containers can also be removed without this script
rm "$FAKE/containers/ors"; m up; ok
rm -f "$REPO/.mapops-import.lock/version-ors" "$FAKE/containers/ors"; m import --ors-only -y; ok
rm "$FAKE/containers/ors"; m up; ok; has ors/graphs/g new
}

# --- Values that are not what they should ------------------------------------

t_nothing_read_from_outside_runs_as_code() {
scenario "nothing read from outside runs as code"
# shellcheck disable=SC2016
EVIL='a[$(touch${IFS}$FAKE/pwned)]'
for relation in "$EVIL 1 1 x" "1 $EVIL 1 x" "1 1 $EVIL x"; do FAKE_RELATIONS="$relation" m warm; refused; done
FAKE_AVAILABLE="$EVIL" m warm; ok
FAKE_FREE="$EVIL" m import -y; refused; says "could not measure"; untouched
FAKE_FREE="$EVIL" m pack "$REPO/b"; refused; untouched
FAKE_SIZE="$EVIL" m fetch europe/spain; ok
MAPOPS_WARM_LIMIT_MB="$EVIL" m status; refused
MAPOPS_ORS_TIMEOUT="$EVIL" m status; refused
MAPOPS_WARM_LIMIT_MB=08 m warm; ok
m import -y; ok; m pack "$REPO/b"; ok; rm "$REPO/b/SHA256SUMS"
awk -v evil="$EVIL" '/^imported-/ {print $1, evil; next} /^  photon-data [0-9]+$/ {print "  photon-data", evil; next} {print}' \
    "$REPO/b/bundle.txt" > "$FAKE/x"
cp "$FAKE/x" "$REPO/b/bundle.txt"; grep -qF "photon-data $EVIL" "$REPO/b/bundle.txt" || fail "the test does not test anything"
m restore "$REPO/b" -y; ok; m pack "$REPO/c"; ok
absent "$FAKE/pwned"
}

t_photon_mode_keeps_nominatim_until_photon_works() {
scenario "photon mode keeps Nominatim until Photon works"
export MAPOPS_MODE=photon
FAKE_HEALTH=unhealthy m import -y; refused; says "Keeping the Nominatim data"
has nominatim-data/PG new; has photon-data/idx new; m up; ok; container photon status running
}

t_waiting_for_readiness_does_not_condemn_the_data() {
scenario "waiting for readiness does not condemn the data"
export MAPOPS_MODE=geocoding MAPOPS_READY_TIMEOUT=600 FAKE_HEALTH=starting
"$BASH" "$REPO/mapops.sh" import -y > "$FAKE/first" 2>&1 < /dev/null & pid=$!
wait_for "$FAKE/imported"
until grep -q "Waiting for nominatim" "$FAKE/first"; do /bin/sleep 0.1; done
kill -TERM "$pid"; wait "$pid"; unset FAKE_HEALTH
m up; ok; container nominatim status running; container photon status running; has photon-data/idx new
}

t_an_empty_component_is_not_packed() {
scenario "an empty component is not packed"
rm "$REPO/photon-data/idx"; m pack "$REPO/b"; refused; says "no photon-data to pack"; absent "$REPO/b"; container nominatim status running
uncalled "compose.* stop"
}

t_a_partial_directory_of_somebody_else() {
scenario "a partial directory of somebody else"
mkdir "$REPO/b.partial"; echo mine > "$REPO/b.partial/file"
m pack "$REPO/b"; refused; says "move it away"; has b.partial/file mine
mkdir "$REPO/killed.partial"; echo "$REPO/killed.partial" > "$REPO/.mapops-import.lock/partial"
FAKE_DOWNLOAD_FAIL=1 m fetch europe/spain; refused    # does not forget it
m pack "$REPO/c"; ok; absent "$REPO/killed.partial"; has b.partial/file mine
}

t_the_production_project_is_out_of_reach_of_the_importers() {
scenario "the production project is out of reach of the importers"
printf 'COMPOSE_PROJECT_NAME=mapops\nPHOTON_XMX=3g\n' > "$REPO/.env"
m import -y; ok; called "compose -p mapops-import -f .*importer/docker-compose.yml --env-file $REPO/.env up"
uncalled "remove-orphans"
! grep "importer/docker-compose.yml" "$FAKE/log" | grep -qv -- "-p mapops-import" || fail "import compose without its project"
for v in COMPOSE_FILE COMPOSE_ENV_FILES COMPOSE_DISABLE_ENV_FILE COMPOSE_REMOVE_ORPHANS; do
    export "$v=1"; m up; ok; unset "$v"
done
uncalled "polluted"
}

t_services_outside_the_mode_are_reported() {
scenario "services outside the mode are reported"
MAPOPS_MODE=geocoding m up; ok; says "NOTE: ors is running"; container ors status running
MAPOPS_MODE=geocoding m status; ok; says "NOTE: ors is running"
m up; ok; silent "NOTE"
}

t_the_reader_of_the_output_goes_away() {
scenario "the reader of the output goes away"
"$BASH" "$REPO/mapops.sh" pack "$REPO/b" 2>/dev/null < /dev/null | head -n 1 > /dev/null
serving; absent "$REPO/.mapops-import.lock/running"; absent "$REPO/b.partial"
}

t_leftover_workers() {
scenario "leftover workers"
export FAKE_FOREIGN_IMPORTER=1
printf 'status=running\n' > "$FAKE/containers/nominatim-importer"
m import -y; ok; called "docker rm -f nominatim-importer"; m pack "$REPO/b"; ok
printf 'status=running\n' > "$FAKE/containers/photon-importer"; m restore "$REPO/b" -y; ok; absent "$FAKE/containers/photon-importer"
printf 'status=running\n' > "$FAKE/containers/mapops-helper"; m up; refused; says "still working"
printf 'status=exited\n' > "$FAKE/containers/mapops-helper"; m up; ok
}

t_a_signal_kills_the_helper_and_pack_restarts_the_services() {
scenario "a signal kills the helper and pack restarts the services"
export FAKE_HELPER_HOLD=1
"$BASH" "$REPO/mapops.sh" pack "$REPO/b" > "$FAKE/out" 2>&1 < /dev/null & pid=$!
wait_for "$FAKE/packing"; kill -HUP "$pid"; RC=0; wait "$pid" || RC=$?
[ "$RC" -eq 129 ] || fail "SIGHUP gave $RC"
called "docker kill mapops-helper"; serving; absent "$REPO/b"; absent "$REPO/b.partial"
}

t_state_that_cannot_be_written() {
scenario "state that cannot be written"
mkdir -p "$REPO/.mapops-import.lock"; chmod 555 "$REPO/.mapops-import.lock"
if [ "$(id -u)" -ne 0 ]; then m import -y; refused; says "cannot write in"; untouched; fi
chmod 755 "$REPO/.mapops-import.lock"
}

# --- Metrics -----------------------------------------------------------------

t_metrics() {
scenario "metrics"
m fetch europe/spain; ok; absent "$REPO/mapops.prom"
export MAPOPS_METRICS_DIR="$FAKE/prom"; PROM="$MAPOPS_METRICS_DIR"; mkdir -m 755 "$PROM"
m fetch europe/spain; ok
metric 'mapops_operation_in_progress\{operation="fetch"\} 0'
metric 'mapops_last_operation_success\{operation="fetch"\} 1'
! grep -q '^mapops_map_timestamp' "$PROM/mapops.prom" || fail "a downloaded map is not an imported map"
m import -y; ok
metric 'mapops_map_timestamp_seconds\{map="map"\} [0-9]{10}'; metric 'mapops_map_timestamp_seconds\{map="ors"\} [0-9]{10}'
case "$(ls -l "$PROM/mapops.prom")" in -rw-r--r--*) ;; *) fail "wrong mode" ;; esac
FAKE_IMPORT_FAIL=1 m import -y; refused
metric 'mapops_operation_in_progress\{operation="import"\} 0'
metric 'mapops_last_operation_success\{operation="import"\} 0'
metric 'mapops_last_success_timestamp_seconds\{operation="import"\} [0-9]{10}'
metric 'mapops_last_operation_success\{operation="fetch"\} 1'
metric 'mapops_last_failure_timestamp_seconds\{operation="import"\} [0-9]{10}'
! grep -q 'last_failure.*fetch' "$PROM/mapops.prom" || fail "a success recorded as a failure"
m fetch europe/spain; ok; metric 'mapops_last_failure_timestamp_seconds\{operation="import"\} [0-9]{10}'
metric 'mapops_operation_start_timestamp_seconds [0-9]{10}'
[ "$(grep -c '^mapops_operation_in_progress' "$PROM/mapops.prom")" = 1 ] || fail "more than one operation"
[ "$(grep -c '^# TYPE' "$PROM/mapops.prom")" = 6 ] || fail "TYPE lines"
m import -y; m pack "$REPO/b"; ok
case "$(ls -l "$PROM/mapops.prom")" in -rw-r--r--*) ;; *) fail "wrong mode after pack" ;; esac
m restore "$REPO/b" -y; ok; metric 'mapops_last_operation_success\{operation="restore"\} 1'
}

t_metrics_never_break_an_operation() {
scenario "metrics never break an operation"
PROM="$FAKE/prom"; export MAPOPS_METRICS_DIR="$PROM"; mkdir -m 755 "$PROM"
echo victim > "$FAKE/victim"; ln -s "$FAKE/victim" "$PROM/mapops.prom"
m fetch europe/spain; ok; [ "$(cat "$FAKE/victim")" = victim ] || fail "wrote through a link"
[ ! -L "$PROM/mapops.prom" ] || fail "still a link"
[ "$(ls -A "$PROM")" = mapops.prom ] || fail "leftovers: $(ls -A "$PROM")"
MAPOPS_METRICS_DIR="$FAKE/missing" m fetch europe/spain; ok; says "could not write metrics"
[ "$(id -u)" -eq 0 ] || { MAPOPS_METRICS_DIR=/usr m fetch europe/spain; ok; says "belong to the user"; }
rm "$PROM/mapops.prom"
for mode in 775 757; do chmod "$mode" "$PROM"; m fetch europe/spain; ok; says "not be writable by group"; absent "$PROM/mapops.prom"; done
chmod 755 "$PROM"; m fetch europe/spain; ok; [ -f "$PROM/mapops.prom" ] || fail "no metrics"
if [ "$(id -u)" -eq 0 ]; then
    rm "$PROM/mapops.prom"; "$REAL_CHOWN" 65534 "$PROM"
    m fetch europe/spain; ok; says "belong to the user"; absent "$PROM/mapops.prom"
    "$REAL_CHOWN" 0 "$PROM"; m fetch europe/spain; ok
fi
rm "$PROM/mapops.prom"; mkdir "$PROM/mapops.prom"; m fetch europe/spain; ok; says "could not write metrics"
if [ "$(id -u)" -ne 0 ]; then
    rm -r "$PROM/mapops.prom"; chmod 555 "$PROM"; m fetch europe/spain; ok; says "could not write metrics"; chmod 755 "$PROM"
fi
unset MAPOPS_METRICS_DIR
}

t_a_cancelled_operation_is_not_a_failure() {
scenario "a cancelled operation is not a failure"
PROM="$FAKE/prom"; export MAPOPS_METRICS_DIR="$PROM"; mkdir -m 755 "$PROM"; m pack "$REPO/b"; ok
for c in import "restore $REPO/b" update; do
    # shellcheck disable=SC2086
    m $c; refused; says "cancelled"
done
# A signal while it waits for the answer is a "no" too
mkfifo "$FAKE/keyboard"
"$BASH" "$REPO/mapops.sh" import > "$FAKE/out" 2>&1 < "$FAKE/keyboard" & pid=$!
exec 8> "$FAKE/keyboard"
until grep -q "Continue?" "$FAKE/out" || grep -q "WARNING .mode" "$FAKE/out"; do /bin/sleep 0.1; done
/bin/sleep 0.5; kill -TERM "$pid"; RC=0; wait "$pid" || RC=$?; exec 8>&-
[ "$RC" -eq 143 ] || fail "SIGTERM gave $RC"
! grep -qE '^mapops_last_[a-z_]*.operation="(import|restore|update)"' "$PROM/mapops.prom" || fail "recorded a result"
metric 'mapops_operation_in_progress\{operation="import"\} 0'; metric 'mapops_last_operation_success\{operation="pack"\} 1'
untouched
# After a "yes" a failure is a failure
RC=0; echo y | FAKE_IMPORT_FAIL=1 "$BASH" "$REPO/mapops.sh" import > "$FAKE/out" 2>&1 || RC=$?
refused; metric 'mapops_last_operation_success\{operation="import"\} 0'
}

t_a_killed_run_stays_in_progress_in_the_metrics() {
scenario "a killed run stays in progress in the metrics"
export MAPOPS_METRICS_DIR="$FAKE/prom" FAKE_IMPORT_HOLD=1; PROM="$MAPOPS_METRICS_DIR"; mkdir -m 755 "$PROM"
"$BASH" "$REPO/mapops.sh" import -y > "$FAKE/first" 2>&1 < /dev/null & pid=$!
wait_for "$FAKE/importing"
{ kill -KILL "$pid"; wait "$pid"; } 2>/dev/null
metric 'mapops_operation_in_progress\{operation="import"\} 1'
unset FAKE_IMPORT_HOLD; released m up; metric 'mapops_operation_in_progress\{operation="import"\} 0'; metric 'mapops_last_operation_success\{operation="import"\} 0'
unset MAPOPS_METRICS_DIR
}

# --- Runner ------------------------------------------------------------------

if [ "${1:-}" = --run ]; then
    NAME="$3"
    mkdir "$WORK/$NAME"
    "$NAME" > "$WORK/$NAME/result" 2>&1
    [ -s "$WORK/$NAME/result" ] || [ "$FAILED" -gt 0 ] || exit 0
    # Any output is a failure: scenarios are silent when all goes well
    cat "$WORK/$NAME/result"
    echo "$NAME" >> "$WORK/failed"
    exit 0
fi

write_fakes
# shellcheck disable=SC2046
[ "$#" -gt 0 ] || set -- $(declare -F | sed -n 's/^declare -f \(t_.*\)/\1/p')
printf '%s\n' "$@" | xargs -n 1 -P "$JOBS" "$BASH" "$0" --run "$WORK"
echo
if [ -f "$WORK/failed" ]; then echo "$(grep -c . "$WORK/failed") of $# scenarios failed"; exit 1; fi
echo "All checks passed ($# scenarios, bash $BASH_VERSION)"
