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
# Requirements: root, a Linux host, and iptables (the iptables-nft shim that
# ships on current Debian/Ubuntu is fine). The rules are not persistent; they go
# away on reboot (or `off`), which is intentional - sharing is opt-in per session.
set -euo pipefail

HOST_IP="10.0.0.1"
PI_NET="10.0.0.0/24"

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
if [[ -z "${GADGET:-}" ]]; then
  echo "error: no interface has $HOST_IP/24." >&2
  echo "       Plug in the Pi and set a static $HOST_IP/24 on its gadget" >&2
  echo "       interface first (enx... / usb...), then re-run." >&2
  exit 1
fi

# Uplink = the interface of the host's current default route (your internet).
UPLINK="$(ip -o -4 route show default | awk '{print $5; exit}')"
if [[ -z "${UPLINK:-}" ]]; then
  echo "error: this host has no default route - no internet to share." >&2
  exit 1
fi

echo "gadget=$GADGET  uplink=$UPLINK  pi-net=$PI_NET"

del_rules() {
  iptables -t nat -D POSTROUTING -s "$PI_NET" -o "$UPLINK" -j MASQUERADE 2>/dev/null || true
  iptables -D FORWARD -i "$GADGET" -o "$UPLINK" -j ACCEPT 2>/dev/null || true
  iptables -D FORWARD -i "$UPLINK" -o "$GADGET" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
}

if [[ "$ACTION" == "off" ]]; then
  del_rules
  echo "sharing stopped (left net.ipv4.ip_forward as-is)."
  exit 0
fi

sysctl -q -w net.ipv4.ip_forward=1
del_rules   # drop any stale copies, then add exactly one of each
iptables -t nat -A POSTROUTING -s "$PI_NET" -o "$UPLINK" -j MASQUERADE
iptables -A FORWARD -i "$GADGET" -o "$UPLINK" -j ACCEPT
iptables -A FORWARD -i "$UPLINK" -o "$GADGET" -m state --state RELATED,ESTABLISHED -j ACCEPT

echo "sharing ON: the Pi (10.0.0.2) now reaches the internet via $UPLINK."
echo "verify on the Pi:  ping -c1 1.1.1.1  &&  curl -sI https://wpa-sec.stanev.org | head -1"
echo "stop with:         sudo $0 off"
