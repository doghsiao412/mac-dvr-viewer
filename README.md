# DVR Viewer

Apple Silicon 原生 macOS App（另有測試中的 iPhone 版），直接連線既有的 TVT（及 OEM）DVR／NVR，提供即時影像、聲音、歷史錄影回放與下載，取代 SuperLive Plus 的日常使用。

```
Mac／iPhone SwiftUI App ─▶ 原生網路層（Network.framework）─▶ DVR／NVR
```

## 下載

[GitHub Releases](https://github.com/doghsiao412/mac-dvr-viewer/releases) 下載最新的 `DVR-Viewer-x.y.dmg`，打開後把 **DVR Viewer.app** 拖到「應用程式」。

* 需求：Apple Silicon Mac、**macOS 26** 以上（0.2 為最後支援 macOS 15 的版本）
* 內建自動更新：開啟 App 時自動檢查，也可從選單「DVR Viewer → 檢查更新…」，設定頁可關閉自動檢查（0.1 沒有自動更新，請手動下載新版一次）
* 從 1.8.1 起以 Apple Developer ID 簽章並通過 Apple 公證，可直接開啟。1.8 以前的版本未經公證，第一次開啟若出現「無法驗證開發者」：在 App 上按右鍵 →「打開」，或到「系統設定 → 隱私權與安全性」按「強制打開」
* ⚠️ 這類 DVR 以未加密方式傳送登入資訊，經網際網路連線時建議使用 VPN

**iPhone 版（測試中）**：[1.8 的 Release](https://github.com/doghsiao412/mac-dvr-viewer/releases/tag/v1.8) 附有 `DVR-Viewer-iPhone-1.8-unsigned.ipa`（未簽章；1.8.1 起的 Release 只有 Mac 版），需要自己用 [Sideloadly](https://sideloadly.io) 等工具以自己的 Apple ID 簽名安裝；免費 Apple ID 簽的 App 約 7 天要重新簽一次。需求 iOS 26 以上。iPhone 版沒有自動更新、也不能搜尋區網中的 DVR。

各版本更新內容見 [RELEASE_NOTES.md](RELEASE_NOTES.md)。

## 功能

* **設備管理**：多台 DVR、搜尋區網中的 DVR、可用 iCloud 在 Mac、iPhone、iPad 與 Apple TV 之間同步 DVR 清單、自訂畫面、書籤與密碼、密碼存 macOS 鑰匙圈、自動連線與重連、頻道自訂名稱與排序、側邊欄可收合
* **即時影像**：DVR 畫面（一鍵切換整台 DVR，可分頁）與自訂畫面、自動或 1／4／9／16 分割（預設高畫質；超過 DVR 網頁連線上限時自動改走私有協定）、自動略過沒接攝影機的空頻道、拖放頻道、雙擊放大、數位縮放、截圖、雲台控制、獨立攝影機視窗（可置頂）、聲音（同時一格出聲）
* **錄影回放**：時間以 DVR 的時區為準、最多 6 支攝影機同步回放（依數量自動排列）、拖曳式時間軸（可縮放到 1 分鐘）、直接輸入時間（到秒）、移動偵測事件清單、書籤、暫停、0.5–16 倍速、逐格、±10 秒、聲音
* **錄影下載**：可一次選多支攝影機，指定時段（或在時間軸標記範圍，精確到秒）存成 MP4（錄影原始畫質、影像不轉碼、聲音轉 AAC），自動略過無錄影空檔，預設存到「下載項目」，完成時發送 macOS 通知
* **傳輸方式自動選擇**：新韌體走網頁 WebSocket（DVR 限制約 6 條，多出的即時畫面改走私有協定）；舊韌體（約 2020 年前）走 TVT 私有協定（Port 6036）
* **錄影逐字稿**：把錄影中的對話轉成文字，可點句跳轉、搜尋、Apple Intelligence 潤飾與摘要（本機處理）
* **全螢幕隱藏介面**：只留影像（⇧⌘F，Esc 離開）
* VideoToolbox 硬體解碼、Liquid Glass 介面

已實測：TVT TD-2716NE-HC（韌體 1.3.8）、TD-2716TE-HC（韌體 1.3.6）、TD-3104B1H-4P（韌體 1.4.4，加密影像）。

## 使用教學

### 1. 加入 DVR

1. 按左上角的 **＋**（或選單「檔案 → 加入 DVR…」，⌘N）。
   * Mac 和 DVR 在同一個區網時，可以先按 **「搜尋區網中的 DVR」**，點一下找到的設備就會帶入 IP 與 Port（只送出詢問封包，不逐一掃描 IP）。從外網連線請手動輸入。
2. 填入：
   * **名稱**：自己好認的名字，例如「公司 DVR」
   * **IP 或主機名稱**：例如 `192.168.1.100` 或 `mydvr.ddns.net`
   * **Port（網頁連接埠）**：平常用瀏覽器連 DVR 網頁的那個 Port
   * **影像服務 Port**：保持 6036 即可，連線成功後會自動帶入 DVR 自己設定的 Port（DVR「網路 → 連接埠」中的伺服器 Port）。只有路由器把它轉發成不同號碼時才需要手動填外部 Port（較舊韌體的 DVR，或同時看超過 6 路即時影像時會用到）
   * **帳號、密碼**：DVR 的登入帳號。密碼只存在這台 Mac 的鑰匙圈
3. 按「登入」，連線成功後左側會列出所有頻道。

> macOS 詢問鑰匙圈權限時，請按 **「永遠允許」**。1.7 起 App 使用固定憑證簽章，之後更新不會再問（從 1.6.11 以前的版本更新上來時會最後問一次）。

### 2. 即時影像

* **整台 DVR**：點左上角的畫面選單，選一台 DVR，就會依序顯示它的所有頻道。用右上角的分割按鈕切換 1／4／9／16 分割（⌘1–⌘4），或選「自動」（⌘5）依攝影機數量與視窗大小排列，把畫面放到最大；頻道比格子多時，下方會出現換頁按鈕（⌘[／⌘]）。
* **自訂畫面**：想把不同 DVR 的攝影機排在一起時，在畫面選單選「新增自訂畫面…」。之後點一下格子選取，再點左側的頻道放進去，或直接把頻道拖到格子裡；要換位置時，在格子上按右鍵選「調整位置」，格子晃動後按住拖到另一格，兩格就會對調，拖到空格則是移過去，按「完成」或 Esc 結束；選取格子後按 Delete 可以清空。iPhone／iPad 是長按一格選「調整順序」再拖曳（2.1 起，測試中）。自訂畫面可在同一個選單重新命名或移除。
* **放大**：雙擊任一格（或在左側雙擊頻道名稱）放大，按左上角的返回按鈕（或再雙擊）回到分割畫面。
* **畫質**：即時影像預設一律用高畫質（主串流）。網路較慢、分割畫面會卡時，到「設定 → 進階功能」開啟「分割畫面使用流暢的子串流」。
* **空頻道**：沒接攝影機的頻道會自動認出，DVR 畫面不排進去，側邊欄以灰色標「無影像」；接上攝影機後會自動恢復。
* **雲台控制**：放大或單一畫面時，滑鼠移到畫面上，右上角會出現十字鍵按鈕。打開面板後按住方向、變焦、對焦（近／遠）鍵即可控制，放開就停；下方滑桿調速度（烏龜慢、兔子快），DVR 有設定預置點時會出現預置點選單。只能變焦的電動鏡頭，方向鍵不會有作用。
* **右鍵選單**：聲音、截圖、雲台、在新視窗開啟（可置頂）、回放此頻道錄影等。
* **鍵盤**：分割畫面用方向鍵切換選取的格子，⌘↩ 放大；「畫面」選單可對選取的格子開關聲音（⌥⌘A）、截圖（⌥⌘S）。側邊欄可用方向鍵選頻道、Return 開啟。
* **放大看細節**：游標移到畫面上，滾輪往上放大、往下縮小（最多 8 倍），以游標的位置為中心；觸控板用雙指捏合或上下滑。放大後按住拖曳可以移動畫面，按左上角的倍率還原。即時影像、錄影回放和獨立攝影機視窗都一樣，分割畫面時每一格各自縮放。
* **截圖位置**：預設存到「圖片／DVR Viewer」，可在設定的「截圖」按「選擇…」改成其他資料夾。
* **頻道改名**：在左側頻道名稱按右鍵 →「重新命名…」；名稱只存在 App，不會修改 DVR。
* **DVR 排序**：畫面選單最下方「編輯 DVR 順序…」。
* **全螢幕隱藏介面**：按工具列右上的全螢幕按鈕或 ⇧⌘F，只留影像；回放時移動滑鼠才顯示時間軸。按 Esc 離開。
* **開啟時的畫面**：預設回到上次看的畫面，聲音一律從靜音開始；不想保留可在設定關閉「開啟時回到上次使用的畫面」。

### 3. 錄影回放

1. 切到上方的 **「錄影回放」**，會直接回放正在看的那支攝影機；即時影像是多分割時，播第 1 格那支。切回即時影像時，也會帶到剛才回放的那支。
2. 上方選日期（或按「今天」）；拖曳下方時間軸選時間，捏合或滾輪縮放時間軸（往上放大）。要跳到確切的時間，按 ⌘J（或打開日期），輸入到秒，例如 `14:05:30` 或 `12/25 14:05:30`。日期與時間都以 DVR 的時區為準，和錄影畫面上的時間一致；這台 Mac 的時區不同時，畫面右上角會標示。
3. 下方控制列：播放／暫停（空白鍵）、±10 秒、逐格（.）、0.5–16 倍速、聲音。
4. **多支同步回放**：按右上角的 **「選擇攝影機」**（⌘5），勾選要一起看的攝影機，最多 6 支，數字是排列的順序；畫面依數量自動排列。也可以點左側頻道（或拖到畫面上）直接加進來，不要的按右鍵選「從畫面移除」。雙擊一格只放大那支，再雙擊或按左上角的返回按鈕回到全部畫面；要互換位置時，按右鍵選「調整位置」再拖曳。所有畫面會同步播放同一個時間，時間軸、暫停、倍速一起控制；聲音、截圖、下載以選取的格子為準。
5. **事件清單**：按控制列的 **「事件」**（E），列出當天的移動偵測等事件，可依類型、攝影機篩選，點一下就跳到該時間播放。事件來自 DVR 的移動偵測錄影；若 DVR 設定為全天排程錄影，清單會是空的（改成「移動偵測錄影」，或使用有「日誌」權限的帳號即可列出）。

### 書籤

1. 回放時按 **B**（或控制列的 **「書籤」→「加入書籤」**），記下這支攝影機的這個時間，可以加備註。
2. 按 **「書籤」**（⌥⌘B）列出所有 DVR 的書籤，點一下就跳到那支攝影機的那個時間；時間軸上也有標示。

書籤只記時間，不會保存錄影；DVR 把舊錄影覆寫後就看不到了，重要的片段請下載。開啟 iCloud 同步時，書籤也會同步到其他裝置（每台都要更新到 2.2）。

### 錄影逐字稿

1. 在錄影回放選一支有麥克風的攝影機，按控制列的 **「逐字稿」**（T），右側會打開面板。
2. 範圍：若已在時間軸標記（I／O 或 Shift＋拖曳）就用標記的範圍，否則選「目前時間往前 1／5／10／30 分鐘」（一次最多 60 分鐘）。
3. 按「開始轉錄」。完成後點一下句子即可跳到該時間播放，可搜尋關鍵字、按「用 Apple Intelligence 潤飾（參考）」修正錯字與標點（可切換原始辨識／潤飾後對照）、按「用 Apple Intelligence 摘要」，或從「⋯」存成文字檔。

此為Mac語音轉錄及本地Apple Intelligence潤飾或摘要，會受到原始語音品質影響，內容需謹慎核對。需 macOS 26（支援國語），全部在本機處理、不會上傳；潤飾與摘要需開啟 Apple Intelligence。

### 4. 下載錄影

在錄影回放按右下角的 **「下載」**（⌘D），選擇時間範圍與攝影機（可勾選多支，或「全選」），按「開始下載」。檔案存成 MP4，預設放在「下載項目」，完成時會跳出 macOS 通知，點通知可在 Finder 中顯示。

**用時間軸標記範圍**：播放到想要的開頭按 **I**、到結尾按 **O**（或用控制列的「標記」選單），也可以按住 **Shift** 在時間軸上拖曳。標記的範圍會以黃色顯示，左下角顯示起訖時間；這時按「下載」會自動帶入這段範圍，精確到秒。

### 5. iCloud 同步（Mac、iPhone、iPad 與 Apple TV，2.0 起）

1. 每台裝置都登入同一個 Apple 帳號，並在「設定／系統設定 → 你的名字 → iCloud → 密碼」開啟 iCloud 鑰匙圈（密碼才會一起同步）。
2. 在每台裝置的 DVR Viewer 設定中開啟「iCloud 同步」。

平常會自動同步。想馬上送出或檢查時，按設定裡的「立即同步」；其他裝置通常幾分鐘內收到，實際時間由 iCloud 決定。

會同步 DVR 清單（名稱、位址、Port、帳號）、頻道名稱與順序、DVR 順序、密碼、自訂畫面與書籤。**移除 DVR、自訂畫面或書籤也會同步到其他裝置。** 自訂畫面從 2.1 起、書籤從 2.2 起才會經 iCloud 同步，每台裝置都要更新。

自行編譯的 Mac 版沒有 iCloud 權限，這個開關會停用。

舊版「用資料夾在多台 Mac 之間同步」（iCloud 雲碟、Google 雲端硬碟、Dropbox）已移除，請改用 iCloud 同步。更新後這台 Mac 的 DVR 與自訂畫面都會保留，雲端硬碟裡的 `DVR Viewer 設定.json` 可以自行刪除。

### 6. 更新

App 開啟時與每天會在背景檢查新版。有新版時，側邊欄左下角會出現「有新版本」提示，點一下即可查看更新內容，選擇安裝、稍後提醒或略過此版本。也可以從選單「DVR Viewer → 檢查更新…」手動檢查；設定頁可關閉自動檢查。

## 開發

用 Xcode 開啟 `mac/DVRViewer.xcodeproj` 按 ⌘R，或：

```bash
xcodebuild -project mac/DVRViewer.xcodeproj -scheme DVRViewer -derivedDataPath mac/build/DerivedData build
open "mac/build/DerivedData/Build/Products/Debug/DVR Viewer.app"
```

協定與媒體核心在 Swift Package `mac/Packages/DVRKit`，附命令列驗證工具 `dvrcli`：

```bash
cd mac/Packages/DVRKit && swift build && swift test
# 在專案根目錄執行（密碼從 Keychain 讀取，見 tools/dvr-credentials.sh）：
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <帳號> survey
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <帳號> playertest playback 1 "2026-10-29 12:00:00"
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <帳號> export 1 "2026-10-29 12:00:00" 120   # 下載 MP4 並驗證
mac/Packages/DVRKit/.build/debug/dvrcli <host> <port> <帳號> audiotest live 1
```

沒有專案簽章憑證時，編譯請加上 `CODE_SIGN_IDENTITY=-`（改用臨時簽章）；編譯 Release 時還要加 `ENABLE_HARDENED_RUNTIME=NO`，否則 App 會因為無法載入 Sparkle 而一開啟就結束。

發佈新版本：`SPARKLE_BIN=<Sparkle>/bin tools/release.sh <版本>`（內部版本號自動加一；版本號規則見 `CLAUDE.md`）（編譯 → 公證 → DMG → Sparkle 簽章 → appcast；需要 Developer ID 憑證與公證登入資訊，見 `tools/package-mac.sh` 開頭）。本專案在多台 Mac 開發，release.sh 會先核對 GitHub（在 main、沒有落後、版本未發佈過、內部版本號大於線上 appcast），不符合就中斷。

| 文件 | 內容 |
|---|---|
| [RELEASE_NOTES.md](RELEASE_NOTES.md) | 各版本更新內容 |
| [docs/protocol-analysis.md](docs/protocol-analysis.md) | TVT 協定研究與封包證據（NVMS-9000 Web API、WebSocket、私有協定、聲音） |
| [docs/architecture.md](docs/architecture.md) | App 架構與模組 |
| [docs/progress.md](docs/progress.md) | 進度、待辦、技術決策 |
| [docs/test-results.md](docs/test-results.md) | 測試紀錄（Mock 與實體 DVR 分開標示） |
| [docs/compatibility.md](docs/compatibility.md) | 環境報告與可行性 |
| [docs/capture-guide.md](docs/capture-guide.md) | 封包分析操作步驟 |
| [docs/privacy/](docs/privacy/index.md) | iPhone 版隱私權政策（[網頁](https://doghsiao412.github.io/mac-dvr-viewer/privacy/)） |

封包分析工具（`tools/`）：`slp-watch.sh`、`capture.sh`、`pcap_analyze.py`、`dvr_probe.py`、`re/tvt_frames.py`。密碼只存在 macOS 鑰匙圈；封包、截圖與影像只留在本機 `captures/`，不會進 Git。

## 致謝

本專案參考或使用了以下專案與資料，感謝作者們的貢獻：

* **[Sparkle](https://github.com/sparkle-project/Sparkle)**（MIT 授權）— App 內建的自動更新框架，以及簽章用的 `generate_keys`、`sign_update` 工具。
* **[2BAD/tvt](https://github.com/2BAD/tvt)**（MIT 授權）— TVT 裝置 SDK 的 TypeScript 包裝。它的 Wireshark 協定解析器（`proto/*.lua`）、原廠 C 標頭與文件，是理解 TVT 私有協定框架（`"1111"`／`head` 封包、登入結構、命令碼、回放控制碼、錄影檔結構）的重要起點。本專案沒有複製其程式碼或原廠檔案，僅作為研究參考。
* **TVT（同為科技）NVMS-9000 網頁用戶端** — DVR 內建網頁的前端程式，是本專案 HTTP XML API 與 WebSocket 影像協定的主要依據（只讀取設備公開提供的網頁檔案，未納入本 repo）。
* **SuperLive Plus**（TVT 官方 App）— 用於比對實際的網路通訊行為（只分析自己設備的網路封包與 App 的公開字串，未解密、修改或重新散布）。
* Apple 平台框架：SwiftUI、Network.framework、VideoToolbox、AVFoundation、Security（Keychain）。

TVT、SuperLive、NVMS 為其各自所有者的商標。本專案為個人開發的非官方用戶端，與 TVT 無任何關聯，亦未獲其認可。
