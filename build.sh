#!/bin/zsh
# Builds build/Bot27.app (release), signed with the local "Bot27 Local Signing" identity if present.
set -euo pipefail
cd "$(dirname "$0")"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Command Line Tools can ship an SDK whose SwiftUI macros need a plugin only Xcode has.
# If the default SDK can't compile @State, use the newest installed one that can.
if [[ -z "${SDKROOT:-}" ]]; then
  print 'import SwiftUI\nstruct Probe: View { @State private var on = false; var body: some View { Text("") } }' > "$WORK/probe.swift"
  if ! swiftc -typecheck "$WORK/probe.swift" >/dev/null 2>&1; then
    for sdk in "$(xcode-select -p)"/SDKs/MacOSX*.sdk(NnOn); do
      if swiftc -typecheck -sdk "$sdk" "$WORK/probe.swift" >/dev/null 2>&1; then
        export SDKROOT="$sdk"
        echo "Using ${sdk:t}; the default SDK can't compile SwiftUI here"
        break
      fi
    done
    if [[ -z "${SDKROOT:-}" ]]; then
      echo "No installed macOS SDK can compile SwiftUI; install Xcode or older Command Line Tools." >&2
      exit 1
    fi
  fi
fi

swift build -c release

if [[ ! -f Resources/AppIcon.icns ]]; then
  tmp=$(mktemp -d)
  swift scripts/make-icon.swift "$tmp/icon.png"
  mkdir "$tmp/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$tmp/icon.png" --out "$tmp/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$tmp/icon.png" --out "$tmp/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$tmp/AppIcon.iconset" -o Resources/AppIcon.icns
  rm -rf "$tmp"
fi

# Assemble and sign outside the project: in an iCloud-synced folder such as Desktop, macOS adds
# Finder attributes to the bundle that codesign rejects.
APP="$WORK/Bot27.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Bot27 "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
xattr -cr "$APP"
# A stable identity keeps macOS permissions (Accessibility, Screen Recording) across rebuilds;
# ad-hoc signatures change every build. Create it once in the login keychain.
IDENTITY="Bot27 Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" "$APP" >/dev/null
else
  codesign --force --sign - "$APP" >/dev/null
fi
codesign --verify --strict "$APP"

mkdir -p build
rm -rf build/Bot27.app
ditto "$APP" build/Bot27.app
echo "Built build/Bot27.app"
