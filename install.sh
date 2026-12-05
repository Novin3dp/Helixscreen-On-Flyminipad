#!/bin/sh
# SPDX-License-Identifier: MIT
# Install HelixScreen on Mellow FLY Mini Pad (capacitive / FlyOS-Fast H3).
# The upstream HelixScreen archive is downloaded directly and SHA-256 verified.

set -eu
umask 022

UPSTREAM_VERSION="v1.1.1"
ASSET_NAME="helixscreen-cc1.zip"
ASSET_URL="https://github.com/prestonbrown/helixscreen/releases/download/${UPSTREAM_VERSION}/${ASSET_NAME}"
ASSET_SHA256="448d1d680e2dee0e589c890da738b711f022c547ffbe43344bc15a1b734f9301"

INSTALL_DIR="/data/helixscreen"
# Moonraker/Mainsail config root on the supported FlyOS-Fast image.
PRINTER_CONFIG_DIR="/usr/share/printer_data/config"
HELIXSCREEN_USER_CONFIG_DIR="${PRINTER_CONFIG_DIR}/helixscreen"
STATE_DIR="/data/helixscreen-flyminipad-state"
SERVICE_NAME="helixscreen-flyminipad.service"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}"
KLIPPERSCREEN_SERVICE="klipperscreen.service"

say() { printf '%s\n' "[fly-helix] $*"; }
warn() { printf '%s\n' "[fly-helix] WARNING: $*" >&2; }
die() { printf '%s\n' "[fly-helix] ERROR: $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "Run this installer as root (FlyOS normally logs in as root)."
[ -r /etc/os-release ] || die "/etc/os-release is missing; this installer targets FlyOS-Fast."
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = "flyos-fast" ] || die "Unsupported OS ID '${ID:-unknown}'. Expected flyos-fast."
case "$(uname -m)" in
    armv7l|armv7*) ;;
    *) die "Unsupported CPU architecture '$(uname -m)'. This package is for 32-bit ARMv7." ;;
esac

for cmd in id uname systemctl curl unzip sha256sum python3 awk grep sed cat cp mv mkdir rm chmod date sleep; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

[ -e /dev/fb0 ] || die "/dev/fb0 not found. The Mini Pad display driver is not ready."
[ -r /proc/bus/input/devices ] || die "/proc/bus/input/devices is not readable."
[ -d /etc/systemd/system ] || die "/etc/systemd/system not found; systemd is required."
[ -w /etc/systemd/system ] || die "/etc/systemd/system is not writable."
mkdir -p /data
[ -w /data ] || die "/data is not writable."
[ -d "$PRINTER_CONFIG_DIR" ] || die "Moonraker config directory $PRINTER_CONFIG_DIR was not found."
[ -w "$PRINTER_CONFIG_DIR" ] || die "Moonraker config directory $PRINTER_CONFIG_DIR is not writable."

TOUCH_DEVICE="$(awk '
    /Name="Goodix Capacitive TouchScreen"/ { goodix=1; next }
    goodix && /^H: Handlers=/ {
        n=split($0, fields, /[[:space:]]+/)
        for (i=1; i<=n; i++) {
            if (fields[i] ~ /^event[0-9]+$/) {
                print "/dev/input/" fields[i]
                exit
            }
        }
    }
    goodix && /^$/ { goodix=0 }
' /proc/bus/input/devices)"

if [ -z "$TOUCH_DEVICE" ] && grep -q 'Goodix Capacitive TouchScreen' /proc/bus/input/devices && [ -e /dev/input/event0 ]; then
    TOUCH_DEVICE="/dev/input/event0"
fi
[ -n "$TOUCH_DEVICE" ] || die "Goodix Capacitive TouchScreen was not detected."
[ -e "$TOUCH_DEVICE" ] || die "Detected touchscreen device $TOUCH_DEVICE does not exist."

FB_SIZE="$(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null || true)"
[ -n "$FB_SIZE" ] || warn "Could not read framebuffer size; continuing because /dev/fb0 exists."
if [ -n "$FB_SIZE" ] && [ "$FB_SIZE" != "480,320" ]; then
    warn "Framebuffer reports $FB_SIZE (the tested Mini Pad is 480,320). UI size will still be set to tiny/480x320."
fi

