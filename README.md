<div align="center">
  <img src="assets/eggime-menu.png" width="110" height="90" alt="蛋注音的 Mac 輸入法圖示">
  <h1>蛋注音 EggIME</h1>
  <p><strong>中文、English，一句話順順打。</strong></p>
  <p>熟悉的大千注音 · 中英混輸 · Tab 英文補全</p>
  <p>
    <a href="https://github.com/J030104/EggIME/releases/latest"><img src="https://img.shields.io/badge/下載-v1.2.7-F7CA40?style=for-the-badge&labelColor=29251C" alt="下載 v1.2.7"></a>
    <a href="#快速開始"><img src="https://img.shields.io/badge/macOS-Apple_silicon-29251C?style=for-the-badge&logo=apple&logoColor=white" alt="macOS Apple silicon"></a>
  </p>
  <p><a href="#看它怎麼打">看實際操作</a> · <a href="#快速開始">安裝</a> · <a href="docs/DEVELOPMENT.md">原始碼與建置</a></p>
</div>

## 安裝前請先了解風險

**目前是未經 Apple 公證的版本，也沒有 Apple Developer ID 簽章。** macOS 可能阻擋開啟。選擇「仍要打開」代表你信任並允許這個程式執行，可能使電腦與個人資料暴露於惡意軟體風險。SHA-256 相符只能確認下載檔案一致，不能代替 Apple 的安全審查。只在理解並接受風險時繼續。

