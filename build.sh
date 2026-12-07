#!/bin/sh
# Builds the command-line executable and macOS app with the Command Line Tools.
set -eu
cd "$(dirname "$0")"

compile_slice() {
  swiftc -O -swift-version 5 \
    Sources/ClickProtocol.swift Sources/ClickGestures.swift Sources/SelfTest.swift Sources/StatusMenu.swift \
    Sources/DiagnosticProtocol.swift Sources/ControllerDiagnostics.swift \
    Sources/Shortcuts.swift Sources/ControllerWindow.swift Sources/PreferencesMigration.swift Sources/main.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Sources/Info.plist "$@"
}

# Sign with a stable identity so macOS keeps the Accessibility permission from one build to the next.
# Default: a self-signed "HandyBar Dev" certificate in the login keychain (see README, "Signing").
# Without it, fall back to an ad-hoc signature: macOS may then ask for Accessibility again after each build.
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

if [ -n "${SPARKLE_DIR:-}${HANDYBAR_APPCAST_URL:-}${HANDYBAR_SPARKLE_PUBLIC_KEY:-}" ]; then
  : "${SPARKLE_DIR:?Set SPARKLE_DIR to the extracted Sparkle release directory}"
  : "${HANDYBAR_APPCAST_URL:?Set HANDYBAR_APPCAST_URL to your HTTPS appcast URL}"
  : "${HANDYBAR_SPARKLE_PUBLIC_KEY:?Set HANDYBAR_SPARKLE_PUBLIC_KEY to your public EdDSA key}"
  case "$HANDYBAR_APPCAST_URL" in
    https://?*) ;;
    *) echo "Use an HTTPS appcast URL." >&2; exit 1 ;;
  esac
  case "$HANDYBAR_SPARKLE_PUBLIC_KEY" in
    *[!A-Za-z0-9+/=]*) echo "Expected a base64 public EdDSA key." >&2; exit 1 ;;
  esac
  if [ "${#HANDYBAR_SPARKLE_PUBLIC_KEY}" -ne 44 ]; then
    echo "Expected a 44-character public EdDSA key." >&2
    exit 1
  fi
  if [ ! -f "$SPARKLE_DIR/Sparkle.framework/Sparkle" ]; then
    echo "Sparkle.framework was not found in SPARKLE_DIR." >&2
    exit 1
  fi
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/handybar-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/HandyBar.app"
mkdir -p "$app/Contents/MacOS"
plist="$app/Contents/Info.plist"
cp Sources/Info.plist "$plist"
mkdir -p "$app/Contents/Resources"
cp Resources/HandyBar.icns "$app/Contents/Resources/"

compile "$stage/handybar"
"$stage/handybar" --self-test
if [ -n "${SPARKLE_DIR:-}" ]; then
  mkdir -p "$app/Contents/Frameworks"
  ditto "$SPARKLE_DIR/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
  plutil -insert SUFeedURL -string "$HANDYBAR_APPCAST_URL" "$plist"
  plutil -insert SUPublicEDKey -string "$HANDYBAR_SPARKLE_PUBLIC_KEY" "$plist"
  plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
  plutil -insert SUAllowsAutomaticUpdates -bool NO "$plist"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
  compile "$app/Contents/MacOS/handybar" -D HANDYBAR_SPARKLE -F "$SPARKLE_DIR" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
  "$app/Contents/MacOS/handybar" --self-test
else
  cp "$stage/handybar" "$app/Contents/MacOS/handybar"
fi
# Sign the bundle last (the Sparkle framework, when present, keeps its own signature).
sign "$app"
codesign --verify --strict "$app"

# Replace the previous output only after the new executable passes its self-test.
mv -f "$stage/handybar" ./handybar
rm -rf ./HandyBar.app
mv "$app" ./HandyBar.app
echo "Built: $(pwd)/HandyBar.app"
echo "Terminal executable: $(pwd)/handybar"
