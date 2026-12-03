#!/bin/bash -e

# Strips everything that was only needed to BUILD the image - compilers,
# -dev headers, the Go toolchain and its caches, DKMS and kernel headers,
# source checkouts, docs - then verifies nothing that ships still needed it.
#
# Earlier stages compile bettercap, pwngrid, hcxtools, nexutil, lgpio, the
# nexmon driver and a handful of Python C extensions inside the image, and
# used to leave the whole toolchain behind. This stage runs last, so the
# build itself is unchanged; only what ships is.
#
# Order matters:
#   0. (ZERO2W_ONLY) drop the Pi 5 kernel and USB Wi-Fi adapter firmware
#   1. record which runtime libraries the from-source binaries link to, so
#      autoremove cannot take them (nothing in apt knows they are needed)
#   2. set the nexmon brcmfmac.ko aside - removing DKMS deletes the modules
#      it built
#   3. purge the build-only packages
#   4. put the driver back as a plain module and hold the kernel, since
#      there is no DKMS left to rebuild it for a new one
#   5. delete non-apt build leftovers (Go, caches, checkouts, docs)
#   6. verify: every binary still resolves its libraries, the driver is in
#      place for every kernel, and the main tools actually run

# sort and comm must agree on ordering
export LC_ALL=C

# This fork targets the Pi Zero 2 W only. 1 removes what that board can
# never use: the Pi 5 (bcm2712) kernel, its modules and boot files, and
# firmware for USB Wi-Fi adapters (the Zero 2 W's one USB data port is the
# SSH link). The nexmon firmware builds for other Broadcom chips stay - they
# are tiny, and Zero 2 W board revisions have not all used the same chip.
# Set to 0 for an image that boots on every 64-bit Pi, like upstream.
ZERO2W_ONLY=1

log() { echo -e "\e[32m=== $* ===\e[0m"; }

# installed packages whose names match the given glob(s)
installed_matching() {
    # "ii" = installed, "hi" = held and installed. A held package is still
    # installed, so match both; keying on "ii" alone would silently skip a
    # held package the caller meant to act on (see the to_purge filter below).
    dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' "$@" 2>/dev/null \
        | awk '$1 == "ii" || $1 == "hi" {print $2}'
}

size_mb() { du -sxm / 2>/dev/null | cut -f1; }
SIZE_BEFORE="$(size_mb)"

# purge_exactly PKG...: purge these packages, but fail instead if apt would
# also have to remove anything else to do it (a reverse dependency we did
# not expect - better a failed build than a quietly gutted image).
purge_exactly() {
    local want extra
    want="$(printf '%s\n' "$@" | sort -u)"
    extra="$(apt-get -s purge --allow-change-held-packages "$@" 2>/dev/null \
        | awk '/^Purg / {print $2}' | sort -u | comm -13 <(echo "${want}") -)"
    if [ -n "${extra}" ]; then
        echo "purging $* would also remove:" ${extra} >&2
        exit 1
    fi
    apt-get purge -y --allow-change-held-packages "$@"
}

# ---------------------------------------------------------------------------
# 0. Zero 2 W only
# ---------------------------------------------------------------------------

if [ "${ZERO2W_ONLY}" = "1" ]; then
    log "Removing what a Pi Zero 2 W never uses"
    # shellcheck disable=SC2046
    purge_exactly $(installed_matching 'linux-image-*2712*' 'linux-headers-*2712*' \
        firmware-atheros firmware-libertas firmware-realtek firmware-mediatek \
        firmware-misc-nonfree)
    # boot files the raspi-firmware hooks may leave on the FAT partition
    rm -fv /boot/firmware/kernel_2712.img /boot/firmware/initramfs_2712 \
           /boot/firmware/bcm2712*.dtb
    # module dirs DKMS or depmod left behind for the removed kernel; later
    # steps treat every /lib/modules/* as a kernel that must have the driver
    rm -rf /lib/modules/*2712*
    if ! installed_matching 'linux-image-*-rpi-v8' | grep -q .; then
        echo "no rpi-v8 kernel left - the Zero 2 W would not boot" >&2
        exit 1
    fi
fi

# ---------------------------------------------------------------------------
# 1. Keep the runtime libraries our own binaries need
# ---------------------------------------------------------------------------

# "path<TAB>package" for every file dpkg knows about, built once - calling
# dpkg -S per library is far too slow. Files NOT in here (under the dirs
# scanned below) were compiled in this build, so apt has no idea what they
# link to.
INDEX="$(mktemp)"
OWNED="$(mktemp)"
awk 'FNR == 1 { p = FILENAME; sub(/.*\//, "", p); sub(/\.list$/, "", p); sub(/:.*/, "", p) }
     { print $0 "\t" p }' /var/lib/dpkg/info/*.list | sort -u > "${INDEX}"
