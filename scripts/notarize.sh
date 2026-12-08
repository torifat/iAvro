#!/bin/bash
# Notarize build/Avro Keyboard.app, staple it, and package it into a signed, notarized DMG.
#
# Prerequisite: the app was built with a Developer ID identity:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build.sh
#
# Usage:
#   SIGN_IDENTITY="Developer ID Application: ..." ./scripts/notarize.sh [output.dmg]
#
# Notarization credentials: provide ONE of
#   a) NOTARY_PROFILE            a profile saved with `xcrun notarytool store-credentials`
#   b) APPLE_API_KEY_PATH + APPLE_API_KEY_ID + APPLE_API_ISSUER_ID   (App Store Connect API key)
#
# Set SKIP_NOTARIZE=1 to only build and sign the DMG (no Apple round-trip).
#
# The app is notarized and stapled first so the ticket travels with it once it is
# copied out of the DMG into ~/Library/Input Methods; the DMG is then notarized too.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Avro Keyboard"
APP_BUNDLE="${ROOT}/build/${APP_NAME}.app"
SIGN_IDENTITY="${SIGN_IDENTITY:?SIGN_IDENTITY must be a Developer ID Application identity}"

[[ -d "${APP_BUNDLE}" ]] || { echo "Missing ${APP_BUNDLE}; run scripts/build.sh first" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_BUNDLE}/Contents/Info.plist")"
DMG="${1:-${ROOT}/build/Avro-Keyboard-${VERSION}.dmg}"

echo "==> Checking app signature"
codesign --verify --strict --verbose=2 "${APP_BUNDLE}"
codesign -dv "${APP_BUNDLE}" 2>&1 | grep -q 'flags=.*runtime' \
  || { echo "App is not signed with the hardened runtime; rebuild with SIGN_IDENTITY set" >&2; exit 1; }

AUTH=()
if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    AUTH=(--keychain-profile "${NOTARY_PROFILE}")
  elif [[ -n "${APPLE_API_KEY_PATH:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
    AUTH=(--key "${APPLE_API_KEY_PATH}" --key-id "${APPLE_API_KEY_ID}" --issuer "${APPLE_API_ISSUER_ID}")
  else
    echo "No notarization credentials (NOTARY_PROFILE or APPLE_API_*); set SKIP_NOTARIZE=1 to skip" >&2
    exit 1
  fi

  echo "==> Notarizing the app"
  APP_ZIP="${ROOT}/build/${APP_NAME}.zip"
  ditto -c -k --keepParent "${APP_BUNDLE}" "${APP_ZIP}"
  xcrun notarytool submit "${APP_ZIP}" "${AUTH[@]}" --wait
  rm -f "${APP_ZIP}"
  xcrun stapler staple "${APP_BUNDLE}"
  xcrun stapler validate "${APP_BUNDLE}"
fi

echo "==> Creating ${DMG}"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
cp -R "${APP_BUNDLE}" "${STAGE}/"
cat > "${STAGE}/Install instructions.txt" <<'EOF'
1. Copy "Avro Keyboard.app" to ~/Library/Input Methods
   (Finder: Go > Go to Folder... > ~/Library/Input Methods)
2. Log out and back in.
3. System Settings > Keyboard > Input Sources > Edit... > + > Bengali > Avro Keyboard
EOF
rm -f "${DMG}"
hdiutil create -volname "${APP_NAME}" -srcfolder "${STAGE}" -ov -format UDZO "${DMG}" >/dev/null
codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG}"

if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
  echo "==> SKIP_NOTARIZE=1: built and signed ${DMG} without notarizing"
else
  echo "==> Notarizing the DMG"
  xcrun notarytool submit "${DMG}" "${AUTH[@]}" --wait
  xcrun stapler staple "${DMG}"
  xcrun stapler validate "${DMG}"
  spctl --assess --type open --context context:primary-signature -v "${DMG}"
fi

(cd "$(dirname "${DMG}")" && shasum -a 256 "$(basename "${DMG}")" | tee "$(basename "${DMG}").sha256")
echo "==> Ready: ${DMG}"
