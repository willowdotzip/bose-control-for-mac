#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/build-common.sh

app=build/BoseControl.app
icns=build/AppIcon.icns
iconset=build/AppIcon.iconset
read -r -a build_archs <<< "${BUILD_ARCHS:-$(uname -m)}"

if [[ ${#build_archs[@]} -eq 0 ]]; then
    echo "BUILD_ARCHS must contain at least one architecture." >&2
    exit 1
fi

compile_binary() {
    local output="$1"
    shift

    if [[ ${#build_archs[@]} -eq 1 ]]; then
        local arch="${build_archs[0]}"
        local cache="build/ModuleCache/${arch}"
        mkdir -p "$cache"
        swiftc -target "${arch}-apple-macosx13.0" -module-cache-path "$PWD/$cache" \
            -O -warnings-as-errors "$@" -o "$output"
        return
    fi

    local slices=()
    local name
    name="$(basename "$output")"
    for arch in "${build_archs[@]}"; do
        local cache="build/ModuleCache/${arch}"
        local slice="build/${name}.${arch}"
        mkdir -p "$cache"
        swiftc -target "${arch}-apple-macosx13.0" -module-cache-path "$PWD/$cache" \
            -O -warnings-as-errors "$@" -o "$slice"
        slices+=("$slice")
    done

    lipo -create "${slices[@]}" -output "$output"
    rm -f "${slices[@]}"
}

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ -n "${APP_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "$app/Contents/Info.plist"
fi
if [[ -n "${APP_BUILD_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${APP_BUILD_NUMBER}" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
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

echo "Building Bose Control (${build_archs[*]})..."
compile_binary "$app/Contents/MacOS/BoseControl" -parse-as-library \
    "${control_sources[@]}" Sources/BoseControl/BoseControlApp.swift
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"

echo "Building bosectl (${build_archs[*]})..."
compile_binary build/bosectl \
    Sources/BoseControl/BMAPProtocol.swift \
    Sources/BoseControl/BoseDeviceDiscovery.swift \
    Sources/BoseCLI/*.swift

echo "Built $app and build/bosectl"
