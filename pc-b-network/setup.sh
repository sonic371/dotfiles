#!/usr/bin/env bash
# PC B (archlinux) only: run by setup.sh's pc-b-* rule. Safe to re-run.
# 1. Hotspot secret: if neither the "Hotspot-1" profile nor
#    /etc/hotspot-healthcheck.env exists (fresh install), ask for the SSID and
#    password and write that root-only file. hotspot-healthcheck.timer then
#    builds the profile within a minute. The secret never goes into git.
# 2. ufw: PC B is the hotspot (wlan0, 10.42.0.0/24). Clients may reach
#    everything except SSH; SSH stays Tailscale-only (see memory ssh-phone-pc).
#    ufw skips rules that already exist. The deny rules come first: ufw
#    matches in order.
set -euo pipefail

ENV_FILE=/etc/hotspot-healthcheck.env

if ! nmcli connection show Hotspot-1 >/dev/null 2>&1 && ! sudo test -f "$ENV_FILE"; then
    echo "Hotspot-1 does not exist yet: enter its Wi-Fi name and password."
    read -rp "SSID: " ssid
    read -rsp "Password (8+ characters): " psk; echo
    printf 'HOTSPOT_SSID=%s\nHOTSPOT_PSK=%s\n' "$ssid" "$psk" \
        | sudo install -m 600 -o root -g root /dev/stdin "$ENV_FILE"
    unset psk
    echo "Wrote $ENV_FILE; hotspot-healthcheck creates Hotspot-1 within a minute."
fi

sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw default allow routed
sudo ufw deny in on eno1 to any port 22 proto tcp
sudo ufw deny in on wlan0 to any port 22 proto tcp
sudo ufw allow in on wlan0
sudo ufw allow from 10.42.0.0/24
sudo ufw allow out on wlan0
sudo ufw --force enable
sudo systemctl enable ufw.service
