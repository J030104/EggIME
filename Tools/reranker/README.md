# EggIME 本機 AI 候選評分

這是 EggIME 自行實作的可獨立執行模組，以公開 Qwen 基礎模型替既有候選打分。它不產生任意新句子，不要求帳號，執行時只讀隨附本機模型。沒有執行、複製或包裝已安裝的 Zing helper，也沒有使用其內附權重、商標素材、私用詞庫或使用者設定。

## 資源與相容性

目前隨附的 MLX 0.32.4 與 mlx-metal 0.32.4 官方 wheel 標籤為 `macosx_26_0_arm64`，因此此 AI 套件需要 **Apple silicon 與 macOS 26 以上**。一般選字引擎有自己的系統需求；AI 缺少或無法執行時，`RerankService` 回傳 nil，讓呼叫端維持一般選字。

將 `ResourcesAI` 的內容原樣放在呼叫端 resourceDirectory 的 `AI` 子目錄：

~~~text
<resourceDirectory>/AI/
  reranker.py
  manifest.json
  model/
    config.json
    model.safetensors
    tokenizer.json
    ...公開 tokenizer 與模型說明...
  Python/
    bin/python3 -> ../cpython-3.12.13-macos-aarch64-none/bin/python3.12
    cpython-3.12.13-macos-aarch64-none/
      bin/python3.12
      lib/python3.12/site-packages/...
~~~

Python 使用 Astral python-build-standalone 的 CPython 3.12.13（build 20260623）。隨附 Python aliases 是相對連結；已把 runtime 複製到另一個暫存位置，確認 Python 與 MLX 可匯入。打包時須保留相對連結與 Python/MLX 內的共享函式庫、Metal 資源，並讓整個 App 的簽署流程涵蓋內嵌執行檔；這份模組驗證不等於已完成 Developer ID 公證。

## 取得公開資源

從 EggIME 專案根目錄執行：

~~~sh
bash Scripts/prepare-ai.sh
~~~

此步驟會連網下載，使用 `uv` 安裝專案內的 Python 及官方 PyPI wheels，並從 Hugging Face 公開 repository 取得固定模型 revision。cache 放在專案外側 workspace 的 `work/eggime-ai-cache`，runtime 放在 `ResourcesAI/Python`，不使用 global pip、不改 global Python 設定，也不使用隱含 Hugging Face 登入憑證。

`requirements.in` 記錄直接依賴，`requirements.lock` 固定已實測的完整相依版本。lock 不包含 standalone Python 自帶 pip 的暫存安裝路徑。runtime 的實際 Python build、wheel tags、每個套件版本及模型檔 SHA-256 保存在 `ResourcesAI/manifest.json`；重建後應比對該檔，因為 uv 的 standalone 發行 build 可能隨工具版本更新。

公開模型：