cut -f1 "${INDEX}" | sort -u > "${OWNED}"

is_elf() { [ "$(head -c4 "$1" 2>/dev/null | od -An -c | tr -d ' ')" = '177ELF' ]; }

unowned_elfs() {
    # The `if` keeps the loop body's last command at exit 0 even when the
    # final file is not an ELF (the venv's alphabetically-last file is a
    # .py). A bare `is_elf && echo` would make the whole while-loop - and so
    # this function, under `set -e` - exit non-zero and abort the build.
    find /usr/local /usr/bin /usr/sbin /usr/lib /opt -xdev -type f 2>/dev/null \
        | sort | comm -23 - "${OWNED}" \
        | while read -r f; do
              if is_elf "$f"; then echo "$f"; fi
          done
}

# the package that ships a library path, trying the /usr-merged spellings
pkg_for() {
    local p="$1" alt pkg
    for alt in "$p" "$(realpath "$p")" "${p#/usr}" "$(realpath "$p" | sed 's|^/usr||')"; do
        pkg="$(awk -F'\t' -v x="${alt}" '$1 == x { print $2; exit }' "${INDEX}")"
        [ -n "${pkg}" ] && echo "${pkg}" && return 0
    done
    return 1
}

log "Finding runtime libraries used by binaries built in this image"
ELFS="$(mktemp)"
unowned_elfs > "${ELFS}"
echo "$(wc -l < "${ELFS}") locally built ELF files"

KEEP=""
while read -r f; do
    ldd "$f" 2>/dev/null | awk '/=> \// {print $3}'
done < "${ELFS}" | sort -u > "${ELFS}.libs"
while read -r lib; do
    pkg="$(pkg_for "${lib}")" || continue
    KEEP="${KEEP} ${pkg}"
done < "${ELFS}.libs"
KEEP="$(echo ${KEEP} | tr ' ' '\n' | sort -u | tr '\n' ' ')"
echo "marking as manually installed:${KEEP:+ }${KEEP}"
# shellcheck disable=SC2086
[ -z "${KEEP}" ] || apt-mark manual ${KEEP} >/dev/null

# ---------------------------------------------------------------------------
# 2. Set the nexmon driver aside
# ---------------------------------------------------------------------------

