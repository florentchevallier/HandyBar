#!/bin/sh
# Builds handybar with the Command Line Tools (no Xcode project, no dependency),
# then runs its self-test.
set -e
cd "$(dirname "$0")"
swiftc -O -swift-version 5 \
  Sources/ClickProtocol.swift Sources/ClickGestures.swift Sources/SelfTest.swift Sources/StatusMenu.swift \
  Sources/Shortcuts.swift Sources/ControllerWindow.swift Sources/main.swift \
  -o handybar \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Sources/Info.plist
./handybar --self-test
echo "Built: $(pwd)/handybar"
