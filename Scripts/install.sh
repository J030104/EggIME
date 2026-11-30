#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SOURCE="$PROJECT_ROOT/Build/EggIME.app"
if [[ "$#" -gt 1 ]]; then
    printf '用法：install.sh [--skip-build]\n' >&2
    exit 64
fi
case "${1:-}" in
    '') "$SCRIPT_DIR/build-app.sh" ;;
    --skip-build) ;;
    --help|-h) printf '用法：install.sh [--skip-build]\n--skip-build 安裝已建置並通過本機簽章檢查的 Build/EggIME.app。\n'; exit 0 ;;
    *) printf '用法：install.sh [--skip-build]\n' >&2; exit 64 ;;
esac
if [[ ! -d "$SOURCE" ]]; then
    printf '找不到已建置的蛋注音。請先執行 build-app.sh。\n' >&2
    exit 1
fi
SOURCE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SOURCE/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$SOURCE_ID" != 'local.eggime.inputmethod.EggIME' ]]; then
    printf '成品的應用程式識別不符合蛋注音，未安裝。\n' >&2
    exit 1
fi
codesign --verify --deep --strict "$SOURCE"
INPUT_METHODS="$HOME/Library/Input Methods"
TARGET="$INPUT_METHODS/EggIME.app"
BACKUP_ROOT="$HOME/Library/Application Support/EggIME/Install Backups"
if /usr/bin/pgrep -x EggIME >/dev/null 2>&1; then
    printf '蛋注音目前正在執行。請先切換到其他輸入法並關閉蛋注音，再執行安裝。\n' >&2
    exit 2
fi
mkdir -p "$INPUT_METHODS"
STAGING="$(mktemp -d "$INPUT_METHODS/.EggIME-install.XXXXXX")"
BACKUP=''
cleanup() {
    if [[ -n "$BACKUP" && ! -e "$TARGET" && -d "$BACKUP" ]]; then mv "$BACKUP" "$TARGET" || true; fi
    rm -rf "$STAGING"
}
trap cleanup EXIT
ditto "$SOURCE" "$STAGING/EggIME.app"
codesign --verify --deep --strict "$STAGING/EggIME.app"
if [[ -e "$TARGET" ]]; then
    EXISTING_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$TARGET/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$EXISTING_ID" != 'local.eggime.inputmethod.EggIME' ]]; then
        printf '安裝位置已有其他應用程式，未覆蓋。\n' >&2
        exit 1
    fi
    mkdir -p "$BACKUP_ROOT"
    BACKUP="$BACKUP_ROOT/EggIME-$(date +%Y%m%d-%H%M%S)-$$.app"
    mv "$TARGET" "$BACKUP"
fi
mv "$STAGING/EggIME.app" "$TARGET"
printf '檔案已安裝：%s\n' "$TARGET"
set +e
"$TARGET/Contents/MacOS/EggIME" --register
REGISTER_STATUS=$?
set -e
if [[ "$REGISTER_STATUS" -ne 0 ]]; then
    printf '檔案已安裝，但系統註冊尚需確認。請重新登入，再到「系統設定 → 鍵盤 → 輸入方式」加入蛋注音。\n'
    exit "$REGISTER_STATUS"
fi
printf '請從輸入來源選單選擇「蛋注音」開始使用；原有輸入法與目前輸入來源均未被替換。\n'
