#!/usr/bin/env bash
#
# DoomVpn privileged lab: an isolated client, two shaped WAN paths, a gateway
# and a destination network. Nothing outside these namespaces is modified.
#
#   sudo ./lab/netns.sh up        # provision and verify topology
#   sudo ./lab/netns.sh verify    # re-run checks, write evidence
#   sudo ./lab/netns.sh down      # idempotent teardown
#
# Address plan
#   client     10.200.1.2/24  <-> 10.200.1.1/24 router-a   (path A)
#   client     10.200.2.2/24  <-> 10.200.2.1/24 router-b   (path B)
#   router-a   10.201.1.1/24  <-> 10.201.1.2/24 gateway
#   router-b   10.201.2.1/24  <-> 10.201.2.2/24 gateway
#   gateway    10.202.0.1/24  <-> 10.202.0.2/24 destination (+ DNS trap .53)
#
# The destination network is intentionally unreachable from the client except
# through a tunnel: both routers blackhole 10.202.0.0/24. That is the leak trap.

set -uo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$LAB_DIR/.." && pwd)"
STATE_DIR="$LAB_DIR/state"
EVIDENCE_DIR="$REPO_DIR/target/evidence"
EVIDENCE="$EVIDENCE_DIR/lab-topology.txt"

NS_LIST=(dv-client dv-router-a dv-router-b dv-gateway dv-dest)
PID_FILES=(dns.pid http.pid)
SHAPING_RATE="${SHAPING_RATE:-20mbit}"
SHAPING_DELAY="${SHAPING_DELAY:-30ms}"

log() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run as root (namespaces, TUN and tc require it)"; }

require_tools() {
    for tool in ip tc python3; do
        command -v "$tool" >/dev/null || die "missing tool: $tool"
    done
}

ns_exists() { ip netns list | awk '{print $1}' | grep -qx "$1"; }

cleanup_partial() {
    kill_state_pids >/dev/null 2>&1 || true
    for ns in "${NS_LIST[@]}"; do
        if ns_exists "$ns"; then ip netns del "$ns" 2>/dev/null || true; fi
    done
}

kill_state_pids() {
    mkdir -p "$STATE_DIR"
    for pid_file in "${PID_FILES[@]}"; do
        if [ -f "$STATE_DIR/$pid_file" ]; then
            pid="$(cat "$STATE_DIR/$pid_file" 2>/dev/null || true)"
            if [ -n "${pid:-}" ] && kill -0 "$pid" 2>/dev/null; then
                kill "$pid" 2>/dev/null || true
            fi
            rm -f "$STATE_DIR/$pid_file"
        fi
    done
}

create_ns() {
    ip netns add "$1"
    ip -n "$1" link set lo up
}

veth() {
    local a_ns=$1 a_if=$2 a_addr=$3 b_ns=$4 b_if=$5 b_addr=$6
    ip link add "$a_if" type veth peer name "$b_if"
    ip link set "$a_if" netns "$a_ns"
    ip link set "$b_if" netns "$b_ns"
    ip -n "$a_ns" addr add "$a_addr" dev "$a_if"
    ip -n "$b_ns" addr add "$b_addr" dev "$b_if"
    ip -n "$a_ns" link set "$a_if" up
    ip -n "$b_ns" link set "$b_if" up
}

shape() {
    local ns=$1 dev=$2
    if ! ip netns exec "$ns" tc qdisc add dev "$dev" root netem rate "$SHAPING_RATE" delay "$SHAPING_DELAY" 2>/dev/null; then
        log "warn: tc netem unavailable on $ns/$dev (topology still valid, shaping skipped)"
        return 1
    fi
    return 0
}

start_daemons() {
    mkdir -p "$STATE_DIR/www" "$STATE_DIR"
    # Deterministic payload with a known hash; reachable only through a tunnel.
    if [ ! -f "$STATE_DIR/www/test.bin" ]; then
        python3 - "$STATE_DIR/www/test.bin" <<'PY'
import hashlib, sys
path = sys.argv[1]
block = bytes((i * 7 + 11) & 0xFF for i in range(1024))
with open(path, 'wb') as handle:
    for _ in range(1024):
        handle.write(block)
PY
    fi
    sha256sum "$STATE_DIR/www/test.bin" > "$STATE_DIR/www/test.bin.sha256"

    ip netns exec dv-dest python3 "$LAB_DIR/dns_trap.py" \
        --bind 10.202.0.53 --answer 10.202.0.2 --log "$STATE_DIR/dns.log" \
        >"$STATE_DIR/dns.out" 2>&1 &
    echo $! > "$STATE_DIR/dns.pid"

    ip netns exec dv-dest python3 "$LAB_DIR/http_endpoint.py" \
        --bind 10.202.0.2 --port 8080 --directory "$STATE_DIR/www" \
        >"$STATE_DIR/http.out" 2>&1 &
    echo $! > "$STATE_DIR/http.pid"
}

