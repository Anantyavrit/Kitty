#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEST_DIR="$ROOT_DIR/build/test"
SDK_PATH="$(xcrun --show-sdk-path)"
FW_PATH="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
PLUGIN_PATH="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"

rm -rf "$TEST_DIR"
mkdir -p "$TEST_DIR"

cat > "$TEST_DIR/TestRunnerMain.swift" <<'EOF'
import Darwin
import Testing

@main
struct KittyTestRunner {
    static func main() async {
        let exitCode: CInt = await __swiftPMEntryPoint(passing: nil)
        exit(exitCode)
    }
}
EOF

CORE_SOURCES=()
while IFS= read -r file; do
    CORE_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Sources/KittyCore" -name '*.swift' | sort)

TEST_SOURCES=()
while IFS= read -r file; do
    TEST_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Tests/KittyTests" -name '*.swift' | sort)

swiftc -target arm64-apple-macosx14.0 -sdk "$SDK_PATH" -swift-version 6 \
    -enable-testing \
    -emit-module -emit-library -module-name KittyCore \
    -Xlinker -install_name -Xlinker "@rpath/libKittyCore.dylib" \
    -o "$TEST_DIR/libKittyCore.dylib" \
    -emit-module-path "$TEST_DIR/KittyCore.swiftmodule" \
    "${CORE_SOURCES[@]}"

swiftc -target arm64-apple-macosx14.0 -sdk "$SDK_PATH" -swift-version 6 \
    -I "$TEST_DIR" -L "$TEST_DIR" -lKittyCore \
    -F "$FW_PATH" -framework Testing \
    -plugin-path "$PLUGIN_PATH" \
    -Xlinker -rpath -Xlinker "$TEST_DIR" \
    -Xlinker -rpath -Xlinker "$FW_PATH" \
    -Xlinker -rpath -Xlinker "/Library/Developer/CommandLineTools/Library/Developer/usr/lib" \
    -o "$TEST_DIR/KittyTestsRunner" \
    "${TEST_SOURCES[@]}" \
    "$TEST_DIR/TestRunnerMain.swift"

KITTY_BUILTIN_SKIN_DIR="$ROOT_DIR/Sources/KittyCore/Resources/PlaceholderSkin" \
KITTY_BUILTIN_SOUNDS_DIR="$ROOT_DIR/Sources/KittyCore/Resources/Sounds" \
    "$TEST_DIR/KittyTestsRunner"
