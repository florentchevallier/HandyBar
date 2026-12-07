#!/bin/sh
# One command for a release: raise the build number, build a universal app (Intel and Apple Silicon),
# sign it, package HandyBar.zip, then open the GitHub page to publish the release.
#   sh release.sh             next build number
#   sh release.sh --no-bump   package the current build number again
# The built-in updater only installs an app signed with the same certificate as the installed copy,
# so a release is always signed with the stable identity, never ad-hoc.
set -eu
cd "$(dirname "$0")"

repository=florentchevallier/HandyBar
plist=Sources/Info.plist
identity=${HANDYBAR_SIGN_IDENTITY:-HandyBar Dev}

bump=1
case "${1:-}" in
  "") ;;
  --no-bump) bump=0 ;;
  *) echo "Usage: sh release.sh [--no-bump]" >&2; exit 2 ;;
esac

# Check the signing identity before changing anything.
if ! security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$identity\""; then
  echo "Signing identity \"$identity\" not found: a release must be signed with it (see README, \"Signing\")." >&2
  exit 1
fi

old=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist")
case "$old" in
  ''|*[!0-9]*) echo "CFBundleVersion in $plist is not a number: $old" >&2; exit 1 ;;
esac
build=$old

# If anything fails after the bump, put the old build number back.
restore() {
  status=$?
  if [ "$status" -ne 0 ] && [ "$bump" = 1 ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $old" "$plist"
    echo "Release failed: build number put back to $old." >&2
  fi
}
trap restore EXIT

if [ "$bump" = 1 ]; then
  build=$((old + 1))
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$plist"
  echo "Build number: $old -> $build"
fi

HANDYBAR_UNIVERSAL=1 sh build.sh

codesign --verify --strict HandyBar.app
if ! codesign -dvv HandyBar.app 2>&1 | grep -Fqx "Authority=$identity"; then
  echo "HandyBar.app is not signed with \"$identity\": installed copies would refuse it as an update." >&2
  exit 1
fi
built=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" HandyBar.app/Contents/Info.plist)
if [ "$built" != "$build" ]; then
  echo "HandyBar.app has build $built, expected $build." >&2
  exit 1
fi

rm -f HandyBar.zip
# ditto keeps the signature intact (a Finder zip may not).
ditto -c -k --keepParent HandyBar.app HandyBar.zip

echo ""
echo "HandyBar.zip is ready (build $build, Intel and Apple Silicon)."
echo "1. Commit and push the new build number ($plist), so the tag points to it."
echo "2. On the GitHub page that opens: keep the tag build-$build, attach HandyBar.zip (Finder shows it), publish."
open -R HandyBar.zip
open "https://github.com/$repository/releases/new?tag=build-$build&title=HandyBar%20build%20$build"
