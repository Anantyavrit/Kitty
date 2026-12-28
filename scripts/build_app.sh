#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
SDK_PATH="$(xcrun --show-sdk-path)"
OBJ_DIR="$ROOT_DIR/build/obj-$CONFIG"
APP_DIR="$ROOT_DIR/build/Kitty.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

OPT_FLAG="-Onone"
SWIFT_COND_FLAG="-DDEBUG"
if [ "$CONFIG" = "release" ]; then
    OPT_FLAG="-O"
    SWIFT_COND_FLAG="-DNDEBUG"
fi

rm -rf "$OBJ_DIR" "$APP_DIR"
mkdir -p "$OBJ_DIR" "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

CORE_SOURCES=()
while IFS= read -r file; do
    CORE_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Sources/KittyCore" -name '*.swift' | sort)

swiftc -target arm64-apple-macosx14.0 -sdk "$SDK_PATH" -swift-version 6 "$OPT_FLAG" "$SWIFT_COND_FLAG" \
    -emit-module -emit-library -module-name KittyCore \
    -Xlinker -install_name -Xlinker "@rpath/libKittyCore.dylib" \
    -o "$OBJ_DIR/libKittyCore.dylib" \
    -emit-module-path "$OBJ_DIR/KittyCore.swiftmodule" \
    "${CORE_SOURCES[@]}"

swiftc -target arm64-apple-macosx14.0 -sdk "$SDK_PATH" -swift-version 6 "$OPT_FLAG" "$SWIFT_COND_FLAG" \
    -I "$OBJ_DIR" -L "$OBJ_DIR" -lKittyCore \
    -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
    -o "$MACOS_DIR/Kitty" \
    "$ROOT_DIR/Sources/Kitty/main.swift"

cp "$OBJ_DIR/libKittyCore.dylib" "$FRAMEWORKS_DIR/libKittyCore.dylib"
chmod +x "$MACOS_DIR/Kitty"

cp -R "$ROOT_DIR/Sources/KittyCore/Resources/PlaceholderSkin" "$RESOURCES_DIR/PlaceholderSkin"
cp -R "$ROOT_DIR/Sources/KittyCore/Resources/Sounds" "$RESOURCES_DIR/Sounds"

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Kitty</string>
    <key>CFBundleIdentifier</key>
    <string>dev.kitty.desktoppet</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Kitty</string>
    <key>CFBundleDisplayName</key>
    <string>Kitty</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Kitty uses Apple Events only when you run an Apple Shortcut or enable optional Apple Music dance reactions.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Built $APP_DIR ($CONFIG, arm64)"
