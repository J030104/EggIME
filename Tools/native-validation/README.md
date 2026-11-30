# 原生實體鍵碼驗收工具

這是獨立驗收工具，蛋注音日常輸入不依賴它。執行實體送鍵前需使用者明確同意，並由 macOS 授予工具輔助使用控制權。

- 只開啟本專案 `Verification/EggIME-50-native.txt`，每次送鍵前核對前景 App、文件網址，以及焦點為該視窗所屬的正文文字區（`AXTextArea`）。同文件的搜尋欄等其他控制項不通過檢查。
- 只接受已通過核心驗收的計畫，每次最多五句；沒有 Backspace、Delete、Command 或 Control 動作。
- 只選擇已啟用的輸入來源，不呼叫系統授權或啟用輸入法。
- 不讀取其他文件內容，不連線、不傳送資料、不自動購買或重設額度。
- `--preflight` 只讀取目前能力並寫入暫存狀態報告，不送鍵、不請求權限。

macOS 的輔助使用權限本身具備控制其他 App 的能力；上面的文件與按鍵限制由這份可檢視程式實作。沒有該權限時工具會停止。

核心計畫使用隔離資料並關閉 AI／使用記憶，實際輸入法的設定可能不同。預錄的候選索引可能因使用記憶或排序改變；正式驗收須記錄當時設定並逐句讀回輸出。完整唯讀審核與修正範圍見 [驗收工具審核](../../Verification/native-helper-readonly-audit.md)。

逐批讀回工具位於 `../verification/verify-native-batch.py`；在專案根目錄執行 `python3 Tools/verification/verify-native-batch.py 50 FIRST LAST`，新增 8 句用 `8`。它會保存原始輸出、檢查本批 IDs 與零刪字，再更新 ledger；僅在使用者同意的新測試副本操作，避免覆寫已封存證據。
