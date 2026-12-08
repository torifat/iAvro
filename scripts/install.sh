#!/bin/bash
# Install (or update/uninstall) Avro Keyboard from a GitHub release, without needing
# an Apple Developer ID.
#
# Why this works: macOS only blocks unsigned/un-notarized apps that carry the
# "quarantine" flag, which browsers set on downloads. curl does not set it, so an
# app installed this way loads normally.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/s-m-saifullah/iAvro/master/scripts/install.sh | bash
#   ./scripts/install.sh [--uninstall]
#
# Environment (all optional):
#   REPO         GitHub repo to install from.  Default: s-m-saifullah/iAvro
#   VERSION      Release to install (e.g. 1.5.0). Default: the newest release, including pre-releases.
#   INSTALL_DIR  Where to install.             Default: ~/Library/Input Methods
#
# Read this script before piping it to bash. It only downloads one release DMG from
# the repo above, verifies its SHA256, and copies the app to INSTALL_DIR.

set -euo pipefail

REPO="${REPO:-s-m-saifullah/iAvro}"
VERSION="${VERSION:-}"
DEFAULT_DIR="${HOME}/Library/Input Methods"
INSTALL_DIR="${INSTALL_DIR:-${DEFAULT_DIR}}"
NAME="Avro Keyboard"
APP="${NAME}.app"
SYSTEM_COPY="/Library/Input Methods/${APP}"

die() { echo "error: $*" >&2; exit 1; }

# Only touch the running IME when operating on the real install location.
stop_running() {
  if [[ "${INSTALL_DIR}" == "${DEFAULT_DIR}" ]]; then
    killall "${NAME}" 2>/dev/null || true
    sleep 0.5
  fi
}

warn_system_copy() {
  if [[ -d "${SYSTEM_COPY}" && "${INSTALL_DIR}" == "${DEFAULT_DIR}" ]]; then
    echo
    echo "warning: another copy exists at ${SYSTEM_COPY}."
    echo "         Two copies share one bundle ID, and macOS may load the wrong one. Remove the old one:"
    echo "           sudo rm -rf \"${SYSTEM_COPY}\""
  fi
}

if [[ "${1:-}" == "--uninstall" ]]; then
  stop_running
  rm -rf "${INSTALL_DIR:?}/${APP}"
  echo "Removed ${INSTALL_DIR}/${APP}"
  echo "Now remove Avro Keyboard from System Settings → Keyboard → Input Sources → Edit…, then log out and back in."
  warn_system_copy
  exit 0
fi

[[ "$(uname -s)" == "Darwin" ]] || die "this installer is for macOS"

if [[ -n "${VERSION}" ]]; then
  TAG="v${VERSION#v}"
else
  # /releases/latest skips pre-releases, so list instead. plutil parses JSON on stock macOS.
  TAG="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases?per_page=1" \
    | plutil -extract 0.tag_name raw -o - - 2>/dev/null)" || die "could not find a release in ${REPO}"
fi
V="${TAG#v}"
DMG="Avro-Keyboard-${V}.dmg"
BASE="https://github.com/${REPO}/releases/download/${TAG}"

TMP="$(mktemp -d)"
MNT="${TMP}/mnt"
cleanup() {
  hdiutil detach "${MNT}" -quiet 2>/dev/null || true
  rm -rf "${TMP}"
}
trap cleanup EXIT

echo "==> Downloading ${DMG} (${TAG}) from ${REPO}"
curl -fL --progress-bar -o "${TMP}/${DMG}" "${BASE}/${DMG}" || die "download failed: ${BASE}/${DMG}"
curl -fsSL -o "${TMP}/${DMG}.sha256" "${BASE}/${DMG}.sha256" || die "checksum file missing for ${TAG}"

echo "==> Verifying checksum"
(cd "${TMP}" && shasum -a 256 -c "${DMG}.sha256" >/dev/null) || die "SHA256 mismatch; refusing to install"

echo "==> Mounting"
mkdir -p "${MNT}"
hdiutil attach -nobrowse -readonly -mountpoint "${MNT}" "${TMP}/${DMG}" >/dev/null 2>&1 || die "could not mount ${DMG}"
[[ -d "${MNT}/${APP}" ]] || die "${APP} not found in the DMG"

echo "==> Installing to ${INSTALL_DIR}"
mkdir -p "${INSTALL_DIR}"
stop_running
rm -rf "${INSTALL_DIR:?}/${APP}"
ditto "${MNT}/${APP}" "${INSTALL_DIR}/${APP}"
# Belt and braces: clear the quarantine flag in case it was ever set.
xattr -dr com.apple.quarantine "${INSTALL_DIR}/${APP}" 2>/dev/null || true
codesign --verify --strict "${INSTALL_DIR}/${APP}" || die "installed app failed signature verification"

echo
echo "Installed ${NAME} ${V} ($(lipo -archs "${INSTALL_DIR}/${APP}/Contents/MacOS/${NAME}"))."
echo
echo "Next:"
echo "  1. Log out and back in."
echo "  2. System Settings → Keyboard → Input Sources → Edit… → + → Bengali → Avro Keyboard"
warn_system_copy
