# 實作結構與維護入口

EggIME 採原生 AppKit、InputMethodKit、Swift 與 Objective-C++。核心不依賴視窗，能以按鍵序列測試；宿主文字範圍、候選視窗與模式快捷鍵由 macOS adapter 處理。

## 模組關係

```mermaid
flowchart TD
  Host[宿主 App 的按鍵與文字範圍] --> Adapter[HeInputController]
  Adapter --> Composer[IMEComposer：組字狀態與游標]
  Composer --> Phonetics[PhoneticBuffer：原鍵與四類注音槽]
  Composer --> Chinese[ChineseEngine → C API → C++ 詞語網格]
  Composer --> English[EnglishPredictionEngine]
  Composer --> Memory[英文／中文／常用句記憶]
  Composer --> Spacing[SpacingPolicy]
  Composer -->|候選句與 generation| Debounce[100 ms debounce]
  Debounce --> AI[RerankService → 本機 Python／MLX]
  AI -->|過期結果排除| Composer
  Composer -->|依設定轉換繁簡| Snapshot[CompositionSnapshot]
  Snapshot --> Panels[組字／候選／解鎖視窗]
  Composer -->|依設定轉換繁簡的定稿文字| Adapter
  Adapter -->|宿主前文空格、一次插入| Host
```

## 檔案入口與責任

| 檔案 | 重要責任 |
|---|---|
| `Sources/EggIMECore/IMEComposer.swift` | 每個宿主 client 的組字、片段與游標；按鍵優先序；候選模式；學習與 AI 套用時機 |
| `Sources/EggIMECore/Phonetics.swift` | 原始按鍵、聲母／介音／韻母／聲調四槽、嚴格次序與合法前綴分開判斷 |
| `Sources/EggIMECore/SpacingPolicy.swift` | 中英交界與補全後空格，保留手動空格，Unicode scalar 字類判斷 |
| `Sources/EggIMECore/ChineseEngine.swift` | Swift 封裝與鎖；JSON 值傳遞，不把 C++ 物件生命週期暴露給 UI |
| `Sources/EggEngineBridge/Bridge.mm` | 句子網格、手動／AI 覆寫、詞彙讀音推算、日期宏、記憶加分的語言模型 decorator |
| `Sources/EggEngineBridge/Vendor/Engine/` | 固定公開 commit 的未修改中文引擎來源 |
| `Sources/EggIMECore/EnglishPrediction.swift` | 有序詞典二分搜尋、最多 4,000 個前綴命中、頻率／記憶排名、大小寫呈現 |
| `Sources/EggIMECore/LearningMemory.swift` | 三種獨立記憶的原子保存、門檻與時間衰減 |
| `Sources/EggIMECore/VocabularyStore.swift` | 使用者詞、排除詞及快捷文字的格式與原子寫檔 |
| `Sources/EggIMECore/MeowBouncer.swift` | 快速輸入與持續重複的偵測，不作全系統鍵盤攔截 |
| `Sources/EggIMECore/RerankService.swift` | 子程序、本機協定、非同步啟動、取消、冷卻、有上限的重新啟動 |
| `Sources/EggIMECore/Models.swift` | 設定預設與保存、App 內資源定位、候選／快捷文字模型 |
| `Sources/EggIMEApp/InputController.swift` | IMK client、UTF-16 宿主文字範圍、標記與插入、Shift 左右側、AI debounce |
| `Sources/EggIMEApp/CandidatePanel.swift` | 不奪走輸入焦點的候選視窗、頁面、欄列、螢幕邊界與滑鼠選字 |
| `Sources/EggIMEApp/PreferencesWindow.swift` | 設定與資料夾操作；儲存失敗可顯示於視窗 |
| `Sources/EggIMEApp/VocabularyWindow.swift` | 中文、英文、排除詞與快捷文字編輯，儲存後通知重載 |
| `Sources/EggIMEApp/DemoWindow.swift` | 直接呼叫核心的獨立試打，不經系統 IMK 路由 |
| `Sources/EggIMEApp/main.swift` | IMKServer、註冊／狀態／成品檢查 CLI，以及設定與試打視窗啟動 |

## 組字與游標

