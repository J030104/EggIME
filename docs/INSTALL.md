# 安裝與更新

下載 Release 的 macOS ZIP 與 `SHA256SUMS.txt`，在同一資料夾核對：

```sh
shasum -a 256 -c SHA256SUMS.txt
```

解壓縮，按兩下 `install.command`。安裝位置是 `~/Library/Input Methods/EggIME.app`。更新前，先切換到其他輸入法並結束蛋注音；安裝程式會備份舊版。

目前採本機 ad-hoc 簽章，沒有 Apple Developer ID 簽章或 Apple 公證。若 macOS 阻擋開啟，請確認下載自本儲存庫且校驗相符，再依系統提示或「系統設定 → 隱私權與安全性」處理。無須關閉 Gatekeeper 或 SIP。

從選單列選擇蛋注音。若還沒出現，重新登入，再到「系統設定 → 鍵盤 → 輸入方式」加入。

## 先試打

解壓後可開啟同一個 App 的獨立試打視窗：

```sh
open EggIME.app --args --demo
```

README 的影片使用此視窗逐鍵實錄。它使用相同的組字核心，但各 App 的系統輸入法相容性仍需實際試用。

## 個人資料與移除

設定、個人詞彙與備份保存在 `~/Library/Application Support/EggIME/`。移除前切換輸入來源，從鍵盤設定移除蛋注音，再將已安裝 App 移至垃圾桶。個人資料可另外備份或移除。
