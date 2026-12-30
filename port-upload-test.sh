#!/usr/bin/env bash
#
# port-upload-test — compare upload throughput across multiple server ports.
#
# Some ports get throttled by the carrier while others on the same host stay
# clean. This finds out which, by uploading the same payload to each port and
# comparing the measured rates.
#
# Licensed under the MIT License. See LICENSE.

set -uo pipefail

VERSION="0.1.0"

HOST=""
PORTS=""
SIZE_MB=5
RUNS=3
SCHEME="https"
PATH_SUFFIX="/"
TIMEOUT=30
INSECURE=0

die() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

usage() {
    cat <<EOF
port-upload-test $VERSION

Compare upload throughput across several ports on one host, to find out which
ports are being throttled.

USAGE
    $(basename "$0") -H HOST -p PORT[,PORT...] [OPTIONS]

REQUIRED
    -H HOST         Hostname or IP to test against.
    -p PORTS        Comma-separated ports, e.g. 443,8080,2083

OPTIONS
    -s SIZE_MB      Payload size per run, in MB. Default: $SIZE_MB
    -n RUNS         Runs per port; the median is reported. Default: $RUNS
    -S SCHEME       http or https. Default: $SCHEME
    -u PATH         Request path. Default: $PATH_SUFFIX
    -t SECONDS      Per-run timeout. Default: $TIMEOUT
    -k              Do not verify TLS certificates.
    -h              Show this help.

EXAMPLES
    # Which of these three ports is slow?
    $(basename "$0") -H example.com -p 443,8080,2083

    # Heavier payload, more runs, self-signed certificate
    $(basename "$0") -H 10.0.0.5 -p 443,8443 -s 20 -n 5 -k

HOW IT WORKS
    Uploads the same random payload to each port with curl and records the
    upload rate curl reports. Runs are repeated and the median is kept, so one
    unlucky run does not decide the result.

    The endpoint does not have to accept the upload. An HTTP error is fine: the
    bytes still had to cross the network to get there. Only a connection
    failure counts as a failure.

REQUIREMENTS
    bash 4+, curl, and one of: shuf, head+/dev/urandom
EOF
}

while getopts ":H:p:s:n:S:u:t:kh" opt; do
    case "$opt" in
        H) HOST="$OPTARG" ;;
        p) PORTS="$OPTARG" ;;
        s) SIZE_MB="$OPTARG" ;;
        n) RUNS="$OPTARG" ;;
        S) SCHEME="$OPTARG" ;;
        u) PATH_SUFFIX="$OPTARG" ;;
        t) TIMEOUT="$OPTARG" ;;
        k) INSECURE=1 ;;
        h) usage; exit 0 ;;
        :) die "option -$OPTARG needs a value (try -h)" ;;
        \?) die "unknown option -$OPTARG (try -h)" ;;
    esac
done

[ -n "$HOST" ] || { usage >&2; exit 2; }
[ -n "$PORTS" ] || die "no ports given (-p). Try -h"

command -v curl >/dev/null 2>&1 || die "curl is not installed"

case "$SCHEME" in
    http|https) ;;
    *) die "scheme must be http or https, got '$SCHEME'" ;;
esac

[[ "$SIZE_MB" =~ ^[0-9]+$ ]] && [ "$SIZE_MB" -gt 0 ] || die "-s must be a positive whole number"
[[ "$RUNS" =~ ^[0-9]+$ ]] && [ "$RUNS" -gt 0 ] || die "-n must be a positive whole number"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] && [ "$TIMEOUT" -gt 0 ] || die "-t must be a positive whole number"

PAYLOAD="$(mktemp)" || die "could not create a temporary file"
cleanup() { rm -f "$PAYLOAD"; }
trap cleanup EXIT INT TERM

printf 'Building a %s MB payload... ' "$SIZE_MB" >&2
if ! head -c "$((SIZE_MB * 1024 * 1024))" /dev/urandom > "$PAYLOAD" 2>/dev/null; then
    die "could not read /dev/urandom"
fi
printf 'done\n\n' >&2

