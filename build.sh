#!/bin/sh
# Builds the command-line executable and macOS app with the Command Line Tools.
set -eu
cd "$(dirname "$0")"

# Stop early on a Mac older than the app's minimum (LSMinimumSystemVersion in Sources/Info.plist):
# its compiler lacks frameworks HandyBar uses (CryptoKit), and the app would not open there anyway.
min_macos=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" Sources/Info.plist)
this_macos=$(sw_vers -productVersion)
if [ "${this_macos%%.*}" -lt "${min_macos%%.*}" ]; then
  echo "HandyBar needs macOS $min_macos or later to build and run (this Mac: macOS $this_macos)." >&2
  exit 1
fi

compile_slice() {
  swiftc -O -swift-version 5 \
    Sources/ClickProtocol.swift Sources/ClickGestures.swift Sources/SelfTest.swift Sources/StatusMenu.swift \
    Sources/DiagnosticProtocol.swift Sources/ControllerDiagnostics.swift \
    Sources/Shortcuts.swift Sources/ControllerWindow.swift Sources/PreferencesMigration.swift \
    Sources/Updater.swift Sources/main.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Sources/Info.plist "$@"
}

# Sign with a stable identity so macOS keeps the Accessibility permission from one build to the next,
# and so the built-in updater accepts the next release. Default: a self-signed "HandyBar Dev" certificate
# in the login keychain (see README, "Signing"). Without it, fall back to an ad-hoc signature.
identity=${HANDYBAR_SIGN_IDENTITY:-HandyBar Dev}
if security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$identity\""; then
  sign_id=$identity
  echo "Signing with \"$identity\"."
else
  sign_id=-
  echo "Signing identity \"$identity\" not found: using an ad-hoc signature." >&2
fi

sign() {
  codesign --force --sign "$sign_id" "$@"
}

compile() {
  output=$1
  shift
  if [ "${HANDYBAR_UNIVERSAL:-0}" = 1 ]; then
    compile_slice -target x86_64-apple-macosx13.0 -o "$stage/x86_64" "$@"
    compile_slice -target arm64-apple-macosx13.0 -o "$stage/arm64" "$@"
    lipo -create "$stage/x86_64" "$stage/arm64" -output "$output"
  else
    compile_slice -o "$output" "$@"
  fi
  sign "$output"
}

stage=$(mktemp -d "${TMPDIR:-/tmp}/handybar-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/HandyBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Sources/Info.plist "$app/Contents/Info.plist"
cp Resources/HandyBar.icns "$app/Contents/Resources/"

compile "$stage/handybar"
"$stage/handybar" --self-test
cp "$stage/handybar" "$app/Contents/MacOS/handybar"
sign "$app"
codesign --verify --strict "$app"

# Replace the previous output only after the new executable passes its self-test.
mv -f "$stage/handybar" ./handybar
rm -rf ./HandyBar.app
mv "$app" ./HandyBar.app
echo "Built: $(pwd)/HandyBar.app"
echo "Terminal executable: $(pwd)/handybar"
