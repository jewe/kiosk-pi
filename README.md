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
- **Pi 3 (1 GB)**: works with limits. Fine for static, slideshow and video apps and light pages; heavy web apps run out of memory. Setup warns below 1.5 GB RAM.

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

## Status

See the table "Verified on hardware" below.

## Verified on hardware

| What | Pi 3B+ | Pi 4 | Pi 5 |
|---|---|---|---|
| (filled in by the hardware test) | | | |
