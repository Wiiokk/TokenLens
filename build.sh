#!/bin/bash
# Increment CFBundleVersion for local builds. Change the public version only at release.
# Builds Token Lens.app into ./build. Usage: ./build.sh [--open]
set -euo pipefail
cd "$(dirname "$0")"

# SwiftPM can stamp the deployment target as the linked SDK, opting out of native
# control updates. Pass the active SDK and keep the minimum from Package.swift.
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
MIN_MACOS="$(swift package dump-package | /usr/bin/plutil -extract platforms.0.version raw -o - -)"
swift build -c release --sdk "$SDK_PATH" \
  -Xswiftc -file-prefix-map -Xswiftc "$PWD=." \
  -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION"
BIN=".build/release/TokenLens"
APP="build/Token Lens.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TokenLens"
cp -R "Sources/TokenLens/ProviderMarks" "$APP/Contents/Resources/"
cp -R "Sources/TokenLens/PetArt" "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Helpers"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx$MIN_MACOS" scripts/PetWake.swift -o "$APP/Contents/Helpers/PetWake"
codesign --force --sign - "$APP/Contents/Helpers/PetWake"
cp -R Sources/TokenLens/Translations/*.lproj "$APP/Contents/Resources/"
# Drop local symbols only from the shipping copy. SwiftPM retains the matching binary and dSYM.
xcrun strip -x "$APP/Contents/MacOS/TokenLens"

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
"$BIN" --render-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Token Lens</string>
    <key>CFBundleDisplayName</key><string>Token Lens</string>
    <key>CFBundleExecutable</key><string>TokenLens</string>
    <key>CFBundleIdentifier</key><string>local.tokenlens.app</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.24.0</string>
    <key>CFBundleVersion</key><string>71</string>
    <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
if [[ "${1:-}" == "--open" ]]; then open "$APP"; fi
