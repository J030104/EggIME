# macOS 注音符號比對

`MacSymbolOracle.m` 是獨立開發工具，直接向本機 macOS CoreChineseEngine 查詢 `{ } | : "` 的預設輸出、候選順序、選後重新查詢及連續雙引號。它不切換系統輸入來源、不讀個人文字，也不包含於 EggIME 的執行程式。使用了系統私有介面，日後 macOS 更新可能需要調整。

```sh
clang -fobjc-arc -framework Foundation Tools/verification/MacSymbolOracle.m -o /private/tmp/eggime-mac-symbol-oracle
/private/tmp/eggime-mac-symbol-oracle > /private/tmp/mac-symbol-observed.json
```

固定的 macOS 26.6.2（25G83）實測結果保存在 `Verification/mac-symbol-fixtures.json`，回歸測試不依賴私有介面。新系統結果應先比對及審查，再更新 fixture。這項工具驗證原生引擎，並未驗證系統注音的 UI。

`NumberSymbolOracle.m` 同樣查詢 Shift 數字列及 `- _ = +`：

```sh
clang -fobjc-arc -framework Foundation Tools/verification/NumberSymbolOracle.m -o /private/tmp/eggime-number-symbol-oracle
/private/tmp/eggime-number-symbol-oracle > /private/tmp/mac-number-symbol-observed.json
```

實測 fixture 為 `Verification/mac-number-symbol-fixtures.json`。`addNonZhuyinInput("-")` 代表明確符號意圖，不代表一般減號鍵的注音路由；數字輔助結果也不能代替實體注音按鍵驗證。`——` 的選後查詢同時記錄整段與游標前末字，候選替換只作用於末字。