同一 session 保留三部分：游標左側已定住的片段、目前的中文網格與原始輸入、游標右側片段。中文片段攜帶原始讀音與手動 pinned 節點，因此移回片段時可恢復選字。

每個音節完成後留在同一個 ReadingGrid，讓多字詞繼續競爭。切入明確英文時才凍結中文；游標在中文中間時，依讀音位置拆成左右片段。若切過手動多字詞，將交界附近的字保留為對應讀音上的手動選字。

原始英文與注音按鍵不可直接共用一個「已轉換文字」字串。四槽可以替換同類注音，原始按鍵仍需保留，供英文前綴、退格與模糊判斷使用。已判斷為完整英文的意圖會鎖住，避免尾端數字被當成聲調吞掉；遇到可辨識的英文前綴＋完整中文尾音節時，保留英文前綴再完成中文。

顯示與送出使用同一個 `SpacingPolicy.join`。自動空格不混入原始輸入。宿主插入前再檢查游標前文，處理跨 session 的中英交界；這一步不是重複替整段加空格。

## 按鍵優先序

1. 若開啟守門員，先處理鎖定狀態。
2. Command 與純英文直通模式，必要時先送出組字，再交還宿主。
3. Control／Option 的特定功能與鍵面符號輸出。
4. 已開啟的候選清單，優先處理選字、翻頁、符號與快捷文字篩選。
5. 實體數字鍵盤直接輸出。
6. 空白、反引號、一般文字、Enter／Tab／方向鍵與編輯鍵。

原生 adapter 另在這之前處理只按 Shift 的單擊／雙擊，以及 Control＋Command 的輸出模式切換。Shift 同時用來打字時不算純 Shift 點擊。

## 手動記憶與 AI

中文選字記憶不是只改候選清單順序：選字達門檻後，把 `reading → value → boost` 套進語言模型 decorator，再重建網格，保留游標與手動選字。AI 的 soft 選字不寫成手動 pin，也不算使用者選字學習。

英文排名以 `log10(frequency)` 加上有上限的近期使用提升；原始公開頻率不因使用者輸入被改寫。三種記憶分檔保存。關閉對應開關時，該路徑不再計入新的使用記憶。

AI 只替已有候選打分：主執行緒安排延遲工作，但模型在獨立程序。每次按鍵使 session `generation` 前進；送出、取消、移動、手動選字或新請求之後，舊結果不得改回當前文字。

套用 AI 前同時檢查：原 generation、原 active controller、沒有候選清單、沒有未完成原始輸入、分數數量相同、全部有限，且新候選超過目前候選的最小分數差。候選與手動 pinned 區間相交時不列入 AI 變體。

模型啟動不等待輸入按鍵。單次 HTTP 逾時 1.5 秒，失敗後冷卻 30 秒；同一生命週期的異常退出最多自動重新啟動一次。呼叫端可明確 stop 後重開一個生命週期。

## macOS 文字範圍

IMK API 的 `NSRange` 是 UTF-16。宿主前文先依 marked／selected range 找插入邊界，最多要求 1,024 個 UTF-16 code units，依宿主真正回傳的 `actualRange` 截取。無法確定範圍時不用猜測文字位置。

正式送出時，一般模式取代自己標記的範圍；浮動組字模式不把未定稿文字放入宿主。`inserting` 防止插入時觸發回呼造成重入。候選與組字面板不成為 key window，避免把下一個按鍵的焦點從宿主拉走。

## 建置產物

SwiftPM 的資源 bundle 會放在 `.app/Contents/Resources/`；程式先找成品內資源，再存取 SwiftPM 的開發用 `Bundle.module`，避免搬移成品後落入開發路徑。

AI 資源原樣複製到同一個核心資源目錄下的 `AI/`。相對連結保留；每個 Mach-O 先加入本機簽章，再簽外層 App。`--self-check` 在隔離暫存資料夾執行真實組字，用來確認打包沒有漏掉詞庫；不載入個人偏好，也不替系統整合驗收背書。

修改時先依責任選擇核心或 adapter。只有真正涉及宿主範圍、IMK 回呼、視窗焦點與系統來源選擇的問題才需要 GUI 驗證；核心回歸案例直接使用 `KeyStroke` 序列，可重現精確觸發條件。
