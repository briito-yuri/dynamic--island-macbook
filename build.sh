#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
stage=$(mktemp -d build/.dynamic-island.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Dynamic Island Mac.app"
bin="$app/Contents/MacOS/DynamicIslandMac"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Sky-*.png Resources/Marca.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"

architectures=( "$(uname -m)" )
if [[ ${1:-} == --universal ]]; then architectures=( arm64 x86_64 ); fi
binaries=()
for arch in "${architectures[@]}"; do
    swiftc -O -target "$arch-apple-macosx15.0" Sources/*.swift Sources/AudioSupport/*.swift -o "$stage/$arch"
    binaries+=( "$stage/$arch" )
done
if [[ ${#binaries[@]} == 1 ]]; then
    mv "${binaries[0]}" "$bin"
else
    lipo -create "${binaries[@]}" -output "$bin"
fi

if [[ -n ${APP_SIGN_IDENTITY:-} ]]; then
    codesign --force --options runtime --timestamp --entitlements App.entitlements --sign "$APP_SIGN_IDENTITY" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"

output="build/Dynamic Island Mac.app"
if [[ -d "$output" ]]; then mv "$output" "$stage/previous.app"; fi
if ! mv "$app" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output"; fi
    exit 1
fi
printf '%s\n' "$PWD/$output"
