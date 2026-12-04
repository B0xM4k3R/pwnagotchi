#!/bin/bash -e

echo -e "\e[32m### Installing patched files ###\e[0m"
install -v -m 644 files/profile "${ROOTFS_DIR}/etc/profile"
install -v -m 644 files/sudoers "${ROOTFS_DIR}/etc/sudoers"

# /usr/bin/
# must be executable (755)
echo -e "\e[32m### Installing /usr/bin/ files ###\e[0m"
install -v -m 755 files/bettercap-launcher "${ROOTFS_DIR}/usr/bin/bettercap-launcher"
install -v -m 755 files/decryption-webserver "${ROOTFS_DIR}/usr/bin/decryption-webserver"
install -v -m 755 files/monstart "${ROOTFS_DIR}/usr/bin/monstart"
install -v -m 755 files/monstop "${ROOTFS_DIR}/usr/bin/monstop"
install -v -m 755 files/pwnagotchi-launcher "${ROOTFS_DIR}/usr/bin/pwnagotchi-launcher"
install -v -m 755 files/pwnlib "${ROOTFS_DIR}/usr/bin/pwnlib"
install -v -m 755 files/auto-update.sh "${ROOTFS_DIR}/usr/bin/auto-update.sh"
install -v -m 755 files/brcmfmac-watchdog.sh "${ROOTFS_DIR}/usr/bin/brcmfmac-watchdog.sh"

# /etc/
echo -e "\e[32m### Installing /etc/ files ###\e[0m"
install -v -m 644 files/dphys-swapfile "${ROOTFS_DIR}/etc/dphys-swapfile"
# zram compressed-RAM swap config (see the file). dphys-swapfile (disk swap) is
# masked in 01-run-chroot.sh; zram-tools provides swap in RAM instead.
install -v -m 644 files/zramswap "${ROOTFS_DIR}/etc/default/zramswap"

# /etc/bash_completion.d/
echo -e "\e[32m### Installing /etc/bash_completion.d/ files ###\e[0m"
install -v -m 644 files/pwnagotchi_completion.sh "${ROOTFS_DIR}/etc/bash_completion.d/pwnagotchi_completion.sh"

# /etc/systemd/system/
echo -e "\e[32m### Installing /etc/systemd/system/ files ###\e[0m"
install -v -m 644 files/bettercap.service "${ROOTFS_DIR}/etc/systemd/system/bettercap.service"
install -v -m 644 files/pwnagotchi.service "${ROOTFS_DIR}/etc/systemd/system/pwnagotchi.service"
# pwngrid-peer.service is deliberately NOT installed (private fork, no mesh).
# 01-run-chroot.sh masks the unit name; a real file here would make `systemctl
# mask` fail ("File ... already exists"), so there must be nothing at that path.
install -v -m 644 files/auto-update.service "${ROOTFS_DIR}/etc/systemd/system/auto-update.service"
install -v -m 644 files/auto-update.timer "${ROOTFS_DIR}/etc/systemd/system/auto-update.timer"
install -v -m 644 files/brcmfmac-watchdog.service "${ROOTFS_DIR}/etc/systemd/system/brcmfmac-watchdog.service"

# /etc/update-motd.d/
# must be executable (755)
echo -e "\e[32m### Installing /etc/update-motd.d/ files ###\e[0m"
install -v -m 755 files/01-motd "${ROOTFS_DIR}/etc/update-motd.d/01-motd"

install -v -m 755 files/user-data "${ROOTFS_DIR}/boot/firmware/user-data"

# Private-fork config drop-in: disables the grid plugin + mesh advertising so
# the unit never talks to opwngrid. Merged over defaults by pwnagotchi's
# conf.d loader. See the comments in the file.
echo -e "\e[32m### Installing private-mode config drop-in ###\e[0m"
install -v -m 644 files/00-private.toml "${ROOTFS_DIR}/etc/pwnagotchi/conf.d/00-private.toml"

# USB gadget networking: the Pi is always 10.0.0.2 over USB, and each board
# gets its own USB MAC addresses. See the comments in each file.
echo -e "\e[32m### Installing USB gadget networking ###\e[0m"
install -v -D -m 600 files/usb0-pwnagotchi.nmconnection "${ROOTFS_DIR}/etc/NetworkManager/system-connections/usb0-pwnagotchi.nmconnection"
install -v -D -m 644 files/90-usb0-nm-managed.rules "${ROOTFS_DIR}/etc/udev/rules.d/90-usb0-nm-managed.rules"
install -v -m 644 files/g_ether-modprobe.conf "${ROOTFS_DIR}/etc/modprobe.d/g_ether.conf"
install -v -m 755 files/g_ether-load "${ROOTFS_DIR}/usr/sbin/g_ether-load"
# load the gadget from the very first boot; this used to be left to
# cloud-init running `rpi-usb-gadget on`, which needs a reboot to take effect
install -v -d "${ROOTFS_DIR}/etc/modules-load.d"
echo "g_ether" > "${ROOTFS_DIR}/etc/modules-load.d/usb-gadget.conf"

# Remove unnecessary files, if they exist
echo -e "\e[32m### Removing unnecessary files ###\e[0m"
if [ -f "${ROOTFS_DIR}/etc/motd" ]; then
    rm "${ROOTFS_DIR}/etc/motd"
fi
if [ -f "${ROOTFS_DIR}/etc/update-motd.d/10-uname" ]; then
    rm "${ROOTFS_DIR}/etc/update-motd.d/10-uname"
fi
if [ -f "${ROOTFS_DIR}/etc/profile.d/sshpwd.sh" ]; then
    rm "${ROOTFS_DIR}/etc/profile.d/sshpwd.sh"
fi

install -v -m 755 files/config.txt "${ROOTFS_DIR}/boot/firmware/config.txt"