WORK_DIR="/data/.helixscreen-install.$$"
STAGE_DIR="${WORK_DIR}/stage"
ARCHIVE="${WORK_DIR}/${ASSET_NAME}"
STAMP="$(date '+%Y%m%d-%H%M%S' 2>/dev/null || echo now)"
OLD_DIR="${INSTALL_DIR}.backup.${STAMP}"
SAVED_SETTINGS="${WORK_DIR}/settings.json.saved"
SAVED_ENV="${WORK_DIR}/helixscreen.env.saved"
LEGACY_SETTINGS_BACKUP="${STATE_DIR}/settings.legacy.${STAMP}.json"
HAD_OLD_DIR=0
HAD_VALID_SETTINGS=0
HAD_SETTINGS=0
HAD_ENV=0

cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT HUP INT TERM

say "Checking FlyOS-Fast / ARMv7 / framebuffer / Goodix touchscreen..."
say "Detected touchscreen: $TOUCH_DEVICE"
say "Downloading upstream HelixScreen $UPSTREAM_VERSION..."
mkdir -p "$WORK_DIR" "$STAGE_DIR" "$STATE_DIR"

curl -fL --retry 5 --retry-delay 10 --retry-max-time 1800 --connect-timeout 60 --max-time 1800 -o "$ARCHIVE" "$ASSET_URL"     || die "HelixScreen download failed."
ACTUAL_SHA256="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
[ "$ACTUAL_SHA256" = "$ASSET_SHA256" ] || die "SHA-256 mismatch. Expected $ASSET_SHA256, got $ACTUAL_SHA256."

say "Checksum verified. Extracting package..."
unzip -q "$ARCHIVE" -d "$STAGE_DIR"
[ -x "$STAGE_DIR/bin/helix-screen" ] || die "Archive does not contain bin/helix-screen."
[ -x "$STAGE_DIR/bin/helix-launcher.sh" ] || die "Archive does not contain bin/helix-launcher.sh."
[ -f "$STAGE_DIR/config/settings.json.template" ] || die "Archive does not contain config/settings.json.template."
chmod +x "$STAGE_DIR/bin/helix-screen" "$STAGE_DIR/bin/helix-launcher.sh"

# Preserve a current HelixScreen config across reinstall/upgrade. Old CC1
# settings shipped by the device-test package have no config_version and are
# backed up rather than copied to the generic FLY Mini Pad install.
if [ -f "$INSTALL_DIR/config/settings.json" ]; then
    HAD_SETTINGS=1
    cp "$INSTALL_DIR/config/settings.json" "$SAVED_SETTINGS"
    if grep -Eq '"config_version"[[:space:]]*:' "$SAVED_SETTINGS"; then
        HAD_VALID_SETTINGS=1
    fi
fi

if [ "$HAD_VALID_SETTINGS" = "1" ]; then
    cp "$SAVED_SETTINGS" "$STAGE_DIR/config/settings.json"
else
    cp "$STAGE_DIR/config/settings.json.template" "$STAGE_DIR/config/settings.json"
    if [ "$HAD_SETTINGS" = "1" ]; then
        mkdir -p "$STATE_DIR"
        cp "$SAVED_SETTINGS" "$LEGACY_SETTINGS_BACKUP"
        warn "Previous settings did not contain config_version; saved a backup at $LEGACY_SETTINGS_BACKUP and created generic FLY settings."
    fi
fi

# Preserve an existing environment file during reinstall/upgrade as well.
# This also follows the Mainsail-visible symlink created by this installer.
if [ -f "$INSTALL_DIR/config/helixscreen.env" ]; then
    cp "$INSTALL_DIR/config/helixscreen.env" "$SAVED_ENV"
    HAD_ENV=1
fi

# Apply only FLY Mini Pad-specific values; preserve all other settings on upgrades.
python3 - "$STAGE_DIR/config/settings.json" "$TOUCH_DEVICE" <<'PY'
import json
import sys

