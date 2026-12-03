#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh --universal
app="build/Dynamic Island Mac.app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
stage=$(mktemp -d build/.pkg.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
cat > "$stage/requirements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>arch</key>
    <array><string>arm64</string><string>x86_64</string></array>
    <key>os</key>
    <array><string>15.0</string></array>
</dict>
</plist>
PLIST

set --
if [[ -n ${PKG_SIGN_IDENTITY:-} ]]; then set -- --sign "$PKG_SIGN_IDENTITY"; fi
name="Dynamic-Island-Mac-$version.pkg"
productbuild "$@" --product "$stage/requirements.plist" \
    --component "$app" /Applications "$stage/$name"
if [[ -n ${NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$stage/$name" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/$name"
    xcrun stapler validate "$stage/$name"
fi
mkdir -p dist
mv "$stage/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256")
printf '%s\n' "$PWD/dist/$name"
