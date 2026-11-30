# 本機 AI 的來源與授權

本目錄保留 EggIME 本機候選評分模組所附第三方元件的原始授權文字。EggIME 的新 Python helper、Swift 通訊程式與安裝／驗證工具均在本工作區自行撰寫，沒有使用 Zing 程式碼、二進位或模型權重；本模組沒有另附字體或圖片素材。

| 元件 | 本次實裝來源 | 授權／公告 |
|---|---|---|
| Qwen2.5-0.5B MLX 4-bit 公開模型 | [mlx-community 固定 revision](https://huggingface.co/mlx-community/Qwen2.5-0.5B-4bit/tree/8b4323d7cf06a376179d6eb5358ed1c66902529a) | [Qwen2.5-Apache-2.0.txt](Qwen2.5-Apache-2.0.txt)；保留公開 model README |
| 原始 Qwen2.5-0.5B license | [Qwen 官方固定 revision](https://huggingface.co/Qwen/Qwen2.5-0.5B/blob/060db6499f32faf8b98477b0a26969ef7d8b9987/LICENSE) | Apache License 2.0 |
| CPython 3.12.13 | [python-build-standalone 20260623](https://github.com/astral-sh/python-build-standalone/releases/tag/20260623) | [CPython-License.txt](CPython-License.txt)；runtime 同時保留原始 LICENSE.txt |
| standalone Python 內建相依元件公告 | [該 release 對應的來源 commit](https://github.com/astral-sh/python-build-standalone/tree/7f93a7d443d97f08e3afc6e24a3c675e9994b6aa) | [Python-standalone](Python-standalone) 保留上游 license 集合及 python-licenses.rst，涵蓋 OpenSSL、SQLite、Tcl/Tk、libffi、zlib 等；該集合亦包含其他平台的選用元件 |
| MLX、mlx-metal 0.32.4 | [Apple MLX 原始碼](https://github.com/ml-explore/mlx)；官方 PyPI wheels | MIT 與 wheel 內公告；[dependencies/mlx](dependencies/mlx)、[dependencies/mlx-metal](dependencies/mlx-metal) |
| mlx-lm 0.32.2 | [Apple mlx-lm 原始碼](https://github.com/ml-explore/mlx-lm)；官方 PyPI wheel | MIT；[dependencies/mlx-lm](dependencies/mlx-lm) |
| Transformers、tokenizers、safetensors 等相依元件 | 官方 PyPI wheels；實裝版本及 project URLs 見 sources.json | [dependencies](dependencies) 保留各 wheel 提供的 license／notice，包括套件內嵌的第三方元件 |

[sources.json](sources.json) 與 `ResourcesAI/manifest.json` 記錄模型 commit、模型各檔 byte size／SHA-256、Python build 與公告來源 commit／hash、核心 wheel platform tags、每個已安裝套件版本及套件 metadata 的來源網址。metadata 未填 license 欄位者不代表無授權，應以各元件保留的原文為準。

目前主模型權重為公開 Apache-2.0 基礎模型的 MLX 格式轉換版，沒有自訓或微調。模型卡由上游提供並原樣保留。EggIME 修改的是自己的評分與程序管理程式。請在重新散布資源時一併保留本目錄與原始套件 metadata、license、notice。

主要 runtime 資源相容性：Apple silicon、macOS 26 以上（目前 MLX wheel 的最低平台），CPython 3.12。完整評分定義、通訊邊界與驗證界線見 [reranker 說明](../../Tools/reranker/README.md)。