# median of the values on stdin, one per line
median() {
    sort -n | awk '
        { v[NR] = $1 }
        END {
            if (NR == 0) { print 0; exit }
            if (NR % 2) { print v[(NR + 1) / 2] }
            else { print (v[NR / 2] + v[NR / 2 + 1]) / 2 }
        }'
}

# one upload; prints bytes/second, or nothing if the connection failed
run_once() {
    local port="$1"
    local url="$SCHEME://$HOST:$port$PATH_SUFFIX"
    local -a opts=(
        --silent --output /dev/null
        --write-out '%{speed_upload}'
        --max-time "$TIMEOUT"
        --connect-timeout 10
        --upload-file "$PAYLOAD"
    )
    [ "$INSECURE" -eq 1 ] && opts+=(--insecure)

    local speed exit_code
    speed="$(curl "${opts[@]}" "$url" 2>/dev/null)"
    exit_code=$?

    # 22/52/56 mean the server answered badly but the bytes did travel.
    case "$exit_code" in
        0|22|52|56) printf '%s\n' "${speed%%.*}" ;;
        *) return 1 ;;
    esac
}

printf 'host:    %s\n' "$HOST"
printf 'ports:   %s\n' "$PORTS"
printf 'payload: %s MB x %s runs\n\n' "$SIZE_MB" "$RUNS"

declare -A RESULT
BEST=0

IFS=',' read -ra PORT_LIST <<< "$PORTS"

for port in "${PORT_LIST[@]}"; do
    port="${port// /}"
    [ -n "$port" ] || continue

    if ! [[ "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
        printf 'port %-6s skipped: not a valid port number\n' "$port" >&2
        RESULT[$port]="-1"
        continue
    fi

    printf 'testing port %-6s' "$port" >&2
    samples=""
    failures=0

    for ((i = 0; i < RUNS; i++)); do
        if s="$(run_once "$port")" && [ -n "$s" ] && [ "$s" -gt 0 ] 2>/dev/null; then
            samples+="$s"$'\n'
            printf '.' >&2
        else
            failures=$((failures + 1))
            printf 'x' >&2
        fi
    done

    if [ -z "$samples" ]; then
        printf ' unreachable\n' >&2
        RESULT[$port]="-1"
        continue
    fi

    med="$(printf '%s' "$samples" | median)"
    med="${med%%.*}"
    RESULT[$port]="$med"
    [ "$med" -gt "$BEST" ] && BEST="$med"

    printf ' %s KB/s' "$((med / 1024))" >&2
    [ "$failures" -gt 0 ] && printf ' (%s run(s) failed)' "$failures" >&2
    printf '\n' >&2
done

printf '\n'
printf '%-8s %14s %9s   %s\n' "PORT" "UPLOAD" "VS BEST" "VERDICT"
printf '%-8s %14s %9s   %s\n' "----" "------" "-------" "-------"

for port in "${PORT_LIST[@]}"; do
    port="${port// /}"
    [ -n "$port" ] || continue

    speed="${RESULT[$port]:--1}"

    if [ "$speed" = "-1" ]; then
        printf '%-8s %12s %10s   %s\n' "$port" "-" "-" "unreachable"
        continue
    fi

    kbs="$((speed / 1024))"

    if [ "$BEST" -gt 0 ]; then
        pct="$((speed * 100 / BEST))"
    else
        pct=0
    fi

    if [ "$pct" -ge 90 ]; then
        verdict="clean"
    elif [ "$pct" -ge 70 ]; then
        verdict="slightly slower"
    elif [ "$pct" -ge 40 ]; then
        verdict="throttled"
    else
        verdict="heavily throttled"
    fi

    printf '%-8s %9s KB/s %9s%%   %s\n' "$port" "$kbs" "$pct" "$verdict"
done

printf '\n'

if [ "$BEST" -eq 0 ]; then
    printf 'No port could be reached. Check the host, the scheme (-S) and your network.\n'
    exit 1
fi

printf 'Rates are medians of %s run(s). "VS BEST" compares each port with the\n' "$RUNS"
printf 'fastest one in this test, not with your line speed.\n'
