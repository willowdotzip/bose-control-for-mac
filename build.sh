#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/build-common.sh

app=build/BoseControl.app
mkdir -p "$app/Contents/MacOS"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/Info.plist"

echo "Building Bose Control..."
swiftc "${swift_flags[@]}" -parse-as-library \
    "${control_sources[@]}" Sources/BoseControl/BoseControlApp.swift \
    -o "$app/Contents/MacOS/BoseControl"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

echo "Building bosectl..."
swiftc "${swift_flags[@]}" Sources/BoseControl/BMAPProtocol.swift Sources/BoseCLI/*.swift \
    -o build/bosectl

echo "Built $app and build/bosectl"
