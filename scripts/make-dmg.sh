#!/bin/bash
# Create a DMG containing build/Avro Keyboard.app and an install-instructions file.
#
# Usage: ./scripts/make-dmg.sh <output.dmg> [--unsigned]
#   --unsigned  Use instructions for ad-hoc signed / non-notarized builds.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${ROOT}/build/Avro Keyboard.app"
DMG="${1:?usage: make-dmg.sh <output.dmg> [--unsigned]}"
MODE="${2:-}"

[[ -d "${APP_BUNDLE}" ]] || { echo "Missing ${APP_BUNDLE}; run scripts/build.sh first" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
cp -R "${APP_BUNDLE}" "${STAGE}/"

if [[ "${MODE}" == "--unsigned" ]]; then
  cat > "${STAGE}/Install instructions.txt" <<'TXT'
This build is not notarized by Apple, so macOS will block it if it was downloaded
in a browser. Easiest fix: use the installer, which avoids the block entirely:

  curl -fsSL https://raw.githubusercontent.com/s-m-saifullah/iAvro/master/scripts/install.sh | bash

Or install by hand:

1. Copy "Avro Keyboard.app" to ~/Library/Input Methods
   (Finder: Go > Go to Folder... > ~/Library/Input Methods)
2. In Terminal, clear the download quarantine flag:
     xattr -dr com.apple.quarantine "$HOME/Library/Input Methods/Avro Keyboard.app"
3. Log out and back in.
4. System Settings > Keyboard > Input Sources > Edit... > + > Bengali > Avro Keyboard
TXT
else
  cat > "${STAGE}/Install instructions.txt" <<'TXT'
1. Copy "Avro Keyboard.app" to ~/Library/Input Methods
   (Finder: Go > Go to Folder... > ~/Library/Input Methods)
2. Log out and back in.
3. System Settings > Keyboard > Input Sources > Edit... > + > Bengali > Avro Keyboard
TXT
fi

rm -f "${DMG}"
hdiutil create -volname "Avro Keyboard" -srcfolder "${STAGE}" -ov -format UDZO "${DMG}" >/dev/null
echo "==> Created ${DMG}"
