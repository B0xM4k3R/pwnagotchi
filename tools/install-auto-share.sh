#!/usr/bin/env bash
# Install (or remove) automatic USB internet-sharing for the pwnagotchi.
#
# Run this ONCE on your computer (the host) - NOT on the Pi. After it, you never
# touch sharing again: plug the Pi in and its internet turns on automatically
# (NAT over the USB link); unplug it and sharing stops. The Pi's Wi-Fi radio is
# untouched, so capture keeps running while it uploads.
#
#   sudo ./install-auto-share.sh          # install + enable auto-sharing
#   sudo ./install-auto-share.sh remove   # uninstall
#
# What it installs on the host:
#   /usr/local/sbin/share-internet-to-pi.sh          (the NAT on/off script)
#   /etc/NetworkManager/dispatcher.d/90-pi-share     (fires on plug/unplug)
#
# One prerequisite it can't guess: the host's USB-gadget interface must get a
# static 10.0.0.1/24. Give it a NetworkManager profile once, e.g.
#   nmcli con add type ethernet ifname enxXXXX con-name pi-share \
#         ipv4.method manual ipv4.addresses 10.0.0.1/24
# (replace enxXXXX with the gadget interface - `ip link` shows it when the Pi
# is plugged in). The dispatcher keys off that 10.0.0.1, so the interface's
# name doesn't matter after that.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SHARE_SRC="$SRC_DIR/share-internet-to-pi.sh"
DISP_SRC="$SRC_DIR/pi-share-dispatcher.sh"

SHARE_DST="/usr/local/sbin/share-internet-to-pi.sh"
DISP_DST="/etc/NetworkManager/dispatcher.d/90-pi-share"

ACTION="${1:-install}"
case "$ACTION" in
  install|remove) ;;
  *) echo "usage: sudo $0 [install|remove]" >&2; exit 2 ;;
esac

if [[ $EUID -ne 0 ]]; then
  echo "error: run as root (sudo $0 $ACTION)." >&2
  exit 1
fi

if [[ "$ACTION" == "remove" ]]; then
  "$SHARE_DST" off >/dev/null 2>&1 || true
  rm -f "$DISP_DST" "$SHARE_DST" /run/pi-share.iface
  echo "removed auto-sharing (dispatcher + script). Sharing is now off."
  exit 0
fi

for f in "$SHARE_SRC" "$DISP_SRC"; do
  [[ -f "$f" ]] || { echo "error: missing $f (run from the repo's tools/ dir)." >&2; exit 1; }
done

install -D -m 0755 "$SHARE_SRC" "$SHARE_DST"
install -D -m 0755 "$DISP_SRC"  "$DISP_DST"

echo "installed:"
echo "  $SHARE_DST"
echo "  $DISP_DST"
echo
echo "Auto-sharing is live. Plug the Pi in (with 10.0.0.1/24 on the gadget) and"
echo "its internet comes up on its own; unplug and it stops."
echo "Check it's working, on the Pi:  ping -c1 1.1.1.1"
echo "Remove later with:              sudo $0 remove"
