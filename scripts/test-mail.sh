#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
setopt extendedglob
sources=(Sources/Bot27/*.swift~*/main.swift)
cache="$PWD/.build/test-mail-modules"
if [[ -z "${SDKROOT:-}" ]]; then
  print 'import SwiftUI\nstruct Probe: View { @State private var on = false; var body: some View { Text("") } }' > "$work/probe.swift"
  for sdk in "$(xcode-select -p)"/SDKs/MacOSX*.sdk(NnOn); do
    if swiftc -module-cache-path "$cache" -typecheck -sdk "$sdk" "$work/probe.swift" >/dev/null 2>&1; then
      export SDKROOT="$sdk"
      break
    fi
  done
fi
swiftc -parse-as-library -enable-bare-slash-regex -target "$(uname -m)-apple-macosx14.0" \
  -module-cache-path "$cache" "${sources[@]}" Tests/MailChecks.swift Tests/CalendarChecks.swift Tests/TaskTrackingChecks.swift Tests/CheckInChecks.swift -o "$work/mail"
"$work/mail" "$@"
