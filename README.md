# Pwnagotchi — B0xM4k3R fork

A private, slimmed-down fork of [jayofelony/pwnagotchi](https://github.com/jayofelony/pwnagotchi),
targeted at a **single device — the Raspberry Pi Zero 2 W** (64-bit, Debian
Trixie), run **headless** (no e-ink/display; monitored over the web UI) and kept
**off the grid**.

## What's different from upstream

**Target & access**
- Pi Zero 2 W only, 64-bit, Debian Trixie. No physical display — monitor via the
  web UI at `http://10.0.0.2:8080`.
- USB-gadget SSH at a **fixed 10.0.0.2** (`ssh pi@10.0.0.2`). The link is a plain
  static address (NetworkManager `method=manual`); give your computer's
  USB-gadget interface a static `10.0.0.1/24` to reach the Pi.

**Private by default — nothing phones home**
- The pwngrid **mesh/enrolment daemon is removed** (masked): the unit never
  enrols on or reports to `opwngrid.xyz`, and never advertises itself to nearby
  units. Each unit still generates its own keypair locally at first boot.
- The `grid` plugin is disabled and `grid.is_connected()` no longer probes
  opwngrid — it uses a neutral captive-portal check only to tell whether the Pi
  has internet.
- The web UI is trimmed to **Home + Plugins**; the Inbox / New / Profile / Peers
  (mesh/identity) tabs are gone.

**No paid / third-party cracking services**
- Removed the `ohcapi` (OnlineHashCrack, paid) and `pwncrack` plugins.
- Cracking is offloaded to the free, open
  **[wpa-sec](https://wpa-sec.stanev.org)** ([RealEnder/dwpa](https://github.com/RealEnder/dwpa))
  distributed project — not run on the Pi (a Pi Zero 2 W is far too slow for WPA).

**wpa-sec uploads**
- The `wpa-sec` plugin stages captures and auto-uploads them whenever the Pi has
  internet, then downloads cracked results. A manual **"Upload now"** button was
  added to its page (`/plugins/wpa-sec`). (Enable the plugin and add your own API
  key on the unit — it is never baked into the shared image.)
- Internet for uploads is provided by **sharing your computer's connection over
  the USB link**, so the single Wi-Fi radio stays free for capture (the Pi keeps
  capturing while it uploads). The Pi routes its default via the host (`10.0.0.1`).
  Run `sudo tools/install-auto-share.sh` **once on your computer** and it becomes
  automatic: plug the Pi in and its internet turns on, unplug and it stops — zero
  clicks (a NetworkManager dispatcher drives `tools/share-internet-to-pi.sh`,
  which you can also run by hand for a one-off).

**Other**
- `health` plugin: at-a-glance healthy/capturing status, upload confirmation, and
  a low-disk / SD-health guard.
- **Slimmed image** (see below and `stage3/08-slim`): **~348 MB** to download vs
  **1.29 GB** for the stock jayofelony 64-bit release (`pwnagotchi-64bit-2.9.5.8`)
  — about **73% smaller**. Auto-update is repointed to this fork.
- **Fully autonomous** — powered without a data connection, it **boots straight
  into AUTO on its own** and starts capturing. No login, no app, no button.

## How small, and what the slim build removes

The stock jayofelony 64-bit release (`pwnagotchi-64bit-2.9.5.8.img.xz`) is
**1.29 GB** to download; this fork's image is **~348 MB** — roughly **73%
smaller**. Two things get it there:

1. **The fork's own removals** — the pwngrid mesh daemon, the paid-service
   plugins (`ohcapi`, `pwncrack`), and (this being a Zero 2 W build) the Pi-5
   kernel and USB-Wi-Fi-adapter firmware.
2. **The `stage3/08-slim` stage** below, which on our CI builds strips the
   uncompressed root filesystem from **~3167 MB → ~1377 MB** (saving ~1790 MB of
   build tooling) — which is what brings the compressed download down to ~348 MB.

`stage3/08-slim` runs **last**, after everything is compiled, so it strips only
what was needed to *build* the image — never what it needs to *run*. It measures
itself in the build log (`Root filesystem: <before> MB -> <after> MB`), and on
disk it sheds well over a gigabyte of build tooling.

Removed:

| Category | What |
|---|---|
| Compiler toolchain | `build-essential` (gcc, g++, binutils, binutils-gold), cpp, make, `pkg-config`, `swig` |
| All `-dev` headers | python3-dev, libc6-dev, libssl-dev, libpcap(0.8)-dev, libusb-1.0-0-dev, libbluetooth-dev, libcurl4-openssl-dev, libdbus-1/glib-dev, libfl-dev, libfreetype-dev, libjpeg-dev, liblgpio-dev, libnetfilter-queue-dev, zlib1g-dev |
| DKMS + kernel headers | `dkms`, `brcmfmac-nexmon-dkms`, every `linux-headers-*` / `linux-kbuild-*` (the nexmon driver is saved and reinstalled as a plain module; the kernel is pinned so it never needs rebuilding) |
| Language toolchains & caches | the Go toolchain (`/usr/local/go`) + its module/build caches; Rust (`.rustup`/`.cargo`) if present |
| Source checkouts | the bettercap, pwngrid, nexmon and hcxtools build trees |
| Docs & apt data | all man/info/doc/lintian pages (copyright files kept for licence compliance), apt caches, package lists |
| Pi-5-only bits | the bcm2712 kernel, its modules and device trees, and USB-Wi-Fi-adapter firmware (atheros/realtek/mediatek/libertas/misc-nonfree) — a Zero 2 W can't use them |

Deliberately **kept**: `git` and `pip`/venv (auto-update and plugin installs
need them), every runtime shared library the shipped binaries actually link to,
the python3 runtime modules, PIL (the web-UI renderer uses it), and the nexmon
firmware for other Broadcom chips (tiny, and board revisions vary). After the
purge the stage **verifies** every binary still resolves its libraries, the
driver is installed for every kernel, and bettercap/pwngrid/hcxtools/pwnagotchi
still run — a failed check fails the build instead of shipping something broken.
(That verification is why a runtime library stripped by mistake is caught at
build time rather than on the device.)

## Build & flash

The image is built in CI on native ARM64 runners (no qemu). It is a
single-device build, so you trigger it by hand.

> **You have to fork this repo first.** GitHub only lets people with write access
> run a workflow, so you can't build from *this* repo — fork it to your own
> account and run the build there. (No images are published for public download.
> If you have access to this repo, tagged [releases](../../releases) carry a
> ready-to-flash `.img.xz`; otherwise build your own — a CI artifact from a run
> you kick off exists for 30 days, and a release is the durable copy.)

1. **Fork** this repo to your account.
2. In **your fork**: **Actions → Build image → Run workflow** (branch `main`).
   First time, GitHub asks you to enable Actions on the fork — click to allow.
3. When it finishes (~12–18 min), download the `pwnagotchi-zero2w-*` artifact
   (~348 MB) and extract the `.img.xz`.
4. Flash it (Raspberry Pi Imager, `dd`, or balenaEtcher) to a microSD card.
5. **First boot takes ~5 minutes** — on the very first boot it expands the
   filesystem and generates its keys, so give it a few minutes before you expect
   SSH or the web UI. (Later boots are quick.)
6. To work on it: connect the Pi's **inner** micro-USB (data) port to your
   computer, put `10.0.0.1/24` on the gadget interface, and `ssh pi@10.0.0.2`
   (user `pi`, default password `raspberry` — change it). Plugged into the data
   port it comes up in **MANU** mode (parked for config); power it from the
   **outer PWR IN** port or a battery instead and it boots into **AUTO** and
   captures on its own.
7. **On your computer** (once), enable automatic internet-sharing so the Pi can
   upload to wpa-sec: `sudo tools/install-auto-share.sh`. After this, plugging the
   Pi in brings its internet up on its own and unplugging stops it — zero clicks,
   and the Pi's Wi-Fi radio stays free for capture. (For a one-off instead, run
   `sudo tools/share-internet-to-pi.sh` while the Pi is plugged in.)

Default config lives in `/etc/pwnagotchi/`; per-unit overrides go in
`/etc/pwnagotchi/conf.d/*.toml`.

### How configuration works — `default.toml`, `config.toml`, and `conf.d`

pwnagotchi merges its config from three places, in this order — **last one wins**:

1. **`/etc/pwnagotchi/default.toml`** — the complete set of defaults, baked into
   the image. **Don't edit it.** pwnagotchi *regenerates it from the image on every
   boot* (if it differs from the shipped defaults it's overwritten at startup), so
   anything you change here is wiped on the next reboot. This is also why a freshly
   flashed unit's `config.toml` looks "empty" — every setting you see lives in
   `default.toml`, not `config.toml`.
2. **`/etc/pwnagotchi/config.toml`** — your overrides. On a fresh flash this file
   **doesn't exist yet** (that's normal — `nano` will just show a blank buffer).
   ⚠️ **History:** older images had a footgun here — saving config from the web UI
   dumped the *entire* merged config back into this file and could flatten values
   you'd added by hand (famously blanking out a wpa-sec API key). This fork fixes
   that: the web UI now writes **only your overrides** (the diff from the shipped
   defaults), so a field that matches its default is omitted and can't clobber a
   `conf.d` drop-in or a hand-set key. The fix ships in images built from this repo;
   a unit still running an older image keeps the old behavior until you reflash.
3. **`/etc/pwnagotchi/conf.d/*.toml`** — drop-in overrides, merged **last** so they
   beat both files above, and the **web UI never touches them.** This is the safe,
   durable home for per-unit settings.

**Rule of thumb:** put anything you don't want to lose — your wpa-sec key, PiSugar
settings — in a **`conf.d` drop-in**, never in `config.toml`.

### Add your wpa-sec API key (per unit)

The key is **never baked into the shared image** — you add it on each unit once, in
a `conf.d` drop-in so the web UI can't overwrite it:

1. Log in at [wpa-sec.stanev.org](https://wpa-sec.stanev.org) and copy your **key**
   (shown on the site once you're signed in).
2. SSH to the unit (`ssh pi@10.0.0.2`) and create
   `/etc/pwnagotchi/conf.d/10-wpa-sec.toml` (replace the placeholder with your real
   key first):
   ```bash
   sudo tee /etc/pwnagotchi/conf.d/10-wpa-sec.toml >/dev/null <<'EOF'
   main.plugins.wpa-sec.enabled = true
   main.plugins.wpa-sec.api_key = "PASTE_YOUR_KEY_HERE"
   main.plugins.wpa-sec.download_results = true
   EOF
   ```
   (`tee` writes the file in one shot — no `nano` save/permission dance.)
3. Restart so the plugin picks it up:
   ```bash
   sudo systemctl restart pwnagotchi
   ```

Uploads then happen automatically whenever the Pi has internet; you can also force
one from the plugin page (`http://10.0.0.2:8080/plugins/wpa-sec` → **Upload now**).
The same page has a **Captured networks** table showing each handshake's status
(pending / uploaded / invalid / cracked) and any recovered passwords.

> **"Invalid" captures are normal — it's not a capture failure.** The plugin (and
> wpa-sec) mark a capture **invalid** when it can't be dictionary-cracked, almost
> always because it's **WPA3 (SAE)** or a **partial** handshake (missing EAPOL
> frames). wpa-sec only cracks **WPA/WPA2-PSK**, and WPA3 is immune by design, so
> in a WPA3-heavy area a low *crackable* yield is expected even when the unit is
> capturing perfectly. You can confirm what a file actually contains with
> `hcxpcapngtool -o /tmp/out.hc22000 <file>.pcapng` — a line like `EAPOL pairs
> written to 22000 hash file` means it's valid/crackable; `KDV:0 ... not supported`
> means WPA3.

### After reflashing a unit — clear the stale SSH host key

A freshly flashed card generates **new** SSH host keys, so your computer will refuse
to connect with `REMOTE HOST IDENTIFICATION HAS CHANGED` (it remembers the old
unit's fingerprint for `10.0.0.2`). Clear the old entry, then reconnect:

```bash
ssh-keygen -R 10.0.0.2
```

The next `ssh pi@10.0.0.2` will prompt to accept the new fingerprint — that's expected.

### Won't boot after (re)flashing — reseat the SD card

If a freshly flashed card powers up but the unit **never comes up** on `10.0.0.2`
— no SSH, no web UI — work through this *before* blaming the image. The tell-tale
signature of this specific failure, seen from the host computer:

- `lsusb` shows the Pi as **`2e8a:0013 Raspberry Pi USB Gadget`** — the Pi's
  low-level firmware gadget, **not** the normal OS gadget — and
- `dmesg` shows the link come up (`cdc_ether … renamed to enx…`) and then
  **`NETDEV WATCHDOG: transmit queue … timed out`** repeating forever.

That means the Pi has **power and a working USB cable/port** (it enumerates fine)
but **isn't booting the OS off the card** — so no amount of IP-fiddling on the host
will help. Nine times out of ten the card is fine and the culprit is a **marginal
SD-slot contact**, worn by a day of insert/remove cycles. Confirm the card, then
reseat:

1. **Confirm the card is actually bootable** (rules out a bad flash). In a laptop
   reader: the flash's **Verify** passed; the boot partition is populated
   (`start.elf`, `kernel8.img`, `bcm2710-rpi-zero-2-w.dtb`, `config.txt`,
   `cmdline.txt`, `overlays/`); and `cmdline.txt`'s `root=PARTUUID=xxxxxxxx-02`
   matches the card. Check PARTUUIDs with `sudo partprobe /dev/sdX` **first** (to
   drop a stale cached partition table), then `lsblk -o NAME,PARTUUID /dev/sdX`.
2. **Reseat the card firmly** in the Pi until it clicks home, and cold-boot. This
   re-establishes the contact and usually fixes it on the spot.
3. **If a fresh flash still won't boot, let the card settle first:** put it in a
   reader for a minute, **safely eject**, *then* into the Pi. A freshly written
   card's controller is still flushing after Imager's verify; booting it too soon
   can misread it. (In practice this felt like "running commands on the card fixed
   it" — it was really the time powered in the reader plus the clean reseat, not
   the commands.)
4. **If it keeps failing on known-good cards**, the Pi's **SD slot is failing** —
   a ~$15 Zero 2 W fixes it, and your image, cards, workflow and captures are all
   unaffected (drop the same card into the new board).

> The root cause of this whole failure mode is almost always **cutting power to a
> running unit** — see *Running on battery* below. Shut down cleanly and you rarely
> see it.

### Running on battery (and shutting down cleanly)

Powered from a battery with no data cable, the unit boots straight into **AUTO**
and captures on its own — but there's a catch: the web UI's **Shutdown** button
and SSH both live on the USB link at `10.0.0.2`, which only exists while it's
plugged into your computer. **In the field, on battery, there is no way to reach
them.** Yanking the power instead risks corrupting the SD card (a dirty
filesystem that may hang on the next boot).

How you shut down cleanly depends on your battery:

- **A smart battery board (PiSugar 2/3, recommended).** It reports its real
  charge level over I²C, so the unit can shut *itself* down before the battery
  dies. The plugin ships **disabled** (it has nothing to talk to on a unit with
  no board); if you have a PiSugar, enable it and it will do a clean halt at
  **10%** then cut power. A PiSugar also has a **physical button** for a clean
  manual shutdown with no screen or network. In a `conf.d` drop-in (e.g.
  `/etc/pwnagotchi/conf.d/20-pisugar.toml`, so the web UI can't clobber it):
  ```toml
  main.plugins.pisugarx.enabled = true
  main.plugins.pisugarx.lowpower_shutdown_level = 10   # halt at this battery %
  ```
  The plugin is harmless if no PiSugar is attached — it finds no I²C device, says
  so once in the log, and stays idle.

- **A dumb USB power bank.** The Pi can't read its charge level (no data line, no
  fuel gauge), so **automatic low-battery shutdown isn't possible** — the bank
  just outputs 5 V until it dies.

  > ⚠️ **Never just unplug the power bank (or let it run flat).** Pulling power
  > from a running Pi corrupts the SD card and the unit will likely hang on its
  > next boot — exactly the failure that bricks these. To stop it cleanly when
  > it's on a power bank:
  >
  > 1. **Leave the power bank plugged in** (keep it running).
  > 2. Connect the **inner micro-USB (data) port to your computer** — now `usb0`
  >    comes up and you can reach it.
  > 3. Open the web UI at `http://10.0.0.2:8080` and click **Shutdown** (or
  >    `ssh pi@10.0.0.2` → `sudo shutdown -h now`).
  > 4. Wait ~15 s for the green LED to stop blinking, **then** remove power.

  If you run on battery often, a PiSugar (above) removes this hassle entirely —
  it shuts the unit down on its own before the battery dies, and has a physical
  button for a clean manual shutdown in the field.

Either way: **always shut down cleanly before cutting power** to protect the SD
card.

---

> Everything below is from the upstream project this fork is based on.

# Pwnagotchi
This is the main source for all forks:
- RPiZeroW (32bit) older versions work, no more new releases as it now more a legacy device
- RPiZero2W, RPi3, RPi4, RPi5 (64bit)

**For installation docs check out the [wiki](https://github.com/jayofelony/pwnagotchi/wiki)!**

If you want to sponsor this project you can use GH Sponsor or cryptocurrency:

[GH Sponsor](https://github.com/sponsors/jayofelony)

Or send some ethereum: 0x33ceC4Abe80fDE460a924d596d4dE31Bc0767bb6

**Proudly partnering with [PiSugar](https://www.pisugar.com)!!**

---

[Pwnagotchi](https://pwnagotchi.org/) is a Raspberry Pi leveraging [bettercap](https://www.bettercap.org/) that survives from its surrounding Wi-Fi environment to maximize the crackable WPA key material it captures (either passively, or by performing authentication and association attacks). This material is collected as PCAPNG files containing any form of handshake supported by [hashcat](https://hashcat.net/hashcat/), including [PMKIDs](https://www.evilsocket.net/2019/02/13/Pwning-WiFi-networks-with-bettercap-and-the-PMKID-client-less-attack/), 
full and half WPA handshakes.

![ui](https://i.imgur.com/X68GXrn.png)

The "old" Pwnagotchi used to have AI to help it learn from its environment, but since then AI seemed to destabilize the Wi-Fi firmware. So I have chosen to remove the AI completely to give the Pwnagotchi more up-time and longer battery life when taking it on a walk.

Multiple units within close physical proximity can "talk" to each other, advertising their presence to each other by broadcasting custom information elements using a parasite protocol [@evilsocket](https://x.com/evilsocket) built on top of the existing dot11 standard.

## Documentation

https://github.com/jayofelony/pwnagotchi/wiki 
https://pwnagotchi.org

## Links

| &nbsp;    | Official Links                                           |
|-----------|----------------------------------------------------------|
| Website   | [pwnagotchi.org](https://pwnagotchi.org/)                  |
| Chat      | [discord](https://discord.gg/PGgnzFbz4M) |
| Subreddit | [r/pwnagotchi](https://www.reddit.com/r/pwnagotchi/)     |

## License

`pwnagotchi` created by [@evilsocket](https://x.com/evilsocket) and updated by [us](https://github.com/jayofelony/pwnagotchi/graphs/contributors). It is released under the GPL3 license.
