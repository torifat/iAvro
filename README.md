# Avro Keyboard for macOS (iAvro)

Phonetic Bengali input method for macOS. Native on Apple Silicon and Intel (universal binary), macOS 13 or later.

## Installation

1. Download the `.dmg` from the [Releases](../../releases) page and open it.
2. Copy `Avro Keyboard.app` to `~/Library/Input Methods/`
   (Finder: **Go → Go to Folder…** (`⌘⇧G`), paste `~/Library/Input Methods`).
3. Log out and back in.
4. **System Settings → Keyboard → Input Sources → Edit… → +**, choose **Bengali → Avro Keyboard**.
5. Switch to it from the input menu in the menu bar.

> Releases marked *pre-release* are ad-hoc signed, not notarized. macOS will refuse to open them until you run
> `xattr -dr com.apple.quarantine "~/Library/Input Methods/Avro Keyboard.app"`.

## Building

No full Xcode is needed, only the Command Line Tools:

```sh
./scripts/build.sh             # universal (arm64 + x86_64) app in ./build, ad-hoc signed
./scripts/build.sh --install   # ...and copy it to ~/Library/Input Methods
ARCHS=arm64 ./scripts/build.sh # Apple Silicon only
```

Opening `AvroKeyboard.xcodeproj` in Xcode also works.

### Releasing

Tag `vX.Y.Z` and push. [`release.yml`](.github/workflows/release.yml) builds, signs with Developer ID, notarizes and
publishes the DMG. The required repository secrets are listed at the top of that file. To do the same locally:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build.sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=my-profile ./scripts/notarize.sh
```
