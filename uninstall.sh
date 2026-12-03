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
RESTORE_DEFAULT_UI=0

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

say "Stopping the HelixScreen systemd service..."
systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true

# Also stop manually launched HelixScreen processes. Earlier device testing
# used nohup or an interactive SSH shell, so those processes are not children
# of the systemd unit and would survive "systemctl stop".
say "Stopping any manually launched HelixScreen processes..."
for proc_dir in /proc/[0-9]*; do
    [ -r "$proc_dir/cmdline" ] || continue
    pid=${proc_dir#/proc/}
    [ "$pid" = "$" ] && continue
    cmdline="$(tr '\000' ' ' < "$proc_dir/cmdline" 2>/dev/null || true)"
    case "$cmdline" in
        *"/data/helixscreen/bin/helix-launcher.sh"*|*"/data/helixscreen/bin/helix-screen"*|*"/data/helixscreen/bin/helix-watchdog"*|*"/data/helixscreen/bin/helix-splash"*)
            kill -TERM "$pid" 2>/dev/null || true
            ;;
    esac
done
sleep 2
# Force-stop only matching HelixScreen processes that ignored SIGTERM.
for proc_dir in /proc/[0-9]*; do
    [ -r "$proc_dir/cmdline" ] || continue
    pid=${proc_dir#/proc/}
    [ "$pid" = "$" ] && continue
    cmdline="$(tr '\000' ' ' < "$proc_dir/cmdline" 2>/dev/null || true)"
    case "$cmdline" in
        *"/data/helixscreen/bin/helix-launcher.sh"*|*"/data/helixscreen/bin/helix-screen"*|*"/data/helixscreen/bin/helix-watchdog"*|*"/data/helixscreen/bin/helix-splash"*)
            kill -KILL "$pid" 2>/dev/null || true
            ;;
    esac
done

rm -f "$SERVICE_FILE"
systemctl daemon-reload

# Restore the KlipperScreen state recorded by the installer. If this
# uninstaller is used with a manually tested HelixScreen (no state record),
# start KlipperScreen so the Mini Pad does not remain blank.
if [ -f "$STATE_DIR/klipperscreen-state-recorded" ]; then
    if [ -f "$STATE_DIR/klipperscreen-was-enabled" ]; then
        systemctl enable "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || \
            say "WARNING: Could not enable $KLIPPERSCREEN_SERVICE."
    else
        systemctl disable "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi

    if [ -f "$STATE_DIR/klipperscreen-was-active" ]; then
        systemctl start "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || \
            say "WARNING: Could not start $KLIPPERSCREEN_SERVICE."
    else
        systemctl stop "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || true
    fi
else
    RESTORE_DEFAULT_UI=1
    say "No previous KlipperScreen state was recorded; restoring the default Mini Pad UI."
    systemctl start "$KLIPPERSCREEN_SERVICE" >/dev/null 2>&1 || \
        say "WARNING: Could not start $KLIPPERSCREEN_SERVICE (unit may not be installed)."
fi

if [ "$PURGE" = "1" ]; then
    say "Removing HelixScreen files and installer state..."
    rm -rf "$INSTALL_DIR" "$STATE_DIR"
else
    rm -f "$STATE_DIR/klipperscreen-was-enabled" "$STATE_DIR/klipperscreen-was-active" "$STATE_DIR/klipperscreen-state-recorded"
    say "Kept application and settings at $INSTALL_DIR."
    say "Run this script with --purge if you also want to delete them."
fi

say "Uninstall completed."