log "Saving the nexmon brcmfmac modules built by DKMS"
SAVED="$(mktemp -d)"
for ko in /lib/modules/*/updates/dkms/brcmfmac.ko*; do
    [ -e "${ko}" ] || continue
    kver="$(echo "${ko}" | cut -d/ -f4)"
    mkdir -p "${SAVED}/${kver}"
    cp -v "${ko}" "${SAVED}/${kver}/"
done
if [ -z "$(ls -A "${SAVED}")" ]; then
    echo "no DKMS-built brcmfmac found - 03-nexmon should have failed before this" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 3. Purge build-only packages
# ---------------------------------------------------------------------------

# The roots only; autoremove takes what they pulled in (gcc, binutils, cpp,
# the -dev dependency chains). Things deliberately KEPT: git and pip/venv
# (auto-update.sh and plugin installs use them), libpcap & co. at runtime
# (protected by step 1), python3-* runtime modules.
BUILD_ONLY_PACKAGES="
brcmfmac-nexmon-dkms
dkms
build-essential
binutils-gold
g++
swig
pkg-config
python3-dev
libbluetooth-dev
libc6-dev
libcurl4-openssl-dev
libdbus-1-dev
libdbus-glib-1-dev
libfl-dev
libfreetype-dev
libjpeg-dev
liblgpio-dev
libnetfilter-queue-dev
libpcap-dev
libpcap0.8-dev
libssl-dev
libusb-1.0-0-dev
zlib1g-dev
"
# kernel headers for every kernel, only DKMS needed them
BUILD_ONLY_PACKAGES="${BUILD_ONLY_PACKAGES} $(installed_matching 'linux-headers-*' 'linux-kbuild-*')"

to_purge=""
for pkg in ${BUILD_ONLY_PACKAGES}; do
    # Match the install-status field alone, not the full `${Status}` triplet:
    # libpcap-dev and libpcap0.8-dev are held by 06-patches, so their desired
    # state is `hold`, not `install`, and a `= "install ok installed"` test
    # silently dropped them from to_purge. apt then kept the held -dev packages
    # while purging their libc6-dev/libdbus-1-dev deps and aborted. `installed`
    # covers both the `install` and `hold` desired states; config-files and
    # not-installed packages still fall through.
    if [ "$(dpkg-query -W -f='${db:Status-Status}' "${pkg}" 2>/dev/null)" = "installed" ]; then
        to_purge="${to_purge} ${pkg}"
    fi
done

log "Purging build-only packages"
echo "${to_purge}"
# libpcap-dev is held by 06-patches; the hold moves to the runtime library
# below, which is what it was protecting
# shellcheck disable=SC2086
apt-get purge -y --allow-change-held-packages ${to_purge}

# Protect orphaned RUNTIME shared libraries before autoremove.
#
# Step 1 above only keeps libraries that the from-source BINARIES link to. apt,
# after purging the -dev packages, then sees their runtime .so dependencies as
# orphans and `autoremove --purge` takes them - but some are still needed at
# runtime by things apt can't see: NetworkManager, udev helpers, the python
# runtime and boot scripts dlopen or indirectly use them. In the run19 image a
# blanket autoremove stripped a batch of these (libdbus-glib-1-2,
# libgirepository-2.0-0, libpython3.13, libpcre2-*, libunbound8,
# libnetfilter-queue1, ...), and the booted Pi could no longer bring up usb0:
# the USB gadget enumerated but got no IP, so SSH and the web UI were
# unreachable. The build-time verify never caught it because every from-source
# binary still resolved its own libraries.
#
# Rather than chase the single culprit, keep the whole class: simulate the
# autoremove, and mark manual every plain runtime library it would drop (lib*,
# excluding -dev/-dbg). The compiler toolchain, kernel headers and -dev packages
# (the ~1.7 GB that matters) still go; only small runtime .so packages stay.
protect_libs="$(apt-get -s autoremove --purge 2>/dev/null \
    | awk '/^Remv / {print $2}' | grep -E '^lib' | grep -vE '\-(dev|dbg)$' || true)"
if [ -n "${protect_libs}" ]; then
    echo "keeping orphaned runtime libraries:" ${protect_libs}
    # shellcheck disable=SC2086
    apt-mark manual ${protect_libs} >/dev/null
fi
apt-get autoremove --purge -y

# keep libpcap pinned, as 06-patches intended, now via the runtime package
# shellcheck disable=SC2046
apt-mark hold $(installed_matching 'libpcap0.8*') >/dev/null || true

# ---------------------------------------------------------------------------
# 4. Restore the driver as a plain module, hold the kernel
# ---------------------------------------------------------------------------

log "Installing saved nexmon brcmfmac modules"
for dir in "${SAVED}"/*/; do
    kver="$(basename "${dir}")"
    if [ ! -d "/lib/modules/${kver}" ]; then
        echo "kernel ${kver} disappeared during the purge" >&2
        exit 1
    fi
    install -v -D -m 644 "${dir}"brcmfmac.ko* -t "/lib/modules/${kver}/updates/nexmon/"
    depmod -a "${kver}"
