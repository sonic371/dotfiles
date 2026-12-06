#!/usr/bin/env bash
# Health check + auto-restart for NetworkManager hotspot "Hotspot-1"
set -u

CON_NAME="Hotspot-1"
LOG_TAG="hotspot-healthcheck"

# Last known-good copy of the NM keyfile, refreshed on every healthy run and
# restored instead of rebuilding from the fallback defaults below.
STATE_DIR="/var/lib/hotspot-healthcheck"
BACKUP_FILE="$STATE_DIR/$CON_NAME.nmconnection"

# Max seconds to wait for nmcli up/down so a full recovery stays well under
# the unit's TimeoutStartSec=120.
NMCLI_WAIT=20

# Fallback defaults, used both for detection and to recreate the profile if it
# is ever deleted/corrupted and no backup exists. Override via environment if
# your setup differs.
# HOTSPOT_SSID / HOTSPOT_PSK come from /etc/hotspot-healthcheck.env (root-only,
# never in git; written by pc-b-network/setup.sh), loaded by the service unit.
IFACE="${IFACE:-wlan0}"
EXPECTED_IP="${EXPECTED_IP:-10.42.0.1}"
HOTSPOT_SSID="${HOTSPOT_SSID:-}"
HOTSPOT_PSK="${HOTSPOT_PSK:-}"

log() { logger -t "$LOG_TAG" -- "$*"; echo "$(date '+%F %T') $*"; }

# Pull IFACE / EXPECTED_IP from the live profile so the checks follow config
# changes (different interface, custom shared subnet) without editing this file.
resolve_runtime() {
    if nmcli connection show "$CON_NAME" >/dev/null 2>&1; then
        local iface ip
        iface="$(nmcli -g connection.interface-name connection show "$CON_NAME" 2>/dev/null)"
        ip="$(nmcli -g ipv4.addresses connection show "$CON_NAME" 2>/dev/null)"
        [[ -n "$iface" ]] && IFACE="$iface"
        [[ -n "$ip" ]] && EXPECTED_IP="${ip%%/*}"
    fi
}

# Path of the profile's keyfile on disk (empty if not found).
profile_file() {
    nmcli -t -f NAME,FILENAME connection show 2>/dev/null \
        | awk -F: -v n="$CON_NAME" '$1 == n { print $2; exit }'
}

# Save the current profile as the known-good copy (only when it changed).
backup_profile() {
    local src
    src="$(profile_file)"
    [[ -n "$src" && -r "$src" ]] || return 0
    cmp -s "$src" "$BACKUP_FILE" 2>/dev/null && return 0
    install -d -m 700 "$STATE_DIR" \
        && install -m 600 "$src" "$BACKUP_FILE" \
        && log "Backed up $CON_NAME profile to $BACKUP_FILE"
}

# Restore the known-good copy into NM. Fails if there's no backup.
restore_profile() {
    [[ -r "$BACKUP_FILE" ]] || return 1
    local dest="/etc/NetworkManager/system-connections/$CON_NAME.nmconnection"
    install -m 600 "$BACKUP_FILE" "$dest" \
        && nmcli connection load "$dest" >/dev/null 2>&1 \
        && nmcli connection show "$CON_NAME" >/dev/null 2>&1 \
        || { log "FAIL: could not restore $CON_NAME from backup"; return 1; }
    log "Profile $CON_NAME restored from backup"
}

# Recreate the connection profile if it's missing: prefer the backup, fall
# back to building it from the defaults above.
ensure_profile() {
    nmcli connection show "$CON_NAME" >/dev/null 2>&1 && return 0
    log "Profile $CON_NAME missing — recreating"
    restore_profile && return 0
    if [[ -z "$HOTSPOT_SSID" || -z "$HOTSPOT_PSK" ]]; then
        log "FAIL: no backup and no HOTSPOT_SSID/HOTSPOT_PSK in /etc/hotspot-healthcheck.env"
        return 1
    fi
    nmcli connection add type wifi \
        con-name "$CON_NAME" \
        ifname "$IFACE" \
        wifi.mode ap \
        wifi.ssid "$HOTSPOT_SSID" \
        wifi-sec.key-mgmt wpa-psk \
        wifi-sec.psk "$HOTSPOT_PSK" \
        ipv4.method shared \
        ipv4.addresses "${EXPECTED_IP}/24" \
        connection.autoconnect yes \
        >/dev/null 2>&1 || { log "FAIL: could not recreate $CON_NAME"; return 1; }
    log "Profile $CON_NAME recreated from defaults"
}

# Ensure the WiFi radio is on before trying to (re)start the AP.
wifi_radio_on() {
    if [[ "$(nmcli -t radio wifi)" != "enabled" ]]; then
        log "WiFi radio off — enabling"
        nmcli radio wifi on >/dev/null 2>&1
        sleep 2
    fi
}

