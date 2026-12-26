#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/build-common.sh

app=build/BoseControl.app
icns=build/AppIcon.icns
iconset=build/AppIcon.iconset

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"

if [[ ! -f "$icns" || Resources/AppIcon.png -nt "$icns" ]]; then
    rm -rf "$iconset"
    mkdir -p "$iconset"
    for points in 16 32 128 256 512; do
        for scale in 1 2; do
            pixels=$((points * scale))
            suffix=""
            if [[ $scale == 2 ]]; then suffix="@2x"; fi
            sips -z "$pixels" "$pixels" Resources/AppIcon.png \
                --out "$iconset/icon_${points}x${points}${suffix}.png" >/dev/null
        done
    done
    iconutil -c icns "$iconset" -o "$icns"
    rm -rf "$iconset"
fi
cp "$icns" "$app/Contents/Resources/AppIcon.icns"

echo "Building Bose Control..."
swiftc "${swift_flags[@]}" -warnings-as-errors -parse-as-library \
    "${control_sources[@]}" Sources/BoseControl/BoseControlApp.swift \
    -o "$app/Contents/MacOS/BoseControl"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"

echo "Building bosectl..."
swiftc "${swift_flags[@]}" -warnings-as-errors \
    Sources/BoseControl/BMAPProtocol.swift \
    Sources/BoseControl/BoseDeviceDiscovery.swift \
    Sources/BoseCLI/*.swift \
    -o build/bosectl

echo "Built $app and build/bosectl"
