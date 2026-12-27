#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <version>" >&2
    exit 2
fi

version="${1#v}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
    echo "Invalid version: $1 (expected e.g. 1.0.0 or v1.0.0-beta.1)" >&2
    exit 2
fi

build_archs="${BUILD_ARCHS:-arm64 x86_64}"
BUILD_ARCHS="$build_archs" APP_VERSION="$version" ./build.sh

codesign --verify --deep --strict build/BoseControl.app
for binary in build/BoseControl.app/Contents/MacOS/BoseControl build/bosectl; do
    info="$(lipo -info "$binary")"
    echo "$info"
    for arch in $build_archs; do
        if [[ "$info" != *"$arch"* ]]; then
            echo "Missing architecture $arch in $binary" >&2
            exit 1
        fi
    done
done

release_dir=build/release
stage_dir=build/release-stage
cli_stage_dir=build/release-cli-stage
dmg="${release_dir}/BoseControl-${version}.dmg"
cli_tar="${release_dir}/bosectl-${version}-macos.tar.gz"

rm -rf "$release_dir" "$stage_dir" "$cli_stage_dir"
mkdir -p "$release_dir" "$stage_dir" "$cli_stage_dir"

ditto build/BoseControl.app "$stage_dir/BoseControl.app"
ln -s /Applications "$stage_dir/Applications"

hdiutil create \
    -volname "Bose Control ${version}" \
    -srcfolder "$stage_dir" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$dmg"
hdiutil verify "$dmg"

cp build/bosectl LICENSE "$cli_stage_dir/"
COPYFILE_DISABLE=1 tar -czf "$cli_tar" -C "$cli_stage_dir" bosectl LICENSE

(cd "$release_dir" && shasum -a 256 "BoseControl-${version}.dmg" "bosectl-${version}-macos.tar.gz" > SHA256SUMS.txt)

rm -rf "$stage_dir" "$cli_stage_dir"

echo "Packaged release artifacts:"
echo "  $dmg"
echo "  $cli_tar"
echo "  ${release_dir}/SHA256SUMS.txt"
