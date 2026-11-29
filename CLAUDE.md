# kiosk-pi: notes for Claude

Raspberry Pi platform for the kiosk core (`../kiosk`, jewe/kiosk). Read the core's CLAUDE.md first.

- Features belong in the core, not here. This repo implements the core's `platform_*` hooks for the Pi
  (`platform.sh`), plus Pi-only setup (`core/`), services (`services/`), config rules (`config-check.jq`)
  and the SD image builder (`image/`).
- When the core adds or changes a hook: implement it in `platform.sh` (or name it on the `# inherits:` line
  when the PC version fits) and set `REQUIRES` to the core version that introduced it. `tests/hooks.sh` checks this.
- Kernel arguments only through `platform_cmdline_set`, config.txt only through `pi_config_block`.
- Test Pi (2026-11): Raspberry Pi 3B+ 1 GB, SD card, Wi-Fi, no monitor attached (use platform.force_outputs and
  screenshots). Its power supply is too weak (throttled 0x50005), handy for the power alerts.
- Run `tests/units.sh` in `docker run --privileged debian:trixie` on the Mac (Docker cannot mount the scratchpad:
  copy files in with docker cp).
