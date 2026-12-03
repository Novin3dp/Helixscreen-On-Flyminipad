#!/bin/sh
# SPDX-License-Identifier: MIT
# Remove the FLY Mini Pad HelixScreen systemd service and optionally the app.

set -eu

SERVICE_NAME="helixscreen-flyminipad.service"
SERVICE_FILE="/etc/systemd/system/$SERVICE_NAME"
KLIPPERSCREEN_SERVICE="klipperscreen.service"
INSTALL_DIR="/data/helixscreen"
STATE_DIR="/data/helixscreen-flyminipad-state"
PURGE=0

say() { printf '%s\n' "[fly-helix] $*"; }
die() { printf '%s\n' "[fly-helix] ERROR: $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "Run this script as root."
command -v systemctl >/dev/null 2>&1 || die "systemctl not found."

case "${1:-}" in
    "") ;;
    --purge) PURGE=1 ;;
    -h|--help)
        echo "Usage: uninstall.sh [--purge]"
        echo "Default: remove the service and keep the app/settings in /data/helixscreen."
        echo "--purge: also remove /data/helixscreen and installer state/backups."
        exit 0
        ;;
    *) die "Unknown option: $1" ;;
esac

say "Stopping and disabling HelixScreen..."
systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
rm -f "$SERVICE_FILE"
systemctl daemon-reload

if [ -f "$STATE_DIR/klipperscreen-was-enabled" ]; then
    say "Restoring KlipperScreen boot activation..."
    systemctl enable "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || \
        say "WARNING: Could not enable $KLIPPERSCREEN_SERVICE (unit may not be installed)."
fi
if [ -f "$STATE_DIR/klipperscreen-was-active" ]; then
    say "Restoring KlipperScreen..."
    systemctl start "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || \
        say "WARNING: Could not start $KLIPPERSCREEN_SERVICE (unit may not be installed)."
fi

if [ "$PURGE" = "1" ]; then
    say "Removing HelixScreen files and installer state..."
    rm -rf "$INSTALL_DIR" "$STATE_DIR"
else
    rm -f "$STATE_DIR/klipperscreen-was-enabled" "$STATE_DIR/klipperscreen-was-active"
    say "Kept application and settings at $INSTALL_DIR."
    say "Run this script with --purge if you also want to delete them."
fi

say "Uninstall completed."