path, touch_device = sys.argv[1:3]
with open(path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

cfg.setdefault("wizard_completed", False)
cfg.setdefault("language", "en")
cfg["disable_sound"] = True

display = cfg.setdefault("display", {})
display.setdefault("rotate", 0)
display["animations_enabled"] = False
# The FLY Mini Pad's ST7796 framebuffer is already managed by FlyOS.
# Avoid unsupported hardware-blank/backlight ioctls during screen sleep.
display["backlight_enable_ioctl"] = False
display["sleep_backlight_off"] = False

input_cfg = cfg.setdefault("input", {})
input_cfg["touch_device"] = touch_device

printers = cfg.setdefault("printers", {})
default_printer = printers.setdefault("default", {})
default_printer["moonraker_host"] = "127.0.0.1"
default_printer["moonraker_port"] = 7125
default_printer.setdefault("name", "3D Printer")

with open(path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY

cat > "$STAGE_DIR/config/helixscreen.env" <<'EOF'
# FLY Mini Pad: use its 480x320 ST7796 framebuffer.
HELIX_DISPLAY_BACKEND=fbdev
HELIX_FB_DEVICE=/dev/fb0
HELIX_SCREEN_SIZE=tiny
HELIX_LOG_DEST=journal
EOF
if [ "$HAD_ENV" = "1" ]; then
    cp "$SAVED_ENV" "$STAGE_DIR/config/helixscreen.env"
fi
chmod 0644 "$STAGE_DIR/config/helixscreen.env" "$STAGE_DIR/config/settings.json"

# Publish only the two user-editable files in Mainsail's Configuration view.
# Existing files in the Moonraker config directory are authoritative and are
# never overwritten; on first install the staged defaults are copied there.
say "Publishing HelixScreen settings to Mainsail Configuration..."
mkdir -p "$HELIXSCREEN_USER_CONFIG_DIR"
publish_user_config_file() {
    file="$1"
    app_file="$STAGE_DIR/config/$file"
    user_file="$HELIXSCREEN_USER_CONFIG_DIR/$file"

    [ -f "$app_file" ] || die "Staged HelixScreen config file is missing: $app_file"
    if [ -L "$user_file" ] && [ ! -e "$user_file" ]; then
        die "Mainsail config file is a broken symlink: $user_file"
    fi
    if [ -e "$user_file" ] && [ ! -f "$user_file" ]; then
        die "Mainsail config path exists but is not a regular file: $user_file"
    fi

    if [ ! -e "$user_file" ]; then
        cp -p "$app_file" "$user_file"
        say "Created Mainsail config file: $user_file"
    else
        say "Preserving existing Mainsail config file: $user_file"
    fi

    rm -f "$app_file"
    ln -s "$user_file" "$app_file"
}
publish_user_config_file "settings.json"
publish_user_config_file "helixscreen.env"

# The FLY Mini Pad C display uses an ST7796 controller on SPI0.
# Raise the Device Tree maximum clock from 40 MHz to 64 MHz for every
# rotation variant of this capacitive-display overlay. Keep a private backup
# so uninstall.sh can restore only files changed by this installer.
say "Configuring the FLY Mini Pad ST7796 display SPI maximum frequency (64 MHz)..."
if ! python3 - <<'PY'
from pathlib import Path
import os
import shutil
import sys

dtbs = Path("/boot/dtbs")
old = bytes.fromhex("02 62 5a 00")  # 40,000,000 Hz, big-endian
new = bytes.fromhex("03 d0 90 00")  # 64,000,000 Hz, big-endian
backup_suffix = ".bak-helixscreen-40mhz"
overlays = sorted(dtbs.glob("sun8i-h3-FLY-MiniPad-C-*.dtbo")) if dtbs.is_dir() else []

if not overlays:
    print("[fly-helix] WARNING: No FLY Mini Pad C display overlays found in /boot/dtbs; SPI setting was not changed.", file=sys.stderr)
    sys.exit(1)

plans = []
for overlay in overlays:
    if overlay.is_symlink() or not overlay.is_file():
        raise RuntimeError("Refusing to modify non-regular overlay: {}".format(overlay))
    data = overlay.read_bytes()
    old_count = data.count(old)
    new_count = data.count(new)
    if old_count == 1 and new_count == 0:
        backup = Path(str(overlay) + backup_suffix)
        if backup.exists() and backup.read_bytes() != data:
            raise RuntimeError("Existing backup differs from current overlay; refusing to overwrite: {}".format(backup))
        plans.append((overlay, data, backup))
    elif old_count == 0 and new_count == 1:
        print("[fly-helix] Already configured: {}".format(overlay))
    else:
        raise RuntimeError(
            "Unexpected SPI frequency markers in {} (40 MHz occurrences: {}, 64 MHz occurrences: {})."
            .format(overlay, old_count, new_count)
        )

# Preflight every overlay before writing any file.
for overlay, data, backup in plans:
    if not backup.exists():
        shutil.copy2(str(overlay), str(backup))

for overlay, data, backup in plans:
    patched = data.replace(old, new, 1)
    temp = Path(str(overlay) + ".helixscreen.tmp")
    try:
        temp.write_bytes(patched)
        os.chmod(str(temp), overlay.stat().st_mode & 0o777)
        os.replace(str(temp), str(overlay))
    finally:
        if temp.exists():
            temp.unlink()
    print("[fly-helix] Set 64 MHz: {} (backup: {})".format(overlay, backup))

if not plans:
    print("[fly-helix] All FLY Mini Pad C display rotation overlays already request 64 MHz.")
PY
then
    warn "Could not apply the 64 MHz display SPI setting. HelixScreen installation will continue; inspect /boot/dtbs and the warning above."
fi

say "If any display overlay was changed above, reboot once to activate the new Device Tree SPI limit."

# Stop an existing Helix service before replacing its files.
systemctl stop "$SERVICE_NAME" >/dev/null 2>&1 || true

if [ -d "$INSTALL_DIR" ]; then
    say "Existing HelixScreen directory found; keeping a rollback copy at $OLD_DIR"
    mv "$INSTALL_DIR" "$OLD_DIR"
    HAD_OLD_DIR=1
fi

if ! mv "$STAGE_DIR" "$INSTALL_DIR"; then
    if [ "$HAD_OLD_DIR" = "1" ] && [ -d "$OLD_DIR" ]; then
        mv "$OLD_DIR" "$INSTALL_DIR"
    fi
    die "Could not move the application into $INSTALL_DIR."
fi

cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=HelixScreen on Mellow FLY Mini Pad
Documentation=https://github.com/Novin3dp/Helixscreen-On-Flyminipad
After=network.target systemd-udev-settle.service
Wants=systemd-udev-settle.service

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
EnvironmentFile=-$INSTALL_DIR/config/helixscreen.env
ExecStartPre=/bin/sh -c '[ -e /dev/fb0 ] && [ -e "$TOUCH_DEVICE" ]'
ExecStart=$INSTALL_DIR/bin/helix-launcher.sh --moonraker ws://127.0.0.1:7125 --size tiny --no-sound
Restart=on-failure
RestartSec=5
TimeoutStartSec=300
TimeoutStopSec=60
KillMode=mixed
StandardOutput=journal
StandardError=journal
SyslogIdentifier=helixscreen-flyminipad
Environment=HELIX_SERVICE_RESTARTS=1

[Install]
WantedBy=multi-user.target
EOF
chmod 0644 "$SERVICE_FILE"

systemctl daemon-reload

# Record the exact KlipperScreen state, then stop it to release fb0.
# The separate state-recorded marker distinguishes "previously disabled" from
# "this installer never recorded a state" in the uninstaller.
: > "$STATE_DIR/klipperscreen-state-recorded"
if systemctl is-enabled --quiet "$KLIPPERSCREEN_SERVICE" 2>/dev/null; then
    : > "$STATE_DIR/klipperscreen-was-enabled"
fi
if systemctl is-active --quiet "$KLIPPERSCREEN_SERVICE" 2>/dev/null; then
    : > "$STATE_DIR/klipperscreen-was-active"
fi
systemctl disable --now "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true

say "Enabling and starting $SERVICE_NAME..."
if ! systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || ! systemctl restart "$SERVICE_NAME"; then
    warn "HelixScreen service failed to start. Restoring KlipperScreen if it was previously active/enabled."
    systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
    if [ -f "$STATE_DIR/klipperscreen-was-enabled" ]; then
        systemctl enable "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi
    if [ -f "$STATE_DIR/klipperscreen-was-active" ]; then
        systemctl start "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi
    if [ "$HAD_OLD_DIR" = "1" ] && [ -d "$OLD_DIR" ]; then
        rm -rf "$INSTALL_DIR"
        mv "$OLD_DIR" "$INSTALL_DIR"
    fi
    die "HelixScreen did not start. Check: journalctl -u $SERVICE_NAME -n 100 --no-pager"
fi

sleep 3
if ! systemctl is-active --quiet "$SERVICE_NAME"; then
    warn "Service is not active. Restoring KlipperScreen if it was previously active/enabled."
    systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
    if [ -f "$STATE_DIR/klipperscreen-was-enabled" ]; then
        systemctl enable "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi
    if [ -f "$STATE_DIR/klipperscreen-was-active" ]; then
        systemctl start "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi
    if [ "$HAD_OLD_DIR" = "1" ] && [ -d "$OLD_DIR" ]; then
        rm -rf "$INSTALL_DIR"
        mv "$OLD_DIR" "$INSTALL_DIR"
    fi
    die "HelixScreen service is not active. Check: journalctl -u $SERVICE_NAME -n 100 --no-pager"
fi

say "Installation completed."
say "HelixScreen service: systemctl status $SERVICE_NAME --no-pager"
say "Live logs: journalctl -u $SERVICE_NAME -f"
say "Moonraker: ws://127.0.0.1:7125"
if [ "$HAD_OLD_DIR" = "1" ]; then
    say "Previous application directory retained at: $OLD_DIR"
fi
say "Uninstall/restore KlipperScreen: see the repository README or run uninstall.sh."
