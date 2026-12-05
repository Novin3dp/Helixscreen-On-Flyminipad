# HelixScreen on FLY Mini Pad

One-command installer for **HelixScreen on the Mellow FLY Mini Pad (capacitive-touch / H3 / FlyOS-Fast)**.

> **Status: early / device-tested.** The installer is based on the FLY Mini Pad configuration tested with FlyOS-Fast v1.3.8, a 480×320 ST7796 framebuffer and the Goodix capacitive touchscreen. Other FLY boards and FlyOS versions are not yet validated.

## Quick install

Run this on the FLY Mini Pad over SSH as `root`:

```sh
curl -fsSL https://raw.githubusercontent.com/Novin3dp/Helixscreen-On-Flyminipad/main/install.sh | sh
```

The installer pins the upstream HelixScreen **v1.1.1** ARM32 static package and verifies its SHA-256 before extracting it.

If you prefer to inspect the script before running it:

```sh
curl -fsSLo /data/helixscreen-install.sh https://raw.githubusercontent.com/Novin3dp/Helixscreen-On-Flyminipad/main/install.sh
sed -n '1,260p' /data/helixscreen-install.sh
sh /data/helixscreen-install.sh
```

## What it does

1. Checks that the device looks like FlyOS-Fast on 32-bit ARM and that the framebuffer and Goodix touchscreen are present.
2. Downloads the official `helixscreen-cc1.zip` asset from the upstream HelixScreen v1.1.1 release.
3. Verifies the pinned SHA-256 checksum.
4. Installs the application under `/data/helixscreen` (the FlyOS root filesystem is read-only).
5. Creates Fly Mini Pad settings for `/dev/fb0`, the detected Goodix `/dev/input/eventN`, 480×320, and local Moonraker at `127.0.0.1:7125`.
6. Publishes `settings.json` and `helixscreen.env` under `/usr/share/printer_data/config/helixscreen` so they are visible in Mainsail's **Machine → Configuration** view. The installed HelixScreen config files are symlinked to these user-visible files.
7. Creates and enables `helixscreen-flyminipad.service`.
8. Stops/disables KlipperScreen to avoid two applications competing for the display. Its previous enabled/active state is recorded and can be restored by uninstalling.
9. Sets `spi-max-frequency` to **64 MHz** in the FLY Mini Pad C (ST7796) display Device Tree overlays for every matching rotation variant present on the device. The original overlays are backed up before modification.

### Mainsail configuration access

The installer exposes only these two editable HelixScreen files in Mainsail:

- `/usr/share/printer_data/config/helixscreen/settings.json`
- `/usr/share/printer_data/config/helixscreen/helixscreen.env`

On a first install, the installer copies the defaults into this directory. If either file already exists, it is preserved rather than overwritten. The corresponding files under `/data/helixscreen/config` are symbolic links to the Mainsail-visible copies, so edits made through Mainsail are the same files HelixScreen reads. Reinstalling or upgrading keeps these files and their contents. No additional `user` directory or unrelated HelixScreen package files are exposed.

The installer does **not** install Debian packages, change Klipper firmware, edit `printer.cfg`, or start a print.

### Display SPI setting

The installer updates the `spi-max-frequency` property in `/boot/dtbs/sun8i-h3-FLY-MiniPad-C-*.dtbo` from 40 MHz to 64 MHz. It keeps the original file beside the overlay with the suffix `.bak-helixscreen-40mhz`; reinstalling is safe and does not overwrite that backup. On uninstall, the original overlay is restored only when the current file still contains the 64 MHz value set by this installer. If the file was changed manually afterward, it is left untouched and the backup is retained. The Device Tree value is a requested maximum, not a measurement of the physical SPI clock; the actual SCK frequency depends on the kernel driver and clock divider. A reboot is required after the installer changes an overlay; the installer does not reboot the device automatically.

## Status and logs

```sh
systemctl status helixscreen-flyminipad --no-pager
journalctl -u helixscreen-flyminipad -f
```

The UI connects to the local Moonraker instance at `ws://127.0.0.1:7125`.

## Uninstall / restore KlipperScreen

Run:

```sh
curl -fsSL https://raw.githubusercontent.com/Novin3dp/Helixscreen-On-Flyminipad/main/uninstall.sh | sh
```

This stops and removes the HelixScreen service and restores KlipperScreen if it was enabled or active before installation. By default it keeps `/data/helixscreen` and your settings. The Mainsail-visible files under `/usr/share/printer_data/config/helixscreen` are kept even when `--purge` is used, to avoid deleting user configuration.

To also remove the HelixScreen application and installer state (while keeping Mainsail-visible user settings):

```sh
curl -fsSL https://raw.githubusercontent.com/Novin3dp/Helixscreen-On-Flyminipad/main/uninstall.sh | sh -s -- --purge
```

## Requirements / compatibility

- Mellow FLY Mini Pad, capacitive-touch model
- FlyOS-Fast (tested on v1.3.8, H3)
- `uname -m` reports `armv7l`
- Display framebuffer: `/dev/fb0` (tested at 480×320, 16 bpp)
- Goodix Capacitive TouchScreen exposed as an input event device
- systemd, curl, unzip, sha256sum and Python 3
- SSH access as root

This is **not** an installer for BTT Pi/CB1, Debian, Raspberry Pi OS, FLY-Lite, HDMI displays, or resistive-touch Mini Pad variants.

## Version pinning and upstream

- HelixScreen project: https://github.com/prestonbrown/helixscreen
- Pinned release: https://github.com/prestonbrown/helixscreen/releases/tag/v1.1.1
- This repository downloads the upstream release asset; it does not repackage or modify the HelixScreen binary.
- The upstream HelixScreen project and its binaries retain their own license. See the upstream repository for its licensing terms.

The release version and checksum in `install.sh` are deliberately pinned. Update them only after testing a newer release on the FLY Mini Pad.

## Known limitations

- The target device has approximately 490 MiB RAM. HelixScreen is functional in the tested setup, but heavy G-code previews may be slower than on larger hosts.
- Touch calibration should be completed in the HelixScreen first-run wizard.
- This project is community-maintained and is not affiliated with Mellow or the HelixScreen maintainers.
