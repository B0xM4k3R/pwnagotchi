#!/bin/sh
# NetworkManager dispatcher - auto-share this computer's internet to the
# USB-gadget pwnagotchi. Zero clicks: plug the Pi in and sharing turns on;
# unplug it and sharing turns off.
#
# This runs on the HOST (your laptop) only - NOT on the Pi, and NOT in the
# flashed image. install-auto-share.sh puts it at
#   /etc/NetworkManager/dispatcher.d/90-pi-share
# and puts share-internet-to-pi.sh at /usr/local/sbin/.
#
# NetworkManager calls this with:  $1 = interface, $2 = action (up/down/...).
# The Pi gadget is identified as whichever interface holds 10.0.0.1/24, so the
# volatile enx<mac>/usb0 name doesn't matter. On any "up" we (re)apply sharing
# if the gadget is present (so it converges whether Wi-Fi or the Pi comes up
# last); on the gadget's "down" we tear it back down.

IFACE="$1"
ACTION="$2"

SHARE="/usr/local/sbin/share-internet-to-pi.sh"
STATE="/run/pi-share.iface"
PI_HOST_IP="10.0.0.1"

[ -x "$SHARE" ] || exit 0

# Name of the interface that currently owns 10.0.0.1 (empty if the Pi isn't
# plugged in / hasn't been given its static address yet).
gadget_iface() {
    ip -o -4 addr show 2>/dev/null \
        | awk -v ip="${PI_HOST_IP}/" '$4 ~ ("^" ip) {print $2; exit}'
}

case "$ACTION" in
    up)
        g="$(gadget_iface)"
        if [ -n "$g" ]; then
            if "$SHARE" on >/dev/null 2>&1; then
                echo "$g" > "$STATE" 2>/dev/null || true
                logger -t pi-share "sharing ON (gadget=$g, trigger=$IFACE up)"
            fi
        fi
        ;;
    down)
        # Only tear down when it's the gadget itself leaving (its address is
        # already gone by now, so match the name we recorded at "up").
        if [ -f "$STATE" ] && [ "$(cat "$STATE" 2>/dev/null)" = "$IFACE" ]; then
            "$SHARE" off >/dev/null 2>&1 || true
            rm -f "$STATE" 2>/dev/null || true
            logger -t pi-share "sharing OFF (gadget=$IFACE down)"
        fi
        ;;
esac

exit 0
