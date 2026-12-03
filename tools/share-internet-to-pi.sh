#!/usr/bin/env bash
# Share THIS host's internet connection with a USB-gadget pwnagotchi.
#
# The Pi is a static 10.0.0.2 on its USB link and already routes its default via
# 10.0.0.1 (this host) - see stage3/06-patches/files/usb0-pwnagotchi.nmconnection.
# This script turns the host into a NAT router for it: enable IPv4 forwarding and
# masquerade the Pi's traffic out of the host's uplink, so the Pi can reach the
# internet (e.g. for wpa-sec handshake uploads).
#
# Run it on your computer (NOT on the Pi) after the Pi is plugged in and the
# gadget interface already has a static 10.0.0.1/24. It is idempotent - safe to
# re-run - and "off" tears the sharing back down.
#
#   sudo ./share-internet-to-pi.sh         # start sharing
#   sudo ./share-internet-to-pi.sh off     # stop sharing
#
# Requirements: root and a Linux host. Uses nftables (nft) when present - the
# default on current Debian/Ubuntu/Fedora - otherwise falls back to iptables.
# The rules are NOT persistent; they go away on reboot (or `off`), which is
# intentional: sharing is opt-in per session.
set -euo pipefail

HOST_IP="10.0.0.1"
PI_NET="10.0.0.0/24"
NFT_TABLE="pishare"

ACTION="${1:-on}"
case "$ACTION" in
  on|off) ;;
  *) echo "usage: $0 [on|off]" >&2; exit 2 ;;
esac

if [[ $EUID -ne 0 ]]; then
  echo "error: run as root (sudo $0 $ACTION)." >&2
  exit 1
fi

# Gadget interface = whichever interface currently holds 10.0.0.1.
GADGET="$(ip -o -4 addr show | awk -v ip="$HOST_IP/" '$4 ~ ("^" ip) {print $2; exit}')"
# Uplink = the interface of the host's current default route (your internet).
UPLINK="$(ip -o -4 route show default | awk '{print $5; exit}')"

if [[ "$ACTION" == "on" ]]; then
  if [[ -z "${GADGET:-}" ]]; then
    echo "error: no interface has $HOST_IP/24." >&2
    echo "       Plug in the Pi and set a static $HOST_IP/24 on its gadget" >&2
    echo "       interface first (enx... / usb...), then re-run." >&2
    exit 1
  fi
  if [[ -z "${UPLINK:-}" ]]; then
    echo "error: this host has no default route - no internet to share." >&2
    exit 1
  fi
  echo "gadget=$GADGET  uplink=$UPLINK  pi-net=$PI_NET"
fi

use_nft() { command -v nft >/dev/null 2>&1; }

nft_off() { nft delete table ip "$NFT_TABLE" 2>/dev/null || true; }

nft_on() {
  nft_off   # start from a clean slate so re-runs don't stack rules
  nft add table ip "$NFT_TABLE"
  nft add chain ip "$NFT_TABLE" postrouting '{ type nat hook postrouting priority 100 ; }'
  nft add rule  ip "$NFT_TABLE" postrouting ip saddr "$PI_NET" oifname "$UPLINK" masquerade
  nft add chain ip "$NFT_TABLE" forward '{ type filter hook forward priority 0 ; policy accept ; }'
  nft add rule  ip "$NFT_TABLE" forward iifname "$GADGET" oifname "$UPLINK" accept
  nft add rule  ip "$NFT_TABLE" forward iifname "$UPLINK" oifname "$GADGET" ct state related,established accept
}

ipt_del() {
  iptables -t nat -D POSTROUTING -s "$PI_NET" -o "$UPLINK" -j MASQUERADE 2>/dev/null || true
  iptables -D FORWARD -i "$GADGET" -o "$UPLINK" -j ACCEPT 2>/dev/null || true
  iptables -D FORWARD -i "$UPLINK" -o "$GADGET" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
}

ipt_on() {
  ipt_del
  iptables -t nat -A POSTROUTING -s "$PI_NET" -o "$UPLINK" -j MASQUERADE
  iptables -A FORWARD -i "$GADGET" -o "$UPLINK" -j ACCEPT
  iptables -A FORWARD -i "$UPLINK" -o "$GADGET" -m state --state RELATED,ESTABLISHED -j ACCEPT
}

if [[ "$ACTION" == "off" ]]; then
  if use_nft; then nft_off; else ipt_del; fi
  echo "sharing stopped (left net.ipv4.ip_forward as-is)."
  exit 0
fi

sysctl -q -w net.ipv4.ip_forward=1
if use_nft; then
  echo "backend: nftables"
  nft_on
else
  echo "backend: iptables"
  ipt_on
fi

echo "sharing ON: the Pi (10.0.0.2) now reaches the internet via $UPLINK."
echo "verify on the Pi:  ping -c1 1.1.1.1  &&  curl -sI https://wpa-sec.stanev.org | head -1"
echo "stop with:         sudo $0 off"
