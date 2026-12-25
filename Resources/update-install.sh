#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$SCRIPT_DIR/EggIME.app"
report() { printf '%s\n' "$1" > "$SCRIPT_DIR/install-step"; }
if [[ ! -d "$SOURCE" ]]; then
    printf '找不到已建置的蛋注音。請先執行 build-app.sh。\n' >&2
    exit 1
fi
SOURCE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SOURCE/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$SOURCE_ID" != 'local.eggime.inputmethod.EggIME' ]]; then
    printf '成品的應用程式識別不符合蛋注音，未安裝。\n' >&2
    exit 1
fi
report verify
codesign --verify --deep --strict "$SOURCE"
INPUT_METHODS="$HOME/Library/Input Methods"
TARGET="$INPUT_METHODS/EggIME.app"

mkdir -p "$INPUT_METHODS"
STAGING="$(mktemp -d "$INPUT_METHODS/.EggIME-install.XXXXXX")"
BACKUP=''
cleanup() {
    if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then
        if [[ ! -e "$TARGET" ]]; then mv "$BACKUP" "$TARGET" || return; else return; fi
    fi
    rm -rf "$STAGING"
}
trap cleanup EXIT
report copying
ditto "$SOURCE" "$STAGING/EggIME.app"
report staging
codesign --verify --deep --strict "$STAGING/EggIME.app"
# Keep the original input method available until the replacement is ready.
report ready
for attempt in {1..60}; do
    [[ -f "$SCRIPT_DIR/continue" ]] && break
    [[ -f "$SCRIPT_DIR/cancel" ]] && exit 4
    sleep 0.2
done
[[ -f "$SCRIPT_DIR/continue" ]] || exit 4
report waiting
for attempt in {1..25}; do
    /usr/bin/pgrep -x -u "$UID" EggIME >/dev/null 2>&1 || break
    sleep 0.2
done
if /usr/bin/pgrep -x -u "$UID" EggIME >/dev/null 2>&1; then exit 2; fi
if [[ -e "$TARGET" ]]; then
    EXISTING_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$TARGET/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$EXISTING_ID" != 'local.eggime.inputmethod.EggIME' ]]; then
        printf '安裝位置已有其他應用程式，未覆蓋。\n' >&2
        exit 1
    fi
    BACKUP="$STAGING/previous"
    mv "$TARGET" "$BACKUP"
fi
report replacing
mv "$STAGING/EggIME.app" "$TARGET"
report registering
if ! "$TARGET/Contents/MacOS/EggIME" --register --managed-update || ! cmp -s "$SOURCE/Contents/MacOS/EggIME" "$TARGET/Contents/MacOS/EggIME"; then
    if [[ -n "$BACKUP" ]]; then
        mv "$TARGET" "$STAGING/rejected"
        mv "$BACKUP" "$TARGET"
        "$TARGET/Contents/MacOS/EggIME" --register --managed-update || true
        report reverted
    fi
    exit 3
fi
report installed
BACKUP=''
