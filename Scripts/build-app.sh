#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
OUTPUT_DIR="${1:-$PROJECT_ROOT/Build}"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd -- "$OUTPUT_DIR" && pwd)"
STAGING="$(mktemp -d "$OUTPUT_DIR/.eggime-build.XXXXXX")"
BUILD_ROOT="${EGGIME_BUILD_ROOT:-$(mktemp -d /private/tmp/eggime-app-build.XXXXXX)}"
mkdir -p "$BUILD_ROOT"
cleanup() {
    rm -rf "$STAGING"
    if [[ -z "${EGGIME_BUILD_ROOT:-}" ]]; then rm -rf "$BUILD_ROOT"; fi
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/clang-modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/modules"
BUILD_OPTIONS=(--package-path "$PROJECT_ROOT" --scratch-path "$BUILD_ROOT/build" --cache-path "$BUILD_ROOT/cache" --config-path "$BUILD_ROOT/config" --security-path "$BUILD_ROOT/security" --disable-sandbox --manifest-cache none -c release)
APP="$STAGING/EggIME.app"
printf '正在編譯蛋注音…\n'
swift build "${BUILD_OPTIONS[@]}"
BIN_DIR="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/EggIMEUpdater" "$APP/Contents/MacOS/EggIMEUpdater"
cp "$BIN_DIR/EggIME" "$APP/Contents/MacOS/EggIME"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$PROJECT_ROOT/Resources/validate-update.py" "$PROJECT_ROOT/Resources/update-install.sh" "$APP/Contents/Resources/"
for localization in "$PROJECT_ROOT/Resources/"*.lproj; do
    if [[ -d "$localization" ]]; then ditto "$localization" "$APP/Contents/Resources/$(basename "$localization")"; fi
done
printf 'APPLEGIM' > "$APP/Contents/PkgInfo"
CORE_BUNDLE="$BIN_DIR/EggIME_EggIMECore.bundle"
if [[ ! -d "$CORE_BUNDLE" ]]; then
    printf '找不到編譯後的詞庫資源。\n' >&2
    exit 1
fi
ditto "$CORE_BUNDLE" "$APP/Contents/Resources/EggIME_EggIMECore.bundle"
CORE_RESOURCES=''
for candidate in "$APP/Contents/Resources/EggIME_EggIMECore.bundle/Resources" "$APP/Contents/Resources/EggIME_EggIMECore.bundle/Contents/Resources/Resources" "$APP/Contents/Resources/EggIME_EggIMECore.bundle/Contents/Resources" "$APP/Contents/Resources/EggIME_EggIMECore.bundle"; do
    if [[ -f "$candidate/Data/data.txt" ]]; then CORE_RESOURCES="$candidate"; break; fi
done
if [[ -z "$CORE_RESOURCES" ]]; then
    printf '詞庫資料未完整打包。\n' >&2
    exit 1
fi
if [[ -d "$PROJECT_ROOT/ResourcesAI" ]]; then
    ditto "$PROJECT_ROOT/ResourcesAI" "$CORE_RESOURCES/AI"
fi
if [[ -d "$PROJECT_ROOT/LICENSES" ]]; then
    ditto "$PROJECT_ROOT/LICENSES" "$APP/Contents/Resources/LICENSES"
fi
mkdir -p "$APP/Contents/Resources/LICENSES"
cp "$PROJECT_ROOT/LICENSE" "$APP/Contents/Resources/LICENSES/EggIME-MIT.txt"
swift -module-cache-path "$BUILD_ROOT/modules" "$SCRIPT_DIR/generate-icon.swift" "$APP/Contents/Resources"
rm -rf "$APP/Contents/Resources/EggIME.iconset"
plutil -lint "$APP/Contents/Info.plist"
printf '正在加入本機簽章…\n'
while IFS= read -r -d '' executable; do
    if /usr/bin/file -b "$executable" | /usr/bin/grep -q 'Mach-O'; then
        codesign --force --sign - --timestamp=none "$executable"
    fi
done < <(find "$APP/Contents" -type f -print0)
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
if [[ -e "$OUTPUT_DIR/EggIME.app" ]]; then
    EXISTING_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OUTPUT_DIR/EggIME.app/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$EXISTING_ID" != 'local.eggime.inputmethod.EggIME' ]]; then
        printf '輸出位置已有其他應用程式，未覆蓋。\n' >&2
        exit 1
    fi
    rm -rf "$OUTPUT_DIR/EggIME.app"
fi
mv "$APP" "$OUTPUT_DIR/EggIME.app"
printf '已建立：%s\n本機簽章不代表 Apple 公證。\n' "$OUTPUT_DIR/EggIME.app"
