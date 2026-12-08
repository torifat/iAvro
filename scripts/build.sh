#!/bin/bash
# Build "Avro Keyboard.app" from the command line (no full Xcode required).
#
# Produces a universal (arm64 + x86_64) app bundle in ./build, using the
# real Info.plist as the single source of truth.
#
# Usage:
#   ./scripts/build.sh [--install]
#
# Environment (all optional):
#   ARCHS                       Architectures to build.   Default: "arm64 x86_64"
#   MACOSX_DEPLOYMENT_TARGET    Minimum macOS version.    Default: 13.0
#   VERSION                     CFBundleShortVersionString override (e.g. 1.5.0)
#   BUILD_NUMBER                CFBundleVersion override
#   SIGN_IDENTITY               codesign identity.        Default: "-" (ad-hoc)
#                               For distribution use a "Developer ID Application: ..." identity.
#
# Signing with a real identity enables the hardened runtime + secure timestamp,
# which notarization requires. See scripts/notarize.sh for the next step.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${ROOT}/build"
APP_NAME="Avro Keyboard"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"
INSTALL_DIR="${HOME}/Library/Input Methods"

ARCHS="${ARCHS:-arm64 x86_64}"
MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
BUNDLE_ID="com.omicronlab.inputmethod.AvroKeyboard"

SDK="$(xcrun --show-sdk-path)"

echo "==> Cleaning ${BUILD_DIR}"
rm -rf "${BUILD_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES}" "${BUILD_DIR}/slices"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "${ROOT}/Sources" -name '*.swift' | sort)

# Only needed on toolchains that ship the Previews macros; sources guard their
# #Preview blocks with canImport(PreviewsMacros), so this is optional.
SWIFTC_EXTRA=()
PLUGIN_PATH="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins"
if [[ -d "${PLUGIN_PATH}" ]]; then
  SWIFTC_EXTRA+=(-plugin-path "${PLUGIN_PATH}")
fi

SLICES=()
for arch in ${ARCHS}; do
  echo "==> Compiling Swift sources (${arch})"
  swiftc \
    -sdk "${SDK}" \
    -target "${arch}-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" \
    -O \
    ${SWIFTC_EXTRA[@]+"${SWIFTC_EXTRA[@]}"} \
    -framework Cocoa \
    -framework InputMethodKit \
    -framework SwiftUI \
    -lsqlite3 \
    -o "${BUILD_DIR}/slices/${APP_NAME}-${arch}" \
    "${SOURCES[@]}"
  SLICES+=("${BUILD_DIR}/slices/${APP_NAME}-${arch}")
done

echo "==> Creating executable"
if [[ ${#SLICES[@]} -gt 1 ]]; then
  lipo -create "${SLICES[@]}" -output "${MACOS_DIR}/${APP_NAME}"
else
  cp "${SLICES[0]}" "${MACOS_DIR}/${APP_NAME}"
fi
rm -rf "${BUILD_DIR}/slices"

echo "==> Writing Info.plist (from ${ROOT}/Info.plist)"
PLIST="${CONTENTS}/Info.plist"
cp "${ROOT}/Info.plist" "${PLIST}"
# Resolve the Xcode build-setting placeholders that Info.plist references.
plutil -replace CFBundleIdentifier -string "${BUNDLE_ID}" "${PLIST}"
plutil -replace LSBackgroundOnly -bool YES "${PLIST}"
plutil -replace LSMinimumSystemVersion -string "${MACOSX_DEPLOYMENT_TARGET}" "${PLIST}"
# Xcode adds these from the asset catalog; we add them by hand.
plutil -insert CFBundleIconFile -string AppIcon "${PLIST}"
plutil -insert CFBundleIconName -string AppIcon "${PLIST}"
if [[ -n "${VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "${VERSION}" "${PLIST}"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  plutil -replace CFBundleVersion -string "${BUILD_NUMBER}" "${PLIST}"
fi
plutil -lint "${PLIST}" >/dev/null

echo "==> Copying resources"
cp "${ROOT}/database.db3" "${RESOURCES}/"
cp "${ROOT}/regex.json" "${RESOURCES}/"
cp "${ROOT}/data.json" "${RESOURCES}/"
cp "${ROOT}/autodict.plist" "${RESOURCES}/"
cp "${ROOT}/preferences.plist" "${RESOURCES}/"
cp -R "${ROOT}/Credits.rtfd" "${RESOURCES}/"
cp -R "${ROOT}/English.lproj" "${RESOURCES}/"
cp "${ROOT}/Icons/AutoCorrect.png" "${RESOURCES}/"
cp "${ROOT}/Icons/Credits.png" "${RESOURCES}/"
cp "${ROOT}/Icons/General.png" "${RESOURCES}/"

# Menu bar icon (referenced by tsInputMethodIconFileKey; the Template suffix enables macOS auto-tinting)
cp "${ROOT}/Images.xcassets/MenuIconTemplate.imageset/MenuIconTemplate.png" "${RESOURCES}/MenuIconTemplate.png"
cp "${ROOT}/Images.xcassets/MenuIconTemplate.imageset/MenuIconTemplate@2x.png" "${RESOURCES}/MenuIconTemplate@2x.png"

# App icon: compile AppIcon.icon + Images.xcassets via actool when Xcode 26+ is available,
# otherwise fall back to sips with the 512x512 PNG (Command Line Tools-only builds).
if xcrun --find actool >/dev/null 2>&1 && xcrun actool \
  "${ROOT}/Images.xcassets" \
  "${ROOT}/AppIcon.icon" \
  --compile "${RESOURCES}" \
  --app-icon AppIcon \
  --enable-on-demand-resources NO \
  --development-region en \
  --target-device mac \
  --minimum-deployment-target "${MACOSX_DEPLOYMENT_TARGET}" \
  --platform macosx \
  --output-partial-info-plist "${BUILD_DIR}/assetcatalog_generated_info.plist" >/dev/null 2>&1; then
  :
else
  sips -s format icns \
    "${ROOT}/Images.xcassets/AppIcon.appiconset/icon_512x512.png" \
    --out "${RESOURCES}/AppIcon.icns" >/dev/null
fi

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "==> Ad-hoc signing (not distributable; set SIGN_IDENTITY for a Developer ID build)"
  codesign --force --sign - "${APP_BUNDLE}"
else
  echo "==> Signing with '${SIGN_IDENTITY}' (hardened runtime)"
  codesign --force --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
fi
codesign --verify --strict --verbose=2 "${APP_BUNDLE}"

echo "==> Built: ${APP_BUNDLE}"
file "${MACOS_DIR}/${APP_NAME}"
lipo -info "${MACOS_DIR}/${APP_NAME}"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to ${INSTALL_DIR}"
  mkdir -p "${INSTALL_DIR}"
  killall "${APP_NAME}" 2>/dev/null || true
  sleep 0.5
  rm -rf "${INSTALL_DIR}/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "${INSTALL_DIR}/"
  echo "Installed. Enable it in System Settings → Keyboard → Input Sources → Edit… → + → Bengali → Avro Keyboard"
  echo "Then switch away from Avro and back (or log out/in) to load it."
fi
