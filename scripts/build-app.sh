#!/bin/bash
set -euo pipefail

app=${1:?请指定应用包路径}
if [[ -z "${SPARKLE_DIR:-}" ]]; then
    base=${RUNNER_TEMP:-"$HOME/devel/codex-work"}
    mkdir -p "$base"
    SPARKLE_DIR=$(mktemp -d "$base/display-manager-sdk.XXXXXX")
    trap 'rm -r -- "$SPARKLE_DIR"' EXIT
    scripts/fetch-sparkle.sh "$SPARKLE_DIR"
fi

contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Frameworks" "$contents/Resources"
cp Info.plist "$contents/Info.plist"
if [[ -n "${RELEASE_VERSION:-}" ]]; then
    for key in CFBundleShortVersionString CFBundleVersion; do
        plutil -replace "$key" -string "$RELEASE_VERSION" "$contents/Info.plist"
    done
fi

ditto --noextattr --noqtn "$SPARKLE_DIR/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
cp "$SPARKLE_DIR/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
xcrun swiftc -O -warnings-as-errors -target arm64-apple-macos13.0 \
    -import-objc-header Sources/LidMessage.h \
    -F "$SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
    Sources/*.swift -o "$contents/MacOS/DisplayManager"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