- Repository：[`mlx-community/Qwen2.5-0.5B-4bit`](https://huggingface.co/mlx-community/Qwen2.5-0.5B-4bit/tree/8b4323d7cf06a376179d6eb5358ed1c66902529a)
- 固定 revision：`8b4323d7cf06a376179d6eb5358ed1c66902529a`
- 基礎模型：[`Qwen/Qwen2.5-0.5B`](https://huggingface.co/Qwen/Qwen2.5-0.5B)
- 授權：Apache-2.0；原始 license 固定 revision：`060db6499f32faf8b98477b0a26969ef7d8b9987`
- `model.safetensors`：278,064,920 bytes；SHA-256 `f12df4ce5d791cef82d4679abbb666128db18d864b5cdbf11c2ceaf58c6a49ea`

該 MLX 模型卡記錄了上游轉換來源；保留的模型卡與 tokenizer 檔也是公開模型的一部分。完整授權與其他相依元件公告在 `LICENSES/AI`，並保留在 runtime 原本的 `.dist-info` 內。

## 分數定義

令 `P = "中文句子：" + context`。先分別 tokenize `P` 與每個 `P + candidate`（關閉 special tokens）。由於 BPE 可能跨越 context/candidate 邊界合併，從這些 token 序列求最短共同 prefix 長度，至少保留一個已知 token。

模型只做 causal forward，不呼叫 generate 或 chat template。對各候選共同 prefix 後的真實 token，將 `logits - logsumexp(logits)` 中對應的 next-token log probability 相加：

~~~text
score(candidate) = Σ log P(token_i | token_0 ... token_(i-1))
~~~

分數愈高代表此模型認為該候選在固定前文後更自然。沒有長度正規化；不同 token 長度存在天然偏差，這不是機率百分比，也不是保證正確的文法判定。沒有可評分 suffix 或非有限數字時回傳固定有限低分 `-1e30`。每個候選獨立 forward、無持久 KV cache，每批結束清理 MLX allocator cache。

## 本機通訊與限制

Swift 以隔離模式 `python3 -I -B` 啟動 helper，指定本機模型路徑、`--port 0` 及父程序 PID。helper 在載入模型並以固定公開例句 warmup 後，才於 stdout 輸出一行：

~~~json
{"event":"ready","protocol":1,"port":54321,"device":"gpu","max_candidates":64,"max_sequence_tokens":512}
~~~

實際 port 由作業系統分配，僅綁定 `127.0.0.1`。每次啟動生成新的 256-bit 隨機 token，只經子程序環境傳入；token 不寫入檔案或 stdout，helper 讀取後將其從自身環境映射移除。`POST /score` 與 `GET /health` 均需要 `Authorization: Bearer <token>`。

~~~json
{"sentences":["今天心情很好","今天新情很好"],"context":""}
~~~

成功回應（順序與候選一致）：

~~~json
{"scores":[-15.112021446228027,-35.068878173828125]}
~~~

| 限制 | 上限 |
|---|---:|
| HTTP body | 131,072 bytes |
| 候選數 | 64 |
| context | 512 個 Python Unicode code points |
| 每個候選 | 256 個 Python Unicode code points，且不可為空 |
| 每個完整 token 序列 | 512 tokens |
| 全部候選 token 總量 | 8,192 tokens |
| HTTP 讀取等待 | 2 秒 |
| Swift 單次評分等待 | 1.5 秒 |
| Swift 非同步模型啟動期限 | 120 秒 |
| HTTP 或推論失敗後冷卻 | 30 秒 |
| helper 自動重新啟動 | 最多一次；stop 後重新 prepare 為新生命週期 |

Swift 字元長度預檢使用 `String.count`；helper 仍以自己的 Unicode 與 token 限制做最後檢查。回應上限 65,536 bytes；只接受候選數吻合的有限分數。沒有驗證 token 時回 401、body 超限回 413、候選／token 超限回 422；其他格式錯誤回 400，推論失敗回 503。沒有 request 內容日誌。

Swift `prepare()` 不等待模型載入。新請求取消舊請求，使用請求 UUID 與 generation 忽略過期回應；`cancel()` 不終止模型，`stop()` 會終止自己啟動的 helper。父程序消失時 helper 也會退出。這些規則只管理 AI 結果是否交回，呼叫端仍須在套用時重查游標、候選窗與手動選字鎖定狀態。

## 已執行的驗證與界線

`validation.json` 保存真實本機 GPU 模型測試、公開來源、hash、當前主機與時間；`swift-validation.json` 保存 Swift 到模型的端到端驗證；`unit-validation.log` 保存專用 Swift Testing 程序生命週期測試。

已驗證真模型能把「今天心情很好」排在「今天新情很好」前，把「鑰匙在桌上」排在「鑰匙再桌上」前；並驗證未授權、body／候選／token 超限、父程序退出、runtime 搬移、取消、冷卻、停止與一次重啟上限。這是兩組方向性例句與生命週期測試，尚未量測大樣本選字準確率、長時間記憶體趨勢、耗電或不同 Mac 的效能。

重新執行真模型測試：

~~~sh
ResourcesAI/Python/bin/python3 -I -B Tools/reranker/validate_runtime.py
swiftc -parse-as-library Sources/EggIMECore/RerankService.swift \
  Tools/reranker/ServiceValidation.swift -o /private/tmp/eggime-ai-validation
/private/tmp/eggime-ai-validation "$PWD/ResourcesAI" \
  "$PWD/Tools/reranker/swift-validation.json"
~~~

`Tests/EggIMECoreTests/RerankServiceTests.swift` 使用 Swift Testing，不依賴 XCTest；程序退出測試用獨立假 helper，不載入大模型。
