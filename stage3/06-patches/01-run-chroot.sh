#!/bin/bash -e

echo -e "\e[32m### Setting permissions ###\e[0m"
chmod +x /usr/bin/*
chmod +x /usr/local/bin/*
chmod +x /etc/update-motd.d/*

echo -e "\e[32m### Enabling services ###\e[0m"
# Private fork: pwngrid-peer is deliberately NOT enabled. It enrols the unit
# on opwngrid and advertises its identity on the local mesh - neither of which
# this unit does. pwnagotchi still generates its own keypair at first boot via
# the pwngrid binary (pwnagotchi/identity.py), so dropping the daemon costs us
# nothing. conf.d/00-private.toml sets personality.advertise=false so the agent
# never calls the (now absent) pwngrid API.
systemctl enable bettercap pwnagotchi bluetooth.service auto-update.timer brcmfmac-watchdog.service
# rpi-usb-gadget's ICS watcher flips usb0 between two profiles and moves the
# Pi's IP around; usb0-pwnagotchi.nmconnection pins it to 10.0.0.2 instead.
# Masked rather than disabled, so `rpi-usb-gadget on` cannot re-enable it.
systemctl mask rpi-usb-gadget-ics.service
# pwngrid-peer masked (not just disabled) so nothing - an upgrade, the brcmfmac
# watchdog, a stray `systemctl start` - can bring the mesh/enrolment daemon back.
systemctl mask pwngrid-peer.service
# No DISK swap: the stock image put a 2 GB swapfile on the SD card, which is
# wasted space and needless flash wear. dphys-swapfile is masked (not just
# disabled) so nothing recreates /var/swap, with CONF_SWAPSIZE=0 in
# /etc/dphys-swapfile as backup. OOM headroom comes from zram instead (below).
systemctl mask dphys-swapfile.service
# zram: compressed swap in RAM (config in /etc/default/zramswap) - OOM insurance
# for memory spikes (a plugin pip install, an apt run) on the 512 MB Zero 2 W,
# with zero SD-card writes. Replaces the disk swapfile masked above.
systemctl enable zramswap.service
systemctl disable wpa_supplicant apt-daily-upgrade.service apt-daily-upgrade.timer apt-daily.service apt-daily.timer

echo -e "\e[32m### Disable apt packages from upgrading ###\e[0m"
apt-mark hold firmware-atheros firmware-brcm80211 firmware-libertas firmware-misc-nonfree firmware-realtek libpcap-dev libpcap0.8-dev

echo -e "\e[32m### Cleaning up ###\e[0m"
apt-get autoremove -y
apt-get clean