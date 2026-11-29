# kiosk-pi

The Raspberry Pi platform for [jewe/kiosk](https://github.com/jewe/kiosk): the same kiosk system (apps, config, services, monitoring, persistence, `kioskctl`) on a Raspberry Pi 3, 4 or 5 with **Raspberry Pi OS Lite 64-bit** (trixie or newer).

This repo holds only what is different on the Pi. All features live in the core repo and reach the Pi without a port.

## How the two repos fit together

```
/opt/kiosksystem     jewe/kiosk      the core, identical on PCs and Pis
/opt/kiosk-platform  jewe/kiosk-pi   this repo: Pi hooks, setup module, services, image builder
```

The core keeps everything that touches the hardware or the distribution behind `platform_*` hooks (list and contracts at the top of the core's `lib/platform-pc.sh`). On a Pi, the core's `lib/platform.sh` loads this repo's `platform.sh`, which replaces the hooks. On top of that:

| Here | Picked up by |
|---|---|
| `platform.sh` | every core script (through `lib/common.sh`) |
| `core/NN_*.sh` | `setup.sh`, sorted between the core modules; the same file name would replace a core module |
| `services/<name>/apply.sh` | `kioskctl apply`, after the core services |
| `config-check.jq` | `kioskctl check`, for the `platform:` section |
| `REQUIRES` | the minimum core version; `setup.sh`, `kioskctl update` and `doctor` check it |

**Keeping in sync.** `kioskctl update` pulls both repos. In the core, `tools/lint-platform.sh` (pre-commit) rejects platform-specific code outside the platform layer, so a new feature either works everywhere or adds a hook. `tests/hooks.sh` fails as soon as the core has a hook this repo does not implement. The GitHub CI runs it daily against core `main`, so a core change that needs Pi work turns the CI red.

## What differs from the PC

| | PC (core) | Raspberry Pi (here) |
|---|---|---|
| Install | autoinstall ISO | `image/make-sd.sh`: Pi OS image plus cloud-init first boot |
| Kernel arguments | GRUB drop-ins | `/boot/firmware/cmdline.txt`, rebuilt from `/etc/kiosk/cmdline.base` and groups in `/etc/kiosk/cmdline.d/` |
| Firmware settings | – | marked blocks in `config.txt` (`# >>> kiosk:<name>`) |
| Read-only root | dracut `rd.overlay` | `overlayroot=tmpfs:recurse=0` (initramfs-tools); `/boot/firmware` and `/opt/kiosk` stay writable |
| Data volume | LVM volume `kiosk-data` | partition 3 `kiosk-data`, made on first boot |
| GPU | Intel / AMD / nvidia drivers, VA-API | vc4 KMS, Xorg modesetting with glamor, no VA-API |
| Browser | Chrome or Chromium | Chromium only (no Google Chrome for Linux on ARM); `chrome.browser: chrome` falls back to it |
| Unattended updates | Ubuntu security | Debian security plus the Raspberry Pi archive (kernel, firmware) |
| `performance.low_latency` | shallow C-states | not supported (warning) |
| Extra | – | power supply and throttling: metrics, `kioskctl status`, alert service |

## Models

- **Pi 4 and Pi 5**: the targets. The Pi 5 has no H.264 hardware decoder (only HEVC), so H.264 video is decoded in software. Untested so far (see Status).
- **Pi 3 (1 GB)**: works with limits. Fine for static and slideshow apps and light pages; heavy web apps run out of memory, and video is limited (see Known limits). Setup warns below 1.5 GB RAM.

The installed system is generic. A card prepared on one model boots in another, and model-specific settings belong in `platform:` in the config.

## Install

### A. New card (recommended)

On the Mac, with the Raspberry Pi OS Lite 64-bit image downloaded:

```sh
image/make-sd.sh --image ~/Downloads/2026-10-06-raspios-trixie-arm64-lite.img.xz \
    --hostname kiosk-pi-01 --disk /dev/disk4 [--wifi MySSID] [--root-size 8G]
```

It asks for the console password (and the WLAN key with `--wifi`), writes the image and prepares the first boot:
- host name
- admin `kioskadmin` with your SSH key, sudo without password, SSH key-only
- `/boot/firmware/kiosk-firstboot.sh`, which sizes the root partition to `--root-size` and turns the rest into the data partition `/opt/kiosk` (when at least 2 GiB remain), then clones both repos

`--auto-setup` also runs `setup.sh` at first boot. To prepare a card that Raspberry Pi Imager already wrote, pass `--boot /Volumes/bootfs` instead of `--disk`. First-boot log: `/var/log/kiosk-firstboot.log`.

Then continue as on a PC (core README, steps 2 to 7):

```sh
ssh kioskadmin@kiosk-pi-01.local
sudo /opt/kiosksystem/setup.sh
sudo /opt/kiosksystem/apps/web/install.sh
```

### B. Existing Raspberry Pi OS Lite 64-bit

```sh
curl -fsSL https://raw.githubusercontent.com/jewe/kiosk-pi/main/bootstrap.sh | sudo bash
sudo /opt/kiosksystem/setup.sh
```

This path has no data partition (the root already fills the card), so `data` mode behaves like `locked`.

## Config: `platform:`

```yaml
platform:
  force_outputs: ["HDMI-A-1:1920x1080@60"]   # output counts as connected with this mode: X starts even when
                                             # the screen is off or plugged in later (kernel video=...D)
  config_txt: ["hdmi_enable_4kp60=1"]        # extra config.txt lines (block kiosk:user)
  cmdline: ["usbcore.autosuspend=-1"]        # extra kernel arguments; "-word" removes one
  power_alert: true                          # journal + Telegram on under-voltage / throttling (default true)
```

All of these take effect after a reboot.

## Power supply

`vcgencmd get_throttled` shows up in three places:
- the metrics line (`throttled`, `undervoltage`, `undervoltage_seen`, `throttling`, `throttling_seen`)
- `kioskctl status` (`power: ok` or what happened)
- the `kiosk-power` timer, which reports every new event once per boot

Under-voltage is the most common cause of unstable Pis. Use the official power supply (Pi 3: 5.1 V 2.5 A, Pi 4: 5.1 V 3 A, Pi 5: 5.1 V 5 A).

## Tests

```sh
tests/hooks.sh ../kiosk          # every core hook implemented here, REQUIRES <= core VERSION
sudo tests/units.sh ../kiosk     # Linux: cmdline.txt groups, config.txt blocks, origins, first-boot partitioning
```

On the Mac: `docker run --privileged debian:trixie` with both repos copied in (see `.github/workflows/ci.yml` for the packages).

## Verified on hardware

Test device: Raspberry Pi 3B+ (1 GB, SD card, Wi-Fi, no monitor), Raspberry Pi OS Lite 64-bit 2026-10-06 (trixie,
kernel 6.18), core 0.2.97 / kiosk-pi 0.1.2, 2026-11-29. Its power supply is too weak (throttled `0x50005`, CPU capped
at 600 MHz), so performance numbers from it are not representative.

| What | Pi 3B+ | Pi 4 | Pi 5 |
|---|---|---|---|
| cloud-init first boot (host name, admin + key, both repos cloned) | ok (re-run on a used card) | – | – |
| first-boot partitioning (root + data partition) | loop-device test only | – | – |
| `make-sd.sh` writing a card | not yet run on a card | – | – |
| `setup.sh` (all modules, ~18 min) | ok | – | – |
| `kioskctl doctor` | 20/20 ok | – | – |
| web app, Chromium 156, full screen | ok | – | – |
| `chrome://gpu`: canvas, compositing, raster, video decode, WebGL accelerated (VC4 V3D 2.1) | ok | – | – |
| `platform.force_outputs` without a monitor (1920x1080) | ok | – | – |
| persistence locked → reboot → rw (switched from inside the overlay) | ok | – | – |
| `kioskctl update` (pulls both repos) | ok | – | – |
| status / metrics / power alert (journal) | ok | – | – |
| power alert via Telegram | not configured | – | – |
| `bench info` | ok | – | – |

## Known limits

- **Pi 3 video:** mpv's default `--hwdec=auto-safe` decodes in software. `v4l2m2m-copy` uses the hardware decoder,
  but the copy back is expensive. Under the test Pi's throttling both dropped frames at 720p30 and 1080p60 was out
  of reach. Measure again with a proper power supply before relying on video on a Pi 3.
- **Pi 3 `kioskctl status`:** "? packages upgradable", because the apt simulation takes ~30 s and the status
  stops after 8 s.
- **TearFree:** the Xorg of Raspberry Pi OS (21.1) ignores `Option "TearFree"` (log: "not used"), like the PCs'
  modesetting.
- **No data partition after the fact:** without LVM, `kioskctl storage init` cannot add a data volume on the Pi.
  Use `make-sd.sh` (path A) when you need `data` mode.
- **Re-running first boot on a used card:** Raspberry Pi OS's cloud-init renames the existing uid-1000 user to the
  new admin, home directory included.
