#!/usr/bin/env bash
# Health check + auto-restart for the wired uplink "有線連線 1" on eno1.
# Catches the case where a rogue DHCP server (192.168.31.x) hands out a lease
# whose gateway later disappears, leaving the PC with no internet until the
# connection is restarted.
set -u

CON_NAME="有線連線 1"
LOG_TAG="ethernet-healthcheck"

IFACE="${IFACE:-eno1}"
# Address prefix the real router (192.168.0.1) hands out. A lease outside it
# means we got one from the wrong DHCP server.
EXPECTED_PREFIX="${EXPECTED_PREFIX:-192.168.0.}"
# Hosts used to tell "router down" apart from "internet down".
INTERNET_HOSTS=(1.1.1.1 8.8.8.8)

# Restart only after this many consecutive failed runs (timer runs every
# minute), and never more often than once per RESTART_COOLDOWN seconds.
FAIL_THRESHOLD=2
RESTART_COOLDOWN=300

STATE_DIR="/run/ethernet-healthcheck"
FAIL_FILE="$STATE_DIR/fails"
LAST_RESTART_FILE="$STATE_DIR/last_restart"

NMCLI_WAIT=30

log() { logger -t "$LOG_TAG" -- "$*"; echo "$(date '+%F %T') $*"; }

gateway() {
    ip -4 route show default dev "$IFACE" 2>/dev/null | awk '{ print $3; exit }'
}

can_ping() {
    ping -c3 -W1 -i0.3 -I "$IFACE" "$1" >/dev/null 2>&1
}

internet_ok() {
    local h
    for h in "${INTERNET_HOSTS[@]}"; do
        can_ping "$h" && return 0
    done
    return 1
}

# Returns 0 healthy, 1 unhealthy (restart may help), 2 not fixable by a
# restart (no cable / upstream internet down) — logged but left alone.
check() {
    local flags addr gw
    flags=$(ip link show "$IFACE" 2>/dev/null | head -1)
    if [[ -z "$flags" || "$flags" == *"NO-CARRIER"* ]]; then
        log "WARN: $IFACE has no carrier (cable/router down) — nothing to restart"
        return 2
    fi

    addr=$(ip -4 -o addr show "$IFACE" 2>/dev/null | awk '{ print $4; exit }')
    if [[ -z "$addr" ]]; then
        log "FAIL: $IFACE has no IPv4 address"
        return 1
    fi
    if [[ "$addr" != "$EXPECTED_PREFIX"* ]]; then
        log "FAIL: $IFACE has unexpected address $addr (expected ${EXPECTED_PREFIX}x) — wrong DHCP server"
        return 1
    fi

    gw=$(gateway)
    if [[ -z "$gw" ]]; then
        log "FAIL: no default route via $IFACE"
        return 1
    fi
    if ! can_ping "$gw"; then
        log "FAIL: gateway $gw unreachable"
        return 1
    fi

    if ! internet_ok; then
        log "WARN: gateway $gw reachable but internet down (upstream issue) — not restarting"
        return 2
    fi
    return 0
}

restart_connection() {
    log "Restarting $CON_NAME"
    nmcli -w "$NMCLI_WAIT" connection down "$CON_NAME" >/dev/null 2>&1
    sleep 2
    if ! nmcli -w "$NMCLI_WAIT" connection up "$CON_NAME" >/dev/null 2>&1; then
        log "FAIL: could not bring $CON_NAME up"
        return 1
    fi
    sleep 5
}

# ---- main ----
mkdir -p "$STATE_DIR"
fails=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)

check
rc=$?

if [[ $rc -ne 1 ]]; then
    [[ $fails -gt 0 && $rc -eq 0 ]] && log "Healthy again after $fails failed check(s)"
    echo 0 > "$FAIL_FILE"
    exit 0
fi

fails=$((fails + 1))
echo "$fails" > "$FAIL_FILE"
if [[ $fails -lt $FAIL_THRESHOLD ]]; then
    log "Unhealthy ($fails/$FAIL_THRESHOLD) — will restart if it persists"
    exit 0
fi

now=$(date +%s)
last=$(cat "$LAST_RESTART_FILE" 2>/dev/null || echo 0)
if (( now - last < RESTART_COOLDOWN )); then
    log "Unhealthy but restarted $((now - last))s ago — waiting for cooldown"
    exit 0
fi

echo "$now" > "$LAST_RESTART_FILE"
restart_connection

if check; then
    log "Recovery successful"
    echo 0 > "$FAIL_FILE"
    exit 0
fi
log "Still unhealthy after restart — will retry after cooldown"
exit 1
