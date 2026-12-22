#!/usr/bin/env bash
#
# Checks of the running stack for ci.yml, with the Andorra extract loaded: the
# same calls its consumers make. A 200 is not enough: a broken service can give
# one with an empty result, so each answer must contain real data.

set -euo pipefail

# check <url> <jq condition> [JSON body for a POST]
# Retries for a minute: after a start the health check passes before every
# worker can serve a real query. Shows the last answer when it gives up.
check() {
    local url="$1" condition="$2" data="${3:-}" resp="" args=(-sS -H 'Accept-Language: es')
    [ -z "$data" ] || args+=(-H 'Content-Type: application/json' -d "$data")
    for _ in $(seq 1 12); do
        resp="$(curl "${args[@]}" "$url" 2>&1)" || true
        if jq -e "$condition" <<< "$resp" >/dev/null 2>&1; then echo "OK: $url"; return 0; fi
        sleep 5
    done
    echo "FAILED: $url ($condition)"
    echo "last answer: ${resp:0:1000}"
    return 1
}

healthy() {
    for _ in $(seq 1 60); do
        if [ "$(docker inspect -f '{{.State.Health.Status}}' "$1")" = healthy ]; then echo "OK: $1 is healthy"; return 0; fi
        sleep 5
    done
    echo "FAILED: $1 is not healthy"
    docker logs --tail 50 "$1"
    return 1
}

BUSYBOX=busybox:1.37.0-musl

# reachable <host> <port>, as another container on the shared network sees it
reachable() {
    docker run --rm --network mapops "$BUSYBOX" nc -z -w 3 "$1" "$2"
}

# only_port <container> <port>: nothing else listens beyond loopback
only_port() {
    local ports extra
    ports="$(docker run --rm --network "container:$1" "$BUSYBOX" netstat -ltn \
        | awk '/^tcp/ { sub(/^::ffff:/, "", $4); if ($4 !~ /^(127\.|::1:)/) { sub(/.*:/, "", $4); print $4 } }' \
        | sort -u)"
    grep -qx "$2" <<< "$ports" || { echo "FAILED: $1 does not listen on $2"; return 1; }
    extra="$(grep -vx "$2" <<< "$ports" || true)"
    # Java's local management agent takes a random port in ORS. It hangs up on
    # any other host without a word; only one port that does so is accepted
    if [ "$1" = ors ] && [[ "$extra" =~ ^[0-9]+$ ]] && hangs_up "$1" "$extra"; then
        echo "OK: ors:$extra hangs up on other hosts"
        extra=""
    fi
    [ -z "$extra" ] || { echo "FAILED: $1 also listens on: ${extra//$'\n'/ }"; return 1; }
    echo "OK: $1 only offers port $2"
}

# hangs_up <host> <port>: it closes the connection, with no answer, on a
# client that greets it in its own protocol (Java RMI)
hangs_up() {
    local answer
    answer="$(docker run --rm --network mapops "$BUSYBOX" \
        sh -c "printf 'JRMI\\0\\2K' | (timeout 5 nc $1 $2; echo exit \$?)" | tr -d '\0')"
    # Any answer would come before "exit"; 143 is the timeout: still connected
    [[ "$answer" =~ ^exit\ [01]$ ]]
}

for service in nominatim photon ors; do healthy "$service"; done

NOMINATIM=http://localhost:17070 PHOTON=http://localhost:17071 ORS=http://localhost:17072/ors/v2
A='[1.5218,42.5063]' B='[1.5341,42.5100]'
check "$NOMINATIM/search?q=Andorra&format=json&limit=5&addressdetails=1" '.[0].display_name | length > 0'
check "$NOMINATIM/reverse?lat=42.5063&lon=1.5218&format=json&addressdetails=1" '.display_name | length > 0'
check "$PHOTON/api?q=Meritxell&lang=es&limit=5" '.features[0].properties.name | length > 0'
check "$ORS/health" '.status == "ready"'
check "$ORS/directions/driving-car" '.routes[0].summary.distance > 0' "{\"coordinates\":[$A,$B]}"
check "$ORS/directions/driving-car/geojson" \
    '.features[0] | (.geometry.coordinates | length > 1) and .properties.summary.duration > 0' \
    "{\"coordinates\":[$A,$B],\"instructions\":false}"
check "$ORS/directions/driving-car?start=1.5218,42.5063&end=1.5341,42.5100" '.features[0].properties.summary.distance > 0'
check "$ORS/matrix/driving-car" '.distances[0][1] > 0 and .durations[1][0] > 0' \
    "{\"locations\":[$A,$B],\"metrics\":[\"distance\",\"duration\"]}"

# Only the APIs may be reachable. The first call proves that the probe works
reachable nominatim 8080 || { echo "FAILED: nominatim:8080 is not reachable from the mapops network"; exit 1; }
only_port nominatim 8080
only_port photon 2322
only_port ors 8082
for target in nominatim:5432 ors:9001; do
    if reachable "${target%:*}" "${target#*:}"; then echo "FAILED: $target is reachable from the mapops network"; exit 1; fi
    echo "OK: $target is closed"
done
