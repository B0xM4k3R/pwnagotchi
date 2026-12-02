#!/bin/bash -e

echo -e "\e[32m### Creating Pwnagotchi folders ###\e[0m"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/log"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/conf.d/"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/custom-plugins/"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/handshakes/"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/backups/"
install -v -d "${ROOTFS_DIR}/etc/pwnagotchi/sessions/"

# Copy the pwnagotchi Python package from this checkout into the image for
# 01-run-chroot.sh to pip install. This used to `git clone` upstream from
# GitHub instead, so local changes never made it into the image.
echo -e "\e[32m### Copying pwnagotchi source from this checkout ###\e[0m"
SRC_ROOT="$(realpath "${STAGE_DIR}/..")"
rm -rf "${ROOTFS_DIR}/opt/pwnagotchi"
install -v -d "${ROOTFS_DIR}/opt/pwnagotchi"
tar -C "${SRC_ROOT}" --exclude='__pycache__' --exclude='*.pyc' \
    -cf - pyproject.toml MANIFEST.in README.md LICENSE.md pwnagotchi \
    | tar -C "${ROOTFS_DIR}/opt/pwnagotchi" -xf -