done
rm -rf "${SAVED}"

# Without DKMS a kernel upgrade would boot the stock brcmfmac and silently
# lose monitor mode, so the kernel is frozen at the version the driver was
# built for. apt-daily is already disabled in 06-patches.
log "Holding kernel packages"
# shellcheck disable=SC2046
apt-mark hold $(installed_matching 'linux-image-*')

if command -v update-initramfs >/dev/null 2>&1; then
    log "Refreshing initramfs"
    update-initramfs -u -k all
fi

# ---------------------------------------------------------------------------
# 5. Non-apt build leftovers
# ---------------------------------------------------------------------------

log "Removing the Go toolchain, build caches and source checkouts"
# the module cache is written read-only by go
if [ -d /root/go ]; then chmod -R u+w /root/go; fi
rm -rf /usr/local/go /usr/local/bin/go /usr/local/bin/gofmt /etc/profile.d/golang.sh \
       /root/go /root/.cache /home/pi/go /home/pi/.cache \
       /home/pi/bettercap /home/pi/pwngrid /home/pi/nexmon \
       /usr/local/src/hcxtools
# Rust, if this WORK_DIR predates its removal from 01-pwn-packages
rm -rf /root/.rustup /root/.cargo

log "Removing documentation and man pages"
# copyright files stay (licence obligations); keep future installs lean too
cat > /etc/dpkg/dpkg.cfg.d/01-pwnagotchi-nodoc <<'EOF'
# pwnagotchi image: no docs, man or info pages (see stage3/08-slim)
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/lintian/*
EOF
find /usr/share/doc -mindepth 1 ! -name copyright ! -type d -delete
find /usr/share/doc -mindepth 1 -type d -empty -delete
rm -rf /usr/share/man/* /usr/share/info/* /usr/share/lintian/*

log "Cleaning apt caches and package lists"
apt-get clean
# `apt update` brings the lists back whenever something needs installing
rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 6. Verify
# ---------------------------------------------------------------------------

log "Verifying every locally built binary still finds its libraries"
broken=""
while read -r f; do
    [ -e "$f" ] || continue          # a build leftover removed in step 5
    missing="$(ldd "$f" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
    if [ -n "${missing}" ]; then
        echo "  ${f}: missing ${missing}"
        broken="${broken} ${f}"
    fi
done < "${ELFS}"
rm -f "${INDEX}" "${OWNED}" "${ELFS}" "${ELFS}.libs"
if [ -n "${broken}" ]; then
    echo "the purge removed libraries that shipped binaries still need" >&2
    exit 1
fi

log "Verifying the nexmon driver is installed for every kernel"
for moddir in /lib/modules/*/; do
    kver="$(basename "${moddir}")"
    path="$(modinfo -k "${kver}" -n brcmfmac 2>/dev/null || true)"
    case "${path}" in
        */updates/nexmon/*) echo "  ${kver}: ${path}" ;;
        *) echo "  ${kver}: brcmfmac resolves to '${path}', not the nexmon build" >&2; exit 1 ;;
    esac
done

log "Verifying the main tools still run"
bettercap -version
pwngrid -version
hcxpcapngtool --version | head -1
command -v nexutil
# numpy is deliberately NOT checked: pwnagotchi imports it only from the
# pwnagotchi/ui/hw/* physical-display drivers, which display_for() loads lazily
# per configured display type. This headless build drives no physical panel, so
# numpy is never imported at runtime and pip install pwnagotchi does not pull it
# in. PIL stays: the web-UI renderer uses it even with no physical display.
/opt/.pwn/bin/python3 -c 'import dbus, smbus, spidev, lgpio, PIL, pwnagotchi; print("python modules ok, pwnagotchi", pwnagotchi.__version__)'

SIZE_AFTER="$(size_mb)"
log "Root filesystem: ${SIZE_BEFORE} MB -> ${SIZE_AFTER} MB (saved $((SIZE_BEFORE - SIZE_AFTER)) MB)"
