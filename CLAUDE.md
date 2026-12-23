# CLAUDE.md — DVR Viewer

給接手的 AI 工作階段：先讀 `docs/progress.md`（目前狀態與下一步），再讀 `docs/protocol-analysis.md`。

## 專案

原生 macOS（Apple Silicon）DVR 用戶端，直接連 TVT 系列 DVR/NVR。取代 SuperLive Plus。
驗收標準：不開 SuperLive Plus、不用 Docker，就能用自己的 App 看即時影像並回放 DVR 硬碟中的錄影。

## 多台 Mac 協作（開始任何工作前必做）

本專案**同時在多台 Mac 上開發與發佈**，其他 Mac 可能已經推了新 commit 或發了新版。每次開始工作、以及發佈前，都要先核對 GitHub 狀態：

1. `git fetch origin --tags && git status -sb`：本機落後就先 `git pull --ff-only`；本機有未推送或未提交的修改、或與 origin 分岔時，先問使用者，不要自行覆蓋或強制推送。
2. `gh release list --repo doghsiao412/mac-dvr-viewer --limit 3`：確認目前最新的版本號；新版本號與內部版本號（`BUILD_NUMBER`／appcast 的 `sparkle:version`）都必須大於線上的。
3. 發佈用 `tools/release.sh`，它會再自動核對一次（在 main、沒有落後 origin/main、tag 與 Release 尚未存在、內部版本號大於線上 appcast），不符就中斷。
4. 發佈後立刻 commit＋push，再 `gh release create`，縮短兩台同時發佈的空窗。
5. 改完程式也盡快 commit＋push，避免兩台改同一處造成衝突。

### 版本號（2026-12-22 起）

三個 App（Mac、iPhone／iPad、Apple TV）的版本號只寫在 `mac/Config/Version.xcconfig`，不要在 Xcode 或 pbxproj 裡改。

* **對外版本號**：前兩碼（2.1）是功能版本，Mac、iPhone／iPad 與 Apple TV 必須相同（腳本會檢查）；第三碼（2.1.1）是各自的小修正，不必相同。只有一邊有的新功能也算小修正。
* **小修正一律加第三碼**，不再用 `REPLACE=1` 換掉同一個版本。iPhone 版上架前維持原版本號、只加內部版本號；上架後才加第三碼。
* **出新功能版本**：先把兩個版本一起改掉並提交；iPhone 先送審並選「手動發佈」，通過後兩邊同一天推出。
* **內部版本號**：各平台共用一組，每次發佈 Mac 或上傳 TestFlight 由腳本自動加一，跳號沒關係。
* 上傳 TestFlight 用 `tools/testflight.sh`，Apple TV 版加 `tv`（會先提交並推送號碼再封存）。

每台要能發佈的 Mac 需要：鑰匙圈裡的 Sparkle 私鑰（帳號 `local.dvrviewer.app`）、Developer ID Application 憑證與私鑰（團隊 P97GT4S4XG；Release 用，換 Mac 要匯出 `.p12`，只有 `.cer` 不夠）、公證登入資訊（`xcrun notarytool store-credentials DVRViewer`，App 專用密碼由使用者自己在終端機輸入）、Apple Development 憑證（SHA-1 `9089551691FACD9CF14904C69F96F1D47723251C`，Debug 用）、本機的 `tools/private-patterns.txt`（不進 Git）。Sparkle 工具可用 Xcode 抓下的 `SourcePackages/artifacts/sparkle/Sparkle/bin`。

## 溝通

* 所有進度、文件、App UI 使用**繁體中文**。
* 不宣稱未經實體 DVR 驗證的功能已完成；Mock 成功與實體成功要分開寫在 `docs/test-results.md`。

## 安全規則（必須遵守）

* 絕不要求使用者在聊天中貼 DVR 密碼；用 `tools/dvr-credentials.sh`（Keychain，service `DVRViewer.dev`，account `<user>@<host>`）。
* 不讀取原始 pcap 內容到上下文；只讀 `tools/pcap_analyze.py` 產生的遮蔽報告（`captures/*.report.md`）。
* `captures/`、pcap、影像、截圖永不提交 Git。
* 不掃描網段、不暴力破解、不修改 DVR 設定、不刪錄影、不解密或注入 SuperLive Plus。
* sudo / 安裝需要管理員權限的軟體 / 改系統設定 → 先說明並取得同意（`tcpdump` 由使用者自己 sudo 執行）。

## 技術方向

* Swift 6、SwiftUI（+AppKit）、Network.framework、VideoToolbox、AVFoundation、Swift Concurrency、Keychain。
* 不用 Electron；不載入 Linux `.so`；Linux VM 跑原廠 SDK 只是最後手段（見 `docs/compatibility.md`）。
* **通訊協定**：NVMS-9000 Web API — HTTP XML（`POST /<指令>`）＋ WebSocket（`/requestWebsocketConnection`），使用 DVR 網頁 Port。較舊韌體（2020 前，無 `js/lib/websocket.cmd.js`）的影像改走 **TVT 私有協定（SERVICE Port 6036）**，由 `DVRConnection` 自動選擇。細節見 `docs/protocol-analysis.md` §0、§0.4。RTSP/ONVIF 外網不可用。
* 協定原始依據是 DVR 網頁前端 JS（`http://DVR:port/js/lib/websocket.cmd.js` 等），有疑問時重新讀取，不要猜。
* 模組分離見 `docs/architecture.md`；協定與媒體核心放在 Swift Package `mac/Packages/DVRKit`。

## 參考資料

* 2BAD/tvt（MIT）：`git clone --depth 1 https://github.com/2BAD/tvt` 到 scratchpad；重點 `proto/*.lua`、`docs/vendor/include/DVR_NET_SDK.h`、`source/lib/sdk.ts`。不要把 vendor 檔案複製進本 repo。
* SuperLive Plus：`/Applications/SuperLivePlus.app/Wrapper/SuperLivePlus.app/SuperLivePlus`（只用 `strings` 讀取）。

## 常用指令

```bash
cd mac/Packages/DVRKit && swift build && swift test
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <user> survey   # 在 repo 根目錄執行，輸出到 captures/
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <user> export <頻道> "yyyy-MM-dd HH:mm:ss" <秒數>   # 下載 MP4 並驗證
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <user> chcheck <yyyy-MM-dd>   # 逐頻道驗證回放頻道
SPARKLE_BIN=<Sparkle 發行包>/bin tools/release.sh <版本>   # 發佈 Mac 版：編譯→公證→DMG→Sparkle 簽章→appcast 項目（內部版本號自動加一）
tools/testflight.sh [phone|tv]   # 上傳 iPhone／iPad 版（預設）或 Apple TV 版到 TestFlight（內部版本號自動加一）
SKIP_NOTARIZE=1 tools/package-mac.sh <輸出.dmg>   # 只測試打包與簽章（不公證、不發佈）；拿掉 SKIP_NOTARIZE 則含公證
python3 -I tools/tests/test_pcap_analyze.py
python3 -I tools/pcap_analyze.py captures/<f>.pcap --dvr <IP> --user <帳號>
python3 -I tools/dvr_probe.py <IP> --user <帳號>
```
