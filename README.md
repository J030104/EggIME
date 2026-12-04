<div align="center">
  <img src="assets/eggime-menu.png" width="110" height="90" alt="蛋注音的 Mac 輸入法圖示">
  <h1>蛋注音 EggIME</h1>
  <p><strong>中文、English，一句話順順打。</strong></p>
  <p>熟悉的大千注音 · 中英混輸 · Tab 英文補全</p>
  <p>
    <a href="https://github.com/J030104/EggIME/releases/latest"><img src="https://img.shields.io/badge/下載-v1.2.4-F7CA40?style=for-the-badge&labelColor=29251C" alt="下載 v1.2.4"></a>
    <a href="#快速開始"><img src="https://img.shields.io/badge/macOS-Apple_silicon-29251C?style=for-the-badge&logo=apple&logoColor=white" alt="macOS Apple silicon"></a>
  </p>
  <p><a href="#看它怎麼打">看實際操作</a> · <a href="#快速開始">安裝</a> · <a href="docs/DEVELOPMENT.md">原始碼與建置</a></p>
</div>

## GitHub 更新

v1.2.4 修正安裝包誤用開發腳本；安裝時直接使用同層 App，不需建置工具或 sudo。v1.2.3 已修正系統輸入來源選單按鈕無反應。v1.2.1／v1.2.2 若無法檢查更新，請先下載本頁的安裝包手動更新一次。

輸入法選單 → **檢查更新…** → **下載更新** → **安裝並結束蛋注音**。安裝包從本儲存庫的 GitHub Releases 下載，先核對 SHA-256、App 識別與簽章，並備份舊版。安裝時暫時切換至系統英文；完成後重新選取蛋注音，設定與詞彙會保留。更新為手動觸發。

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

## 快速開始

**Apple silicon（M 系列）· macOS 26 以上**

1. [下載最新版本](https://github.com/J030104/EggIME/releases/latest)的 `EggIME-1.2.4-macOS-arm64.zip`，解壓縮。
2. 按兩下 `install.command`。更新前，先切換到其他輸入法並關閉蛋注音。
3. 在輸入來源選單選「蛋注音」，開始打字。若沒有出現，重新登入，並在「系統設定 → 鍵盤 → 輸入方式」加入。

安裝包尚未經 Apple 公證。macOS 如有安全提示，請先核對下載來源與 [安裝說明](docs/INSTALL.md)。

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
