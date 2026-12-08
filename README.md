# Avro Keyboard for macOS (iAvro)

Phonetic Bengali input method for macOS. Native on Apple Silicon and Intel (universal binary), macOS 13 or later.

## Installation

### Recommended: one-line installer

```sh
curl -fsSL https://raw.githubusercontent.com/s-m-saifullah/iAvro/master/scripts/install.sh | bash
```

This downloads the latest release, verifies its SHA256 and installs it to `~/Library/Input Methods`. It works
without an Apple Developer ID because macOS only blocks un-notarized apps that were downloaded by a browser;
`curl` doesn't trigger that. Read [`scripts/install.sh`](scripts/install.sh) before piping it to `bash`.
Re-run it to update; run it with `--uninstall` to remove.

Then **log out and back in**, and add the input source:
**System Settings → Keyboard → Input Sources → Edit… → + → Bengali → Avro Keyboard**.

### Manual install from the DMG

1. Download the `.dmg` from [Releases](../../releases) and copy `Avro Keyboard.app` to `~/Library/Input Methods/`.
2. Releases are not notarized, so clear the download flag:
   `xattr -dr com.apple.quarantine "$HOME/Library/Input Methods/Avro Keyboard.app"`
   (or use **System Settings → Privacy & Security → Open Anyway** after the first blocked launch).
3. Log out and back in, then add the input source as above.

### Upgrading from an older version

Remove the old copy first. Two copies share one bundle ID and macOS may load the wrong one. Older versions
installed system-wide: `sudo rm -rf "/Library/Input Methods/Avro Keyboard.app"`.

## Building

No full Xcode is needed, only the Command Line Tools:

```sh
./scripts/build.sh             # universal (arm64 + x86_64) app in ./build, ad-hoc signed
./scripts/build.sh --install   # ...and copy it to ~/Library/Input Methods
ARCHS=arm64 ./scripts/build.sh # Apple Silicon only
```

Opening `AvroKeyboard.xcodeproj` in Xcode also works.

### Releasing

Tag `vX.Y.Z` and push. [`release.yml`](.github/workflows/release.yml) builds and publishes a DMG. With no signing
secrets configured it publishes an ad-hoc signed **pre-release** (installable with the one-liner above). If the Developer
ID secrets listed at the top of that file are set, it signs, notarizes and publishes a normal release. Locally:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build.sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=my-profile ./scripts/notarize.sh
```
