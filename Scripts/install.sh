#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ "$EUID" -eq 0 ]]; then
    printf '請不要使用 sudo；蛋注音只安裝到目前使用者的資料夾。請以目前帳號重新執行。\n' >&2
    exit 77
fi
PACKAGED=false
CHECK_ONLY=false
if [[ -d "$SCRIPT_DIR/EggIME.app" ]]; then
    SOURCE="$SCRIPT_DIR/EggIME.app"
    PACKAGED=true
elif [[ "$(basename -- "${BASH_SOURCE[0]}")" == 'install.command' ]]; then
    printf '找不到同層的 EggIME.app。請完整解壓縮安裝包後重試。\n' >&2
    exit 1
else
    PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
    SOURCE="$PROJECT_ROOT/Build/EggIME.app"
fi
if [[ "$#" -gt 1 ]]; then
    printf '用法：install.sh [--skip-build|--check]\n' >&2
    exit 64
fi
case "${1:-}" in
    '') if [[ "$PACKAGED" == false ]]; then "$SCRIPT_DIR/build-app.sh"; fi ;;
    --skip-build) ;;
    --check) CHECK_ONLY=true ;;
    --help|-h) printf '用法：install.sh [--skip-build|--check]\n安裝包直接使用同層 EggIME.app，不需要建置工具。\n--skip-build 使用既有開發成品。\n--check 僅檢查來源，不安裝或註冊。\n'; exit 0 ;;
    *) printf '用法：install.sh [--skip-build|--check]\n' >&2; exit 64 ;;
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
SOURCE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SOURCE/Contents/Info.plist" 2>/dev/null || true)"
SOURCE_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$SOURCE/Contents/Info.plist" 2>/dev/null || true)"
if [[ ! "$SOURCE_VERSION" =~ ^[0-9]+([.][0-9]+)*$ || ! "$SOURCE_BUILD" =~ ^[0-9]+([.][0-9]+)*$ ]]; then
    printf '成品缺少有效版本或建置編號，未安裝。\n' >&2
    exit 1
fi
codesign --verify --deep --strict "$SOURCE"
if [[ "$CHECK_ONLY" == true ]]; then
    printf '來源檢查通過：%s\n版本 %s（build %s）；尚未安裝或註冊。\n' "$SOURCE" "$SOURCE_VERSION" "$SOURCE_BUILD"
    exit 0
fi
INSTALL_LIBRARY="$HOME/Library"
STAGING_ONLY=false
# An explicit isolated staging root exercises the real copy/backup transaction
# without touching the active installation or registering a system input source.
if [[ -n "${EGGIME_INSTALL_STAGING_ROOT:-}" ]]; then
    case "$EGGIME_INSTALL_STAGING_ROOT" in
        /*) ;;
        *) printf '隔離安裝根目錄必須是絕對路徑。\n' >&2; exit 64 ;;
    esac
    mkdir -p "$EGGIME_INSTALL_STAGING_ROOT"
    INSTALL_LIBRARY="$(cd -- "$EGGIME_INSTALL_STAGING_ROOT" && pwd -P)"
    REAL_LIBRARY="$(cd -- "$HOME/Library" && pwd -P)"
    if [[ "$INSTALL_LIBRARY" == "$REAL_LIBRARY" || "$INSTALL_LIBRARY" == "$REAL_LIBRARY/"* ||
          "$INSTALL_LIBRARY" == '/Library' || "$INSTALL_LIBRARY" == '/Library/'* || "$INSTALL_LIBRARY" == '/' ]]; then
        printf '隔離安裝根目錄不可指向正式 Library。\n' >&2
        exit 64
    fi
    for component in 'Input Methods' 'Input Methods/EggIME.app' 'Application Support' 'Application Support/EggIME' 'Application Support/EggIME/Install Backups'; do
        if [[ -L "$INSTALL_LIBRARY/$component" ]]; then
            printf '隔離安裝目的地不可使用符號連結：%s\n' "$component" >&2
            exit 64
        fi
    done
    STAGING_ONLY=true
elif /usr/bin/pgrep -x EggIME >/dev/null 2>&1; then
    printf '蛋注音目前正在執行。請先切換到其他輸入法並關閉蛋注音，再執行安裝。\n' >&2
    exit 2
fi
INPUT_METHODS="$INSTALL_LIBRARY/Input Methods"
TARGET="$INPUT_METHODS/EggIME.app"
BACKUP_ROOT="$INSTALL_LIBRARY/Application Support/EggIME/Install Backups"
mkdir -p "$INPUT_METHODS"
STAGING="$(mktemp -d "$INPUT_METHODS/.EggIME-install.XXXXXX")"
BACKUP=''
PREVIOUS=none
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
    PREVIOUS="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET/Contents/Info.plist")"
    mkdir -p "$BACKUP_ROOT"
    BACKUP="$BACKUP_ROOT/EggIME-$(date +%Y%m%d-%H%M%S)-$$.app"
    mv "$TARGET" "$BACKUP"
fi
mv "$STAGING/EggIME.app" "$TARGET"
if [[ "$STAGING_ONLY" == true ]]; then
    printf '隔離安裝副本已驗收：%s\n未變更或註冊系統輸入來源。\n' "$TARGET"
    exit 0
fi
printf '檔案已安裝：%s\n' "$TARGET"
set +e
"$TARGET/Contents/MacOS/EggIME" --register --previous-version "$PREVIOUS"
REGISTER_STATUS=$?
set -e
if [[ "$REGISTER_STATUS" -ne 0 ]]; then
    printf '檔案已安裝，但系統註冊尚需確認。請重新登入，再到「系統設定 → 鍵盤 → 輸入方式」加入蛋注音。\n'
    exit "$REGISTER_STATUS"
fi
if [[ -n "$BACKUP" && "$BACKUP" == "$BACKUP_ROOT"/EggIME-*.app ]]; then
    mv "$BACKUP" "$STAGING/previous"
fi
printf '請從輸入來源選單選擇「蛋注音」開始使用；原有輸入法與目前輸入來源均未被替換。\n'