# Verify the shared connection's NAT (masquerade) rule for this interface —
# not just any masquerade rule (tailscale/docker add their own). Reading the
# ruleset requires root; when running unprivileged we skip instead of
# false-failing.
nat_ok() {
    local ok_perms=0 has_masq=0 out
    if out="$(nft list tables 2>/dev/null)"; then
        ok_perms=1
        # NM's nftables backend puts shared-mode NAT in table nm-shared-<iface>
        nft list table ip "nm-shared-${IFACE}" 2>/dev/null | grep -qi masquerade && has_masq=1
    fi
    if out="$(iptables -t nat -S 2>/dev/null)"; then
        ok_perms=1
        # iptables backend: a MASQUERADE rule mentioning the interface or subnet
        echo "$out" | grep -i masquerade \
            | grep -qE -- "${IFACE}|${EXPECTED_IP%.*}\." && has_masq=1
    fi
    # Unprivileged: can't read nft/iptables — nothing to verify, not a failure.
    [[ $ok_perms -eq 0 ]] && return 0
    [[ $has_masq -eq 1 ]] || { log "FAIL: no masquerade rule for $CON_NAME ($IFACE)"; return 1; }
    return 0
}

is_healthy() {
    # 1. Interface must be UP and NOT have NO-CARRIER
    local flags
    flags=$(ip link show "$IFACE" 2>/dev/null | head -1)
    [[ "$flags" =~ \<([^>]*,)?UP(,[^>]*)?\> ]] || { log "FAIL: $IFACE not UP: $flags"; return 1; }
    [[ "$flags" == *"NO-CARRIER"* ]] && { log "FAIL: $IFACE has NO-CARRIER"; return 1; }

    # 2. Must be in AP mode
    iw dev "$IFACE" info 2>/dev/null | grep -q "type AP" \
        || { log "FAIL: $IFACE not in AP mode"; return 1; }

    # 3. Must have the AP IP
    ip -4 addr show "$IFACE" | grep -q "inet ${EXPECTED_IP}/" \
        || { log "FAIL: $IFACE missing IP $EXPECTED_IP"; return 1; }

    # 4. Connection must be active
    nmcli -t -f NAME connection show --active | grep -Fxq "$CON_NAME" \
        || { log "FAIL: $CON_NAME not active"; return 1; }

    # 5. Must be a shared connection (so NM runs dnsmasq + NAT)
    [[ "$(nmcli -g ipv4.method connection show "$CON_NAME" 2>/dev/null)" == "shared" ]] \
        || { log "FAIL: $CON_NAME ipv4.method not shared"; return 1; }

    # 6. NM's dnsmasq for this interface must be running (DHCP for clients)
    local pidfile="/run/nm-dnsmasq-${IFACE}.pid" pid
    pid="$(cat "$pidfile" 2>/dev/null)"
    [[ -n "$pid" && "$(cat "/proc/$pid/comm" 2>/dev/null)" == "dnsmasq" ]] \
        || { log "FAIL: NM dnsmasq for $IFACE not running"; return 1; }

    # 7. IP forwarding must be on
    [[ "$(cat /proc/sys/net/ipv4/ip_forward)" == "1" ]] \
        || { log "FAIL: ip_forward disabled"; return 1; }

    # 8. NAT/masquerade must be in place (skipped if unprivileged)
    nat_ok || return 1

    return 0
}

# ---- main ----
resolve_runtime
ensure_profile || exit 1

if is_healthy; then
    backup_profile
    exit 0
fi

log "Hotspot unhealthy — attempting recovery on $CON_NAME"

for attempt in 1 2 3; do
    log "Recovery attempt $attempt/3"
    wifi_radio_on

    case $attempt in
        1)
            nmcli -w "$NMCLI_WAIT" connection down "$CON_NAME" >/dev/null 2>&1
            sleep 3
            ;;
        2)
            log "Escalating: disconnecting device $IFACE"
            nmcli -w "$NMCLI_WAIT" device disconnect "$IFACE" >/dev/null 2>&1
            sleep 3
            ;;
        3)
            log "Escalating: replacing profile $CON_NAME (backup if available)"
            nmcli connection delete "$CON_NAME" >/dev/null 2>&1
            ensure_profile || exit 1
            ;;
    esac

    nmcli -w "$NMCLI_WAIT" connection up "$CON_NAME" >/dev/null 2>&1
    sleep 5

    if is_healthy; then
        log "Recovery successful (attempt $attempt)"
        backup_profile
        exit 0
    fi
    log "Attempt $attempt failed"
done

log "Recovery FAILED — still unhealthy after 3 attempts"
exit 1
