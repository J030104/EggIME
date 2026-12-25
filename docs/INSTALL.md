# 安裝與首次啟動

## 先了解風險

目前發行的 App 只有本機 ad-hoc 簽章，沒有 Apple Developer ID 身分，也未經 Apple 公證。macOS 的「Apple 無法驗證是否含有惡意軟體」代表驗證不足，不是已通過安全審查，也不能當成沒有惡意軟體的保證。

選擇「仍要打開」會允許這個 App 執行；你需要信任下載來源與程式內容，並承擔電腦或個人資料受到惡意程式影響的風險。SHA-256 只能確認檔案與公布的資產一致。若不接受這項風險，請不要繼續。

只使用 macOS 對單一 App 的例外，不要停用 Gatekeeper、SIP 或全域安全檢查。[Apple 官方說明](https://support.apple.com/en-us/102445)。

## 已安裝蛋注音，如何更新？

**版本管理**　預設不保留舊版。可選擇最近 1～5 版，下次成功切換時套用。選擇 GitHub 上的版本後按「只下載保留」可另外保留指定版本。選本機副本後可切換或移除。切回舊版後，功能和更新流程也會回到當時的版本。舊版留下的備份不會自動刪除。

**安裝紀錄**　只在本機記錄時間、版本與結果。舊版備份時間代表當時有該版本，不代表首次安裝日期。從「檢查更新…」開啟視窗即可查看。

**目前使用 v1.2.7 或更新版本**　先完成正在輸入的句子，從輸入法選單選「檢查更新…」。有新版時按「下載並安裝」確認一次，接著在視窗查看進度和結果，不必開啟終端機。蛋注音會驗證安裝包、保留設定與詞彙。安裝時會短暫切到系統英文，完成後會嘗試恢復原本的蛋注音模式。如果 macOS 阻擋新版，請先看下方「允許已安裝的 App 開啟」。

**目前使用 v1.2.6 或更早版本**　升到 v1.2.7 這一次仍由舊版負責更新。選「檢查更新…」→「下載更新」→「安裝並結束蛋注音」。安裝完成後，從輸入來源選單重新選取蛋注音。若沒有更新選項，可直接依下方步驟手動安裝。

### 已經下載，但不知道有沒有裝好

在終端機執行下列指令，查看安裝位置的版本。下載資料夾可能另有一份新版。

```sh
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$HOME/Library/Input Methods/EggIME.app/Contents/Info.plist"
```

- **仍是舊版**　舊程序若一直執行，安裝器會停止以免覆蓋使用中的 App。切到 ABC，開啟「活動監視器」，搜尋 `EggIME`，選取後按停止 →「結束」。確認程序消失，再依下方步驟手動安裝。
- **已是新版**　若還不能輸入，先確認已允許安裝位置的 App 開啟並選取蛋注音，再試打。請勿重複安裝。

## 手動下載與核對

下載[官方 Release](https://github.com/J030104/EggIME/releases/tag/v1.2.7) 的 `EggIME-1.2.7-macOS-arm64.zip` 及 `SHA256SUMS.txt`。兩個檔案放在同一資料夾時執行（以下以 ~/Downloads 為例，其他位置請使用實際路徑）：

```sh
cd ~/Downloads && shasum -a 256 -c SHA256SUMS.txt
```

確認輸出明確列出本次 `EggIME-1.2.7-macOS-arm64.zip: OK` 後再完整解壓縮。若 checksum 被瀏覽器更名，請使用本次下載檔的實際名稱；其他版本的 OK 不代表本次檔案通過。核對失敗時停止，不要繼續安裝。保留同層 `EggIME.app` 與 `install.command`；安裝包不需要 Xcode 或 build-app.sh。

## 安裝到目前使用者

先切換 ABC／英文。若已有舊版執行，開啟「活動監視器」，搜尋 EggIME，按停止 →「結束」。

在解壓縮的資料夾執行：

```sh
cd ~/Downloads/EggIME-1.2.7-macOS-arm64 &&
bash ./install.command --check &&
bash ./install.command
```

不要加 sudo。`--check` 只核對來源、版本、簽章，不安裝或註冊。正式安裝位置是 `~/Library/Input Methods/EggIME.app`；既有備份與個人資料在 `~/Library/Application Support/EggIME/`。

直接用 Bash 執行腳本是另一種啟動方式，並不代表它經過 Apple 審查。確認來源且理解腳本用途後才執行。若選擇按兩下 install.command 而被阻擋，可依 Apple 的單一檔案「仍要打開」流程允許腳本；App 本身仍需要下一步。

## 允許已安裝的 App 開啟

先保持 ABC／英文，避免系統不斷重試被擋的輸入法。

1. Finder 按 ⌘⇧G，前往 `~/Library/Input Methods`。
2. 按兩下那裡的 `EggIME.app`。出現「Apple could not verify…」時按 Done／完成。
3. 到「系統設定 → 隱私權與安全性」底部，為 EggIME 按 Open Anyway／仍要打開。
4. 依提示認證，再按 Open／打開。這是對該 App 的信任例外，新版本可能需要重做。

請確認批准的是已安裝位置，不是 Downloads 或專案裡的另一份副本。若安裝末尾的註冊被阻擋，App 檔案可能已複製成功；先完成批准，不要反覆覆蓋安裝。批准後可補做註冊：

```sh
"$HOME/Library/Input Methods/EggIME.app/Contents/MacOS/EggIME" --register
```

若當次沒有被 macOS 阻擋，或已經允許此版本，不必尋找「仍要打開」，可直接繼續。

## 開始輸入與確認

從右上角輸入來源選「蛋注音／EggIME」。沒有列出時，到「系統設定 → 鍵盤 → 文字輸入 → 編輯 → ＋」加入；必要時重新登入。

它是背景輸入法，不會自動顯示一般 App 視窗。開啟 TextEdit，先試「你好」，再試英文 on＋空格，以及冒號／括號的 ↓ 候選。需要偏好設定時，再從輸入來源選單開啟。

如果警告不停出現，先切回英文，再確認已完成對已安裝 App 的批准。不要按 Move to Trash 後繼續嘗試，因為程式可能已被移除；若不願信任此版本，停止使用即可。

## 移除

切換至其他輸入來源，在鍵盤設定移除蛋注音，再移除 `~/Library/Input Methods/EggIME.app`。個人資料與備份可另外保留或移除。