以下流程只允許單一 App；不需要停用 Gatekeeper 或 SIP。參考 [Apple 官方說明](https://support.apple.com/en-us/102445)。

## 快速開始

**Apple silicon（M 系列）· macOS 26 以上**

已安裝蛋注音？請先看[如何更新](#github-更新)。

### 1 手動下載與安裝

1. [下載最新版本](https://github.com/J030104/EggIME/releases/latest)的 `EggIME-1.2.7-macOS-arm64.zip` 與 `SHA256SUMS.txt`，放在同一個資料夾。
2. 更新舊版時，先切到 **ABC／英文**。開啟「活動監視器」，搜尋 `EggIME`，選取後按停止 →「結束」。
3. 開啟「終端機」，先在 ZIP 與 checksum 所在資料夾核對：

```sh
cd ~/Downloads && shasum -a 256 -c SHA256SUMS.txt
```

確認顯示 **EggIME-1.2.7-macOS-arm64.zip: OK** 才繼續；其他版本的 OK 不算。若失敗或找不到檔案，先停止。瀏覽器若將 checksum 更名為 `SHA256SUMS (1).txt`，請改用這次下載檔的實際名稱。

核對成功後，完整解壓縮 ZIP，再執行安裝。

```sh
cd ~/Downloads/EggIME-1.2.7-macOS-arm64 && bash ./install.command
```

下載或解壓位置不同時請改用實際路徑。不要使用 `sudo`，也不要另外下載建置工具。安裝位置是 `~/Library/Input Methods/EggIME.app`，舊版會備份，設定與詞彙保留。這裡直接以 Bash 執行已核對的安裝腳本；你同樣需要信任其原始碼與來源。

### 2 第一次允許啟動

**先完成這一步，再從輸入來源選蛋注音，避免系統反覆嘗試啟動。**

1. Finder 按 <kbd>⌘⇧G</kbd>，輸入 `~/Library/Input Methods`，找到**已安裝的** `EggIME.app`。不要使用 Downloads 裡的另一份 App。
2. 按兩下它。若看到 Apple 無法驗證是否含有惡意軟體，按 **Done／完成**。
3. 開啟「系統設定 → 隱私權與安全性」，往下找到 EggIME，按 **Open Anyway／仍要打開**。
4. 依 macOS 提示認證，再按 **Open／打開**。這會為該 App 建立例外；更新版本後可能需要再做一次。若你不願接受風險，請停止安裝。

若沒有被 macOS 阻擋，或已存在允許例外，不必找「仍要打開」，直接繼續下方步驟。

### 3 切換並確認可以輸入

右上角輸入來源選單選「蛋注音／EggIME」。若沒有列出，到「系統設定 → 鍵盤 → 文字輸入 → 編輯 → ＋」加入 EggIME；仍未出現時重新登入。

蛋注音是**背景輸入法**，正常啟動不會出現一般 App 主視窗。請開啟 TextEdit，以注音輸入「你好」，再測試 `on`＋空格及符號的 <kbd>↓</kbd> 候選。能實際輸入才算啟動完成；單看安裝成功訊息還不夠。

若警告一直重複，先切回 ABC／英文，回到上一步批准**已安裝路徑**的 App。[完整安裝與故障排除](docs/INSTALL.md)。

## GitHub 更新

**已安裝 v1.2.7 或更新版本**　從輸入法選單選「檢查更新…」，有新版時按一次「下載並安裝」。你可以看到更新進度，不必開啟終端機。蛋注音會核對 GitHub Releases 安裝包的 SHA-256、App 識別與簽章，保留設定與詞彙。安裝期間會暫時切到英文，完成後會嘗試切回原本的蛋注音模式並顯示結果。若 macOS 要求允許新版本開啟，請依上方第 2 步處理。

**版本管理**　預設不保留舊版。可選擇最近 1～5 版，下次成功切換時套用。選擇 GitHub 上的版本後按「只下載保留」可另外保留指定版本。選本機副本後可切換或移除。切回舊版後，功能和更新流程也會回到當時的版本。舊版留下的備份不會自動刪除。

**安裝紀錄**　只在本機記錄時間、版本與結果。舊版備份時間代表當時有該版本，不代表首次安裝日期。從「檢查更新…」開啟視窗即可查看。

**從 v1.2.6 或更早版本升級**　這次仍使用舊版流程。選「檢查更新…」→「下載更新」→「安裝並結束蛋注音」，完成後重新選取蛋注音。若下載後仍停在舊版，先切到 ABC，在「活動監視器」選取 `EggIME`，按停止 →「結束」，確認程序消失後再依[手動安裝說明](docs/INSTALL.md)重試。

### 先前版本

v1.2.6 修正「配偶」的注音輸入。中文後按 `.` 輸入 ㄡ，按 Shift + `.` 輸入句號。純英文模式預設關閉，只能從選單或偏好設定手動開啟。

v1.2.5 補齊未公證風險、首次允許啟動與背景輸入法檢查指引。v1.2.4 修正安裝包誤用開發腳本；安裝時直接使用同層 App，不需建置工具或 sudo。v1.2.3 已修正系統輸入來源選單按鈕無反應。v1.2.1／v1.2.2 若無法檢查更新，請先下載本頁的安裝包手動更新一次。

## 看它怎麼打

[![蛋注音實機操作：中英混輸、Tab 補全與標點選字](assets/eggime-demo.gif)](assets/eggime-demo.mp4)

<p align="center"><a href="assets/eggime-demo.mp4">▶ 觀看完整影片</a></p>

在 Mac 上以蛋注音獨立試打視窗逐鍵實錄，以 **2× 速度**播放；右下角同步顯示實際按鍵。

> 嗨歡迎光臨 我是 Egg。Thanks for coming!<br>
> 這是我的中英混輸 project 蛋注音，能讓你在不用切換輸入法的情況下，<br>
> 輸入中文和 English，打字速度更上層樓！

## 打字時，少一點切換

| 中英接著打 | 英文少打幾個字 | 標點順手選 |
| :--- | :--- | :--- |
| 用注音寫中文，接著寫英文，同一句不用切換輸入法。 | 輸入 `proj`，按 <kbd>Tab</kbd> 接受 `project`。 | 按 <kbd>↓</kbd> 展開候選，用 <kbd>↑</kbd>／<kbd>↓</kbd> 移動、<kbd>Enter</kbd> 確認，也能直接按數字選字。 |

符號按 <kbd>↓</kbd> 時，目前字形排在第一個，全形與半形都能選擇；`on` 加空格也會保留英文。

整句送出前可以移動游標、退格修改；寫好了，按 <kbd>Enter</kbd>。偏好設定還能調整自動空格、候選樣式與個人詞彙。本機 AI 在你的 Mac 上協助同音字排序。

<details>
<summary>幾個常用按鍵</summary>

| 按鍵 | 用途 |
| --- | --- |
| <kbd>Tab</kbd> | 接受英文補全；已開啟候選時展開或收合多欄選字。 |
| <kbd>↓</kbd> | 展開中文、英文或標點候選。 |
| <kbd>↑</kbd> / <kbd>↓</kbd> | 在候選選單移動，按 Enter 確認。 |
| <kbd>1</kbd>–<kbd>9</kbd> | 選單開啟時，直接選擇對應編號的候選。 |
| <kbd>Enter</kbd> | 確認候選或送出組字。 |
| <kbd>←</kbd> / <kbd>→</kbd> / <kbd>⌫</kbd> | 移動游標與修改。 |
| <kbd>Shift</kbd> + <kbd>,</kbd> / <kbd>.</kbd> | 全形逗號與句號。 |
| <kbd>Esc</kbd> | 關閉候選。 |

</details>

<p align="center">
<a href="docs/DEVELOPMENT.md">從原始碼建置</a> ·
<a href="docs/KNOWN_ISSUES.md">相容性與已知問題</a> ·
<a href="https://github.com/J030104/EggIME/issues">回報問題</a>
</p>

---

EggIME 自行撰寫的程式碼採 [MIT](LICENSE) 授權。第三方引擎、詞庫、模型與執行環境保留各自授權，詳見 [第三方來源](THIRD_PARTY_NOTICES.md)。完整原始碼、測試及建置腳本收錄於本儲存庫；可直接使用的 App 與模型環境由 Releases 提供。