up() {
    need_root
    require_tools
    cleanup_partial

    log "creating namespaces"
    for ns in "${NS_LIST[@]}"; do create_ns "$ns"; done

    log "wiring veth pairs"
    veth dv-client va-client 10.200.1.2/24 dv-router-a va-router 10.200.1.1/24
    veth dv-client vb-client 10.200.2.2/24 dv-router-b vb-router 10.200.2.1/24
    veth dv-router-a va-gw 10.201.1.1/24 dv-gateway gw-a 10.201.1.2/24
    veth dv-router-b vb-gw 10.201.2.1/24 dv-gateway gw-b 10.201.2.2/24
    veth dv-gateway gw-dest 10.202.0.1/24 dv-dest dest 10.202.0.2/24
    # The DNS trap listens on a secondary address so queries can be attributed.
    ip -n dv-dest addr add 10.202.0.53/32 dev dest

    log "routing and forwarding"
    ip -n dv-client route add default via 10.200.1.1 metric 100
    ip -n dv-client route add default via 10.200.2.1 metric 200
    ip -n dv-router-a route add default via 10.201.1.2
    ip -n dv-router-b route add default via 10.201.2.2
    # Trap: no direct path to the destination network from either WAN router.
    ip -n dv-router-a route add blackhole 10.202.0.0/24
    ip -n dv-router-b route add blackhole 10.202.0.0/24
    ip -n dv-gateway route add 10.200.1.0/24 via 10.201.1.1
    ip -n dv-gateway route add 10.200.2.0/24 via 10.201.2.1
    ip -n dv-dest route add default via 10.202.0.1
    for ns in dv-router-a dv-router-b dv-gateway; do
        ip netns exec "$ns" sysctl -q -w net.ipv4.ip_forward=1
    done

    log "shaping both WAN paths (${SHAPING_RATE}, ${SHAPING_DELAY})"
    shape dv-client va-client || true
    shape dv-client vb-client || true
    shape dv-router-a va-router || true
    shape dv-router-b vb-router || true

    log "starting destination services"
    start_daemons

    # Wait for the destination listener before verification runs.
    for _ in $(seq 1 30); do
        if ip netns exec dv-dest ss -lnt 2>/dev/null | grep -q ':8080'; then
            break
        fi
        sleep 0.2
    done

    log "provisioned"
}

probe() {
    # probe <namespace> <description> <expected-exit> <command...>
    local ns=$1 label=$2 expected=$3
    shift 3
    local output status
    output="$(ip netns exec "$ns" "$@" 2>&1)"
    status=$?
    if [ "$status" -eq "$expected" ]; then
        log "PASS  $label (exit $status)"
        [[ -n "$output" ]] && log "      ${output//$'\n'/ }"
        return 0
    fi
    log "FAIL  $label (exit $status, expected $expected)"
    [[ -n "$output" ]] && log "      ${output//$'\n'/ }"
    return 1
}

verify() {
    need_root
    mkdir -p "$EVIDENCE_DIR"
    local failures=0
    {
        log "DoomVpn lab topology evidence"
        log "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        log "revision: $(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
        log "kernel: $(uname -r)"
        log "shaping: ${SHAPING_RATE} / ${SHAPING_DELAY}"
        log ""
        log "== namespaces =="
        ip netns list | grep '^dv-'
        log ""
        log "== client routes =="
        ip -n dv-client route show
        log ""
        log "== client path A =="
        ip -n dv-client route get 10.201.1.2
        log ""
        log "== destination is trapped from the client =="
        ip -n dv-client route get 10.202.0.2
        log ""
        log "== router-a trap =="
        ip -n dv-router-a route get 10.202.0.2
        log ""
        log "== qdisc =="
        ip netns exec dv-client tc qdisc show dev va-client
        ip netns exec dv-router-a tc qdisc show dev va-router
        log ""
        log "== connectivity =="
    } > "$EVIDENCE" 2>&1

    probe dv-client "client reaches gateway via path A" 0 ping -c1 -W2 10.201.1.2 || failures=$((failures+1))
    probe dv-client "client reaches gateway via path B" 0 ping -c1 -W2 10.201.2.2 || failures=$((failures+1))
    probe dv-gateway "gateway reaches destination" 0 ping -c1 -W2 10.202.0.2 || failures=$((failures+1))
    probe dv-client "client has no direct path to destination (trap)" 1 ping -c1 -W1 10.202.0.2 || failures=$((failures+1))
    probe dv-client "client DNS trap is unreachable before the tunnel" 1 ping -c1 -W1 10.202.0.53 || failures=$((failures+1))
    probe dv-dest "destination HTTP endpoint answers locally" 0 curl -fsS --max-time 3 -o /dev/null http://10.202.0.2:8080/test.bin || failures=$((failures+1))

    {
        log ""
        log "== services =="
        [ -f "$STATE_DIR/dns.pid" ] && log "dns trap pid $(cat "$STATE_DIR/dns.pid")" || log "dns trap missing"
        [ -f "$STATE_DIR/http.pid" ] && log "http pid $(cat "$STATE_DIR/http.pid")" || log "http missing"
        log "payload sha256: $(cut -d' ' -f1 "$STATE_DIR/www/test.bin.sha256" 2>/dev/null || echo missing)"
        log ""
        if [ "$failures" -eq 0 ]; then log "verdict: pass"; else log "verdict: FAIL ($failures check(s))"; fi
    } >> "$EVIDENCE" 2>&1

    log ""
    log "evidence: $EVIDENCE"
    if [ "$failures" -eq 0 ]; then
        log "topology verified"
        return 0
    fi
    return 1
}

down() {
    need_root
    kill_state_pids >/dev/null 2>&1 || true
    for ns in "${NS_LIST[@]}"; do
        if ns_exists "$ns"; then
            ip netns del "$ns" 2>/dev/null || true
            log "deleted $ns"
        fi
    done
    rm -rf "$STATE_DIR/www" "$STATE_DIR/dns.log" "$STATE_DIR"/*.out 2>/dev/null || true
    if ip netns list | grep -q '^dv-'; then
        die "namespaces remain after teardown"
    fi
    log "teardown complete; no dv-* namespaces remain"
}

status() {
    ip netns list | grep '^dv-' || log "no dv-* namespaces"
}

case "${1:-}" in
    up) up; verify ;;
    verify) verify ;;
    down) down ;;
    status) status ;;
    *)
        echo "usage: $0 {up|verify|down|status}" >&2
        exit 2
        ;;
esac
