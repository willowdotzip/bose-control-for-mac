#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/build-common.sh

app=build/BoseControl.app
iconset=build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"

for points in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((points * scale))
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" Resources/AppIcon.png \
            --out "$iconset/icon_${points}x${points}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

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
