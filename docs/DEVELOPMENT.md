# 從原始碼建置

需要 Apple silicon Mac 與 Xcode Command Line Tools（`xcode-select --install`）。完整 AI 安裝包以 macOS 26 以上為目標。

```sh
git clone https://github.com/J030104/EggIME.git
cd EggIME
bash Scripts/test.sh
python3 Scripts/prepare-ai.py
bash Scripts/build-app.sh
open Build/EggIME.app --args --demo
```

`prepare-ai.py` 從固定版本的公開 Release 下載資源，先驗證 SHA-256，再還原模型與 Python 環境。已有安裝 ZIP 時可傳入 `--archive /path/to/EggIME-1.0.2-build.2026112404-macOS-arm64.zip`。這些大型第三方成品不存入 Git；所有 EggIME Swift、C++ 橋接與 Python helper、測試、詞庫、打包腳本及授權文件都包含在此儲存庫。

僅開發中英組字核心時可略過 `prepare-ai.py`。核心測試不需要模型；缺少模型時無法使用本機 AI 評分。完整安裝包自檢：

```sh
Build/EggIME.app/Contents/MacOS/EggIME --self-check
codesign --verify --deep --strict Build/EggIME.app
```

建置程式只產生成品，不會取代正在使用的輸入法。需要安裝時先切換到其他輸入來源，再執行 `bash Scripts/install.sh`。

## 專案結構

| 目錄 | 內容 |
| --- | --- |
| `Sources/EggIMEApp` | macOS 輸入法、選字介面、設定與獨立試打 |
| `Sources/EggIMECore` | 中英組字、標點、詞彙與本機模型通訊 |
| `Sources/EggEngineBridge` | 中文引擎橋接及保留授權的上游程式碼 |
| `Tests` | 組字、英文補全、標點、空格及回歸測試 |
| `Scripts` | 建置、安裝、測試與資源還原 |
| `Tools` | 開發與驗證工具原始碼 |
| `LICENSES` | 詞庫、模型及執行環境的原始授權與來源 |

v1.2.0（build 2026120301）依 macOS 注音修正括號、直線、冒號、雙引號與數字列符號的候選順序、替換及中文引號配對。簽章與編譯器差異可能使自行建置的二進位雜湊不同。

## 安裝包驗收

`Scripts/install.sh` 會優先使用同層 `EggIME.app`；作為 `install.command` 發行時，不會編譯。只有在開發目錄執行 `Scripts/install.sh` 才會建置 `Build/EggIME.app`。

```sh
python3 Tools/verification/test-installer.py Scripts/install.sh
```

測試在獨立暫存資料夾使用簽章的微型 App，涵蓋預先建置安裝、唯讀檢查、錯誤成品、備份及失敗還原。`EGGIME_INSTALL_STAGING_ROOT` 只建立隔離安裝副本，不會執行 `--register`；正式 Library 路徑與符號連結目的地均拒絕。現用程序拒絕測試另有 mkdir 阻擋器，避免回歸時寫入正式安裝。

發行前將腳本複製為 `install.command`，並在只有 App 與安裝腳本的完整解壓目錄執行：

```sh
bash ./install.command --check
EGGIME_INSTALL_STAGING_ROOT="$(mktemp -d /private/tmp/eggime-install-check.XXXXXX)" bash ./install.command
```

這項隔離驗收會實際複製與驗簽，但不註冊或切換系統輸入來源。完成後仍須核對 ZIP、解壓成品、版本、簽章與遠端資產。
