#!/bin/sh
# Packages the built HandyBar.app as HandyBar.zip, to attach to a GitHub release tagged build-N.
# Run sh build.sh first. The built-in updater only installs an app signed with the same certificate
# as the installed copy, so a release must be signed with your stable identity, never ad-hoc.
set -eu
cd "$(dirname "$0")"

identity=${HANDYBAR_SIGN_IDENTITY:-HandyBar Dev}
if [ ! -d HandyBar.app ]; then
  echo "HandyBar.app not found: run sh build.sh first." >&2
  exit 1
fi
codesign --verify --strict HandyBar.app
if ! codesign -dvv HandyBar.app 2>&1 | grep -Fqx "Authority=$identity"; then
  echo "HandyBar.app is not signed with \"$identity\": installed copies would refuse it as an update." >&2
  exit 1
fi

build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" HandyBar.app/Contents/Info.plist)
rm -f HandyBar.zip
# ditto keeps the signature intact (a Finder zip may not).
ditto -c -k --keepParent HandyBar.app HandyBar.zip
echo "Created HandyBar.zip (build $build)."
echo "Next: on GitHub, create a release with the tag build-$build and attach HandyBar.zip, keeping that exact name."
