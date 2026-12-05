#!/bin/sh
# Builds the command-line executable and macOS app with the Command Line Tools.
set -e
cd "$(dirname "$0")"
swiftc -O -swift-version 5 \
  Sources/ClickProtocol.swift Sources/ClickGestures.swift Sources/SelfTest.swift Sources/StatusMenu.swift \
  Sources/Shortcuts.swift Sources/ControllerWindow.swift Sources/main.swift \
  -o handybar \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Sources/Info.plist
./handybar --self-test
mkdir -p HandyBar.app/Contents/MacOS
cp Sources/Info.plist HandyBar.app/Contents/Info.plist
cp handybar HandyBar.app/Contents/MacOS/handybar
echo "Built: $(pwd)/HandyBar.app"
echo "Terminal executable: $(pwd)/handybar"
