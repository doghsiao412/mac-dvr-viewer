# 進度

## 目前狀態（2026-10-31，v0.8）

**原生直連可行，已在實體 DVR 驗證**：Swift 程式（不經 SuperLive Plus、不用 Docker）已能登入外網 DVR、
讀設備資訊與頻道、取即時 H.265 影像、查詢錄影、取得歷史錄影串流，並以 VideoToolbox 硬體解碼成畫面。**macOS App（DVR Viewer）已在實體 DVR 上由使用者確認即時畫面與錄影回放正常 → 專案最終驗收標準已達成**（不開 SuperLive Plus、不用 Docker）。錄影下載（MP4，不轉碼）已在兩台實體 DVR 驗證。

協定細節見 `docs/protocol-analysis.md` §0；測試證據見 `docs/test-results.md`。

## 下一版待辦

* **iPhone／iPad 進回放只播一支（2026-12-29，使用者要求，和 Mac 2.3.1 一致；✅ 模擬器＋模擬 DVR；⏳ 實機未測；2.3 build 102 已上傳 TestFlight，未上架）**：在「所有畫面」或自訂畫面按「錄影回放」，播目前那一頁第 1 格那支；看別支就左右滑，要同時看多支再按控制列的分割圖示加入。離開回放再進來也是一支。
  * 原因（使用者）：需要同時回放多支的是少數，預設播多支反而很難選單支。
  * 拿掉 `PhoneRoute.playbackGroup` 與「先顯示前 6 支」的提示，因為不再一次帶多支進來。
* **修正：背景下載途中移除，系統卻顯示下載完成（2026-12-29，使用者在實機回報；build 100、101 有這個問題；✅ 模擬器用除錯器確認 App 回報的結果；⏳ 鎖定畫面實際顯示的樣子只能在實機看；2.3 build 102 已上傳 TestFlight，未上架）**：原本只看「有沒有失敗的項目」，移除後清單是空的，就回報成功並把進度補滿。
  * 現在移除到一段都不剩時，馬上以「沒有成功」結束，標題改成「已取消下載」；這一輪還有下載完成的才算完成。移除後系統才剛好接手時也一樣。
  * SDK 沒有讓執行中的背景工作安靜消失的方法，只能回報成功或沒有成功，鎖定畫面可能仍會短暫顯示結束的狀態。
* **iPhone／iPad 切到背景時繼續下載（2026-12-29，使用者要求；✅ 模擬器＋模擬 DVR 只確認退回行為與 App 端的處理；⏳ 由系統接手的部分只能在實機驗證，還沒測；2.3 build 100 已上傳 TestFlight，未上架）**：
  * 用 iOS 26 的 `BGContinuedProcessingTask`（`ContinuedDownload.swift`）：按「開始下載」或「重新下載」時向系統申請，整個下載佇列共用一個，系統在鎖定畫面與動態島顯示進度與停止按鈕。系統規定要由使用者的操作觸發，所以回到前景自動重下時不會申請。
  * 系統沒有接手（模擬器、關閉「背景 App 重新整理」、系統忙碌、重新簽名改了 Bundle ID）時和以前一樣：約 30 秒後停下，回到前景從頭重下。「下載項目」的說明文字會依有沒有接手而不同。
  * 在鎖定畫面按停止、或系統收回背景時間：標成「背景下載已停止」，由使用者按「重新下載」（App 分不出是哪一種，自動重來會讓停止沒有作用）。從 App 切換器滑掉 App 會中斷，下次打開標成「App 已關閉，下載中斷」。
  * 在背景完成的影片如果做不出縮圖，回到前景時補做。
  * `Phone-Info.plist` 加 `BGTaskSchedulerPermittedIdentifiers`；Apple TV 改用自己的 `TV-Info.plist`（原本共用）。
  * 實機要測：切到其他 App 與鎖定超過 1 分鐘、多段排隊接續、鎖定畫面的進度與停止、行動網路、完成後的縮圖。確認後上架時一併更新技術支援頁。
* **修正：回放播放中「下載錄影」的「長度」「畫質」選單點了沒反應（原本就有，2026-12-29；✅ 模擬器＋模擬 DVR；2.3 build 100 已上傳 TestFlight，未上架）**：兩個都改成點進去選一項的清單（`.navigationLink`），不用浮動選單。試過把視窗獨立成 `Equatable`，浮動選單仍會一陣一陣失效，沒有採用；確切原因沒有查到底。
* **修正：事件清單的「類型」、書籤清單的「攝影機」篩選也有同樣問題（原本就有，2026-12-29，使用者要求；✅ iPhone／iPad 模擬器＋模擬 DVR；⏳ 實機未測；2.3 build 101 已上傳 TestFlight，未上架）**：右上角的篩選按鈕改成清單上方的分段按鈕，點一下就切換。
  * 回放播放中，從回放畫面彈出的視窗裡**不要放浮動選單**（`Menu`、選單樣式的 `Picker`），`Equatable` 也擋不住。主畫面上的「速度」與「書籤」按鈕選單測過正常，沒有改。
  * 用模擬器測點選時先看系統負載：模擬器剛開機那幾分鐘負載可到 100 以上，點擊本身就會漏，會誤判。
* **Mac 2.3.1（build 99，已發佈）：回放一律自動分割、用視窗選擇攝影機（2026-12-29，使用者要求；✅ 測試版＋模擬 DVR；⏳ 實體 DVR 未測）**：
  * 拿掉回放的 1 分割與 4 分割，只留自動分割（最多 6 支）。即時影像的分割選單不變。
  * 工具列右上角的「選擇攝影機」（⌘5）打開清單（`PlaybackCamerasSheet`，做法和 iPhone 版相同）：依 DVR 分組、數字是排列順序、選滿 6 支後其他不能點。套用時留著的那幾支移到新位置、繼續播。
  * **進回放只播一支**（使用者指定）：按「錄影回放」播正在看的那支，即時影像是多分割就播第 1 格那支（不是選取的那格），不帶回上次一起看的那幾支。右鍵「回放錄影」播指定的那支。
  * 沒有 1 分割後，改用雙擊放大一支（`AppStore.playbackEnlarged`），其他支在背後繼續同步播放；在左側雙擊頻道也一樣。「畫面比例」移到每一格的右鍵選單。
  * 從 2.3 更新：打開 App 直接停在回放時，接著顯示上次 1 或 4 分割的那幾支，之後刪掉舊設定（`restorePlayback`）。
  * 回放時 ⌘1–⌘4 停用（以前會改到看不見的即時影像分割數）。
* **2.3（2026-12-29，使用者要求三個平台都用 2.3）**：Mac 2.3 build 96 已發佈；iPhone／iPad 2.3 build 97、Apple TV 2.3 build 98 已上傳 TestFlight，未上架。內容是下面兩項；Apple TV 沒有新功能，只有共用的回放程式更新。
  * App Store 審查中的 iOS 2.1（87）、tvOS 2.1（88）沒有更動。iOS 2.1 有 7 支攝影機「自動」分割會當掉的問題（見下面），建議通過後先不要按「發佈」，直接改送 2.3。
  * 送審 2.3 前：「Apple TV 隱私權政策」全文要加上書籤；商店描述可加書籤、多畫面回放。
* **自動分割（Mac）、選時間跳轉、回放最多 6 支（2026-12-29，使用者要求；✅ 測試版／模擬器＋模擬 DVR；實體 DVR 只用 dvrcli 測過 6 路同時回放；已隨 2.3 推出）**：
  * **Mac 自動分割**：即時與回放的分割選單多了「自動」（⌘5），和 iPhone／iPad 一樣依視窗大小排列、把畫面放到最大（排列程式搬到 DVRKit 的 `AutoGrid`，兩邊共用）。即時一頁最多 16 支；自訂畫面加一支就自動重排，移除後其他格補上。回放最多 6 支，因為 WebSocket 約 6 條連線、回放沒有私有協定備援。「自動」這個選擇只存在這台 Mac，不經 iCloud 同步。
  * **Mac 回放加入／移除攝影機時，其他格繼續播**，不再全部重新載入（`MultiPlaybackController.update`）。
  * **Mac 選時間**：月曆下面多一個輸入欄（⌘J），可打 `14:05:30`、`140530`、`12/25 14:05:30`、`下午2:05:30` 等（`TypedTime`）。
  * **iPhone／iPad 選時間**：原本也做成打字，使用者改要「像設定 iPhone 計時器那樣」：時、分、秒三欄滾輪（`TimeWheels`，用系統的 `UIPickerView`）。按播放時間直接打開，或從月曆按「選時間」；滾輪上面可換日期。時間按鈕的大小與日期按鈕相同（使用者要求）。滾輪每欄重複 5 圈、停下就移回中間；重複 100 圈時旁白會讀不到畫面。
  * 選的時間沒有錄影：播最接近的一段並說明從幾點開始。還沒到的時間不能按「前往」。
  * Apple TV 沒有做：遙控器打字和轉三欄滾輪都不方便，維持用時間軸。
  * 一併修正（Mac）：回放 4 分割按右鍵時選單偶爾被重建（格子獨立成 `Equatable` 的 `PlaybackTile`）；「播放」選單的快捷鍵要先打開過選單才有作用（⌘D 等）。
* **iPhone／iPad 多畫面同時回放（2026-12-29，使用者要求；✅ 模擬器＋模擬 DVR；⏳ 實體 DVR、實機、流量與耗電未測；2.3 build 97 已上傳 TestFlight）**：最多 6 支在同一個畫面裡分割、共用一條時間軸。背景與分階段見 `docs/ios-multi-playback.md`。
  * 進入：在「所有畫面」或自訂畫面按工具列的「錄影回放」，那一頁的攝影機一起帶進來；超過 6 支先顯示前 6 支並說明（**之後改成只播第 1 格那支**，見最上面）。回放中按控制列的分割圖示可加入、移除（其他格不中斷），也可長按格子移除。
  * 點一格＝選取（藍框），點兩下＝放大，放大後左右滑換下一支，左上「分割」回到分割畫面。聲音、書籤、標示段落、下載、事件清單、語音選時段都跟著選取的那格。
  * 時間軸是所有格子錄影範圍的合併；放大一支時只畫那一支。某格沒有錄影就顯示「這個時間沒有錄影」，其他格照播；全部都沒有錄影的空檔自動跳過。
  * 排列：直放時格子在上、控制列在下（前面的可能整列寬）；橫放、iPad、展開的 Duo 用 `AutoGrid`。
  * 程式：`SplitPlayback.swift`（格子、狀態、選攝影機的清單）、`MultiPlaybackController`（與 Mac 共用）、`PlaybackClock`。
  * **修正當機（舊版就有）**：iPhone／iPad 即時畫面選「自動」分割時，**7 支攝影機一打開就當掉**（iPhone 17 直放與橫放）；大螢幕或全畫面的 iPhone 9 支、小螢幕 iPhone 5 支、iPad 11、13、14 支等也會。原因是 `ChannelGridView` 大小混排時沒有空格，每頁格數卻還是用欄×列去補，超出 `frames` 的範圍。**審查中的 iOS 2.1（87）與 TestFlight 2.2（95）都有這個問題**，2.3（97）已修好；避開的方法是分割選固定格數。Mac、Apple TV 沒有這個寫法。
  * 修正：播放中點倍速選單沒有反應（選單獨立成 `Equatable` 的 `SpeedMenu`），下載影片的播放畫面一起改。
* **2.2：錄影書籤（2026-12-28，使用者要求；Mac、iPhone／iPad、Apple TV；Mac 2.2 build 94 已發佈；iPhone／iPad 2.2 build 95（build 92 加上「書籤」分頁）、Apple TV 2.2 build 93 已上傳 TestFlight，未上架；✅ Mac 版由使用者用測試版確認正常（只含 Mac、還沒有同步的那一版）；✅ 三平台測試版／模擬器＋模擬 DVR；✅ 使用者更新 Mac 與 iPhone 後回報書籤經真實 iCloud 同步正常；⏳ iPad、Apple TV 實機未測）**：回放時記下「哪支攝影機、哪個時間」，可加備註（100 字內），最多 500 筆。書籤只記時間，不保存錄影；DVR 覆寫後點書籤會提示「DVR 上已經沒有這個書籤的錄影」。
  * **Mac**：按 B、控制列「書籤」或選單「播放」加入；清單（⌥⌘B）可只看目前攝影機。4 分割時優先放進空格，沒有空格才換掉選取的格子。刪除後可復原。
  * **iPhone／iPad**：播放控制列的書籤按鈕。一般 iPhone 與摺疊的 Duo 是小選單（加入書籤、書籤清單）；**iPad 與展開的 Duo 像 Mac 一樣在按鈕旁彈出面板**（使用者要求），點書籤後面板留著。接鍵盤可按 B。
  * **iPhone／iPad 底部的「書籤」分頁**（使用者要求；2.2 build 95 起，已上傳 TestFlight；✅ 使用者在 iPhone 更新後回報正常；⏳ iPad 實機未測）：攝影機、書籤、下載項目三頁。不用先打開回放就能看書籤，點一下直接播放那個時間，返回回到清單；左滑或長按可改備註、刪除。有自己的導覽狀態，不影響「攝影機」分頁。回放裡的書籤清單照舊。
  * **Apple TV**：回看畫面的書籤按鈕。可加入、跳轉、按住刪除；不能輸入備註，只顯示其他裝置寫的。按鈕列放不下，聲音按鈕改成只有圖示（整列超過安全範圍 1760 pt 會把整個畫面擠歪）。
  * 共通：列出所有 DVR、所有日期，新的在上面，依 DVR 當地日期分組；跨日期、跨 DVR 都能跳。時間軸有標示，點（或停）在標示附近會跳到書籤的時間。同一支攝影機 1 秒內不重複加。
  * **iCloud 同步**：與 DVR 清單共用同一個開關，不必另外設定。鍵值儲存分成 16 組（`marks.<0-f>`），逐筆合併，後改的為準；刪除記錄保留 180 天。每台裝置都要更新到 2.2。舊版看不懂這些鍵，會忽略，不影響原本的同步。
  * 自己移除 DVR 時，它的書籤一起刪除；其他裝置同步過來的移除只是不顯示，加回來又會出現。重複的 DVR 併成一台時，書籤改指向保留的那台。
  * 程式：`Shared/Bookmark.swift`（存放與顯示，三平台共用）、`BookmarkListView`（Mac）、`BookmarksSheet`（iPhone／iPad）、`BookmarkPanel`（Apple TV）。**回放畫面播放中每秒重算好幾次，選單與清單要獨立成 `Equatable` 的 View**，否則點了沒反應。
  * 一併修正（Mac 回放）：視窗縮到最小時右側按鈕超出面板（收起時間軸縮放按鈕，滾輪、捏合、⌘＋／⌘－ 仍可用）；提示訊息蓋住時間軸；選到沒有錄影的日期時留著上一個畫面，改成黑底（1 分割）。
  * 送審 2.2 前：App Store Connect 的「Apple TV 隱私權政策」全文要加上書籤（和 `docs/privacy` 一致），商店描述可加書籤。審查中的 iOS 2.1（87）、tvOS 2.1（88）不受影響。
* **回放全畫面可以選日期（2026-12-28，使用者要求；iPhone／iPad 2.1 build 89 已上傳 TestFlight，使用者回報實機測試正常；按鈕移到時間軸的 2.1.1 build 90、時間軸對齊的 2.1.2 build 91 已上傳 TestFlight，未上架；使用者回報 2.1.2 實機測試正常）**：
  * 全畫面原本沒有任何地方能換日期。加一顆日期按鈕（圖示就是目前幾號），按下去彈出月曆，選了就換日。build 89 放在兩側按鈕；使用者試過後要求改放下面的時間軸列（2.1.1），現在所有機型都在時間軸右邊、時間的左邊。沒有錄影的日期其他控制會停用，日期按鈕不停用，才換得回去。
  * 時間軸對齊（使用者要求，2.1.2 build 91）：全畫面的時間條上方有一排時刻數字，藍色條比左右圖示低 8 pt；改成整條上移半個數字高（`PhoneTimeline`，只有 `compact`），標示段落列的間距跟著加 4 pt。
  * 月曆彈出方向：高度不夠時（`vSize == .compact`：一般 iPhone 橫放、Duo 外螢幕）往左彈，其他往上彈；一般 iPhone 橫放往上彈會切掉最後一列。
  * **月曆要獨立成 `Equatable` 的 View（`DayCalendar`）**：播放中回放畫面每秒重算好幾次，月曆直接寫在裡面時點日期沒有反應。月曆開著時控制列不自動收起。
  * 選到沒有錄影的日期：以前會留著前一天的畫面，改成黑色背景（一般版面也一樣）。
  * 2.1（87）正在 App Store 審查，沒有這項（送審的建置版本沒有更動）；使用者要求這版的對外版本號直接用 2.1.1，方便和審查中的 2.1 分辨；等 2.1 上架後再送審。
* **App 不再提到 VPN，改送 2.1（2026-12-28，使用者要求；iPhone／iPad 2.1 build 87、Apple TV 2.1 build 88 已上傳 TestFlight；iOS 2.1（87）與 tvOS 2.1（88）已於 2026-12-28 提交審查，狀態都是「等待審查」）**：
  * App Store 自動分析曾因「建議使用 VPN」的文字判定 App 含 VPN 功能。「加入 DVR」頁改成「從外面連線時可能被他人攔截」（iPhone／iPad、Apple TV）；編好的 App 裡沒有 VPN 字樣，也沒有 Network Extension。Mac 版不上 App Store，文字保留。
  * App Store Connect（2026-12-28 查看）：iOS 2.0（62）仍是「正在等待審查」，2026-12-21 回覆後沒有新訊息。要換版本必須先移出審查；經使用者同意，同日已把 2.0 移出（狀態「被開發者拒絕」是自行撤回，不是 Apple 退件）。
  * 同日已改：商店描述、審查備註（麥克風用途、只留一段「沒有 VPN 功能」）、版本 2.1、建置版本 87、發佈方式改「手動發佈」。隱私權政策與技術支援頁（中、英）已更新並公開（麥克風、自訂畫面同步、下載項目）。商店截圖沿用 2.0 的畫面。
  * App 加了 tvOS 平台後，即使只送 iOS 版，也必須在「App 隱私權」填「Apple TV 隱私權政策」全文（不是網址）；已填。Apple TV 版的資料處理方式有變時要一起改。
  * tvOS 2.1（88）送審資料：商店描述、行銷文字、審查備註都改成 Apple TV 版（遙控器操作步驟、沒有 VPN 功能、只用區域網路權限）；4 張 3840×2160 截圖取自 Apple TV 模擬器＋模擬 DVR（監控牆、回看、放大、主畫面）；發佈方式「手動發佈」。
  * 審查期間：NAS 上的模擬 DVR 與路由器轉發要保持開啟；iOS 與 tvOS 分開審查，通過後要各自按「發佈」才會上架。
* **Mac 換位置改成右鍵「調整位置」、修正拖曳當機（2026-12-27，使用者要求；✅ 測試版＋模擬 DVR；Mac 2.1.5 build 85 已發佈；⏳ 實體 DVR 未測）**：使用者回報 2.1.4 拖曳看不出有沒有在拖，而且拖到一半 App 當掉。
  * **當機**：SIGSEGV，主執行緒停在 `CoreDragStartDraggingAsync` → SwiftUI `DisplayList.renderedNSImage` → RenderBox `apply_custom_blend`。2.1.4 的格子用 `.draggable` 且沒有自訂預覽，系統開始拖曳時要把整格（影像、玻璃按鈕、名稱）重畫成縮圖，在 Apple 的繪圖程式裡存取無效記憶體。堆疊裡沒有我們的程式；沒有重現，「玻璃按鈕是誘因」是推測。
  * **作法**：即時自訂畫面與 4 分割回放都不再對格子用系統拖放，改由 `ArrangeableGrid` 自己處理。右鍵「調整位置」→ 格子晃動（共用 `Shared/Jiggle.swift`）→ 按住拖，拿起的格子放大加藍框與陰影、目標格虛線框、原本的畫面先讓到原位 → 放開儲存；「完成」或 Esc 結束。旁白可用「往左／右／上／下移」。
  * 側邊欄拖頻道到格子仍是系統拖放，但有自訂的簡單預覽。**不要對影像格子加沒有預覽的 `.draggable`。**
  * 回放換位置時播放器跟著攝影機走（`MultiPlaybackController.swap`），不會重新載入。
  * 自動測試：`DVRVIEWER_UITEST_SCENE=arrange`（搭配模擬 DVR）；密碼用 `DVRVIEWER_UITEST_PASSWORDS` 指定的檔案，只放記憶體。測試版換了 Bundle ID 仍共用同一筆鑰匙圈，不可直接新增設備。
* **自訂畫面拖曳換位置（2026-12-26，使用者要求；iPhone／iPad 2.1 build 83 已上傳 TestFlight，未上架；Mac 2.1.4 build 84 已發佈（2026-12-27）；✅ iPhone 模擬器與 Mac 測試版；✅ iPhone 實機拖曳手感由使用者確認（2026-12-27）；✅ Mac 2.1.4 正式版由使用者確認正常（2026-12-27）；⏳ iPad 未測）**：
  * **iPhone／iPad**：像主畫面那樣。長按格子（或「⋯」選單）選「調整順序」，格子晃動後按住就能拖，其他格子讓位，放開就儲存，按「完成」結束；拖到左右邊緣停一下會換頁。編輯頁的「調整順序」清單保留。開啟「減少動態效果」時不晃動、改顯示外框；旁白可用「往前移／往後移」。
  * **全畫面裡直接調整（2026-12-27，使用者要求；iPhone／iPad 2.1 build 86 已上傳 TestFlight，未上架；✅ iPhone Duo、iPad mini 模擬器；✅ 使用者更新 TestFlight 後在實機回報正常（2026-12-28），iPad 實機、旁白、減少動態效果沒有個別確認）**：build 83 選「調整順序」會先退出全畫面，分割版面跟著變，排的不是使用者看到的樣子。改成留在全畫面，角落的「結束全畫面」換成「完成」（`FullScreenExitButton.onDone`），按了仍在全畫面。全畫面沒有上一頁／下一頁按鈕，調整時換頁靠拖到邊緣。
  * 為了讓影像不中斷，`ChannelGridView` 的格子改成以攝影機識別、用座標排版（`frames`／`tiles`，取代 `GridPage`），一般觀看與調整時是同一批格子。
  * **Mac（2.1.4 的作法，已由上一項取代）**：格子可以留空格，所以是拖到另一格對調、拖到空格移過去（與 4 分割回放相同）。`VideoTile` 的平移手勢會攔下拖曳，改成放大後才啟用。
  * 存檔用 `CustomView.reorder`：只在原本有攝影機的格子之間換，Mac 刻意留的空格、還沒同步到這台裝置的 DVR 都不動。Apple TV 照同步來的順序顯示，不能在電視上排。
* **主串流中斷後自動恢復、右鍵「重新整理」（2026-12-25，Mac 2.1.3 build 80 已發佈；iPhone／iPad 2.1 build 81、Apple TV 2.1 build 82 已上傳 TestFlight，未上架，✅ 使用者在 iPhone 與 Apple TV 實機回報測試正常；自動測試＋模擬 DVR 通過；✅ 使用者更新後在實體 DVR 確認「重新整理」與回放正常，⏳ 網路不順後自動恢復、下載沒有個別確認）**：使用者回報（Mac 2.1.2）網路不順時某一格變成子串流，畫面比例後來像是主串流，名稱旁卻一直標「子」。
  * 原因：主串流只要一次 5 秒沒有資料，`LiveStreamPlayer` 就當成空頻道，永久改用子串流；「子」標示也只會打開、不會關閉。「開的是子串流、收到的卻是主串流畫面」的原因**沒有查出來**（沒有重現），改成標示以實際畫面為準（私有協定訊框類型 1，或大小與先前的主串流相同）。
  * 自動恢復：子串流照常播放，15 秒後在背景另開一條主串流，收到關鍵幀才無縫換過去；失敗就加倍間隔（曾經有主串流畫面的最多 60 秒，從來沒有的最多 5 分鐘）。DVR 開不了第二條時，關掉子串流原地改試。共用程式，iPhone／iPad、Apple TV 也受益。
  * 右鍵選單「重新整理」（`LiveTileController.reload`）：關掉這一格的串流重新連線，直接從主串流開始；新畫面出來前保留最後影像。只加在 Mac。
  * 一併修正：曾經有主串流畫面的攝影機，中斷時不再被記成空頻道（以前沒有錄影的攝影機會因此從分割畫面消失）；同一條串流同時被關兩次時，WebSocket 連線數會少算。
* **Apple TV 版（2026-12-23 開始；✅ 2026-12-24 模擬器＋模擬 DVR 逐項測過；✅ 2.1（78）使用者在實體 Apple TV＋實體 DVR 測過，回報目前都正常（2026-12-25）；主畫面在 78 之後才加，實機未測；2.1（88）2026-12-28 已送審，尚未上架）**：使用者要求，重點是長時間當監控牆。
  * 位置：target／scheme `DVRViewerTV`，程式在 `mac/DVRViewerTV/`，共用 `mac/Shared` 與 `DVRKit`。版本 `TV_VERSION`。Bundle ID 與 iPhone 版相同（同一個 App 項目、共用 iCloud 資料）。圖示由 `tools/make-tv-icon.swift` 產生。
  * 監控牆（`MonitorView`、`WallTile`；排版在 `DVRKit/WallLayout.swift`）：開 App 直接進入上次的監控牆；全部攝影機／單台 DVR／自訂畫面；1、4、6（一大五小）、8（一大七小）、9、16 分割或自動；超過一頁自動輪播，換頁前 4 秒先連好下一頁；播放鍵暫停輪播。
  * 長時間顯示：不進螢幕保護；6 秒沒操作收起所有文字與選取框；每分鐘微幅位移防烙印；夜間調暗；斷線時舊畫面變暗並顯示中斷多久；DVR 連不上時右上角一直提示；過熱時改用子串流；放大或停在選單太久會自動回到監控牆（預設 5 分鐘）。
  * 其他：放大（高畫質、聲音、左右鍵換攝影機）、回看（從 2 分鐘前開始，前後跳、事件、換日、倍速）、DVR 新增／編輯、iCloud 同步。不做下載、逐字稿、雲台；自訂畫面在 iPhone／Mac 編輯後同步過來。
  * tvOS 的限制：① 不參與 iCloud 鑰匙圈，**每台 DVR 的密碼要在電視上輸入一次**（`SyncedPasswords` 在 tvOS 不做事）。② 檔案不保證保留，設定改存 UserDefaults（`LocalStore`）。
  * 共用程式的修改（Mac、iPhone 也受影響，下次發佈要寫進更新說明）：`LiveStreamPlayer` 已在播放、資料還在來但 10 秒沒有新畫面時重開串流；以前會一直停在舊影像、沒有任何提示。
  * **實機回報後的修正（2026-12-24，build 74 之後）**：
    * **放大再返回，那一格永久全黑**：放大畫面借用監控牆那一格的串流時，影像圖層也被拿走；4 秒內返回會接回同一條串流，但圖層沒有還。修在共用的 `VideoRenderer`：記住掛過的畫面，放大畫面關閉時自動還給前一個（`attach`／`detach`）。
    * **無縫切換**：放大時監控牆在後面繼續播放，放大的那支由放大畫面接手（同畫質不多開連線）；兩邊畫質不同時，新串流出畫面前先顯示原本的。回看時監控牆才全部停止。
    * **監控牆預設改為高畫質（主串流）**，過熱時暫時改用子串流；設定仍可選「自動」或「流暢」。
    * **編輯 DVR**：密碼移到最後一個輸入欄，鍵盤顯示「完成」，按下就測試並儲存；只缺密碼時直接停在密碼欄。tvOS 在後面還有輸入欄時固定顯示「下一個」，`submitLabel` 沒有作用。
    * **記憶體一直增加**：系統的 `URLSessionWebSocketTask` 每開一條連線就留下約 34 KB 不釋放（獨立小程式也能重現，怎麼關都一樣）。監控牆一直輪播，估計一天多用將近 1 GB。`NVMSStream` 改用 Network.framework 的 WebSocket，三個平台共用；修正後模擬器連續執行 80 分鐘，記憶體停在約 130 MB。⏳ 實體 DVR 未驗證新的連線方式，Mac 與 iPhone 版下次發佈前要先實測即時影像與回放。
  * **2.1（75）回報後的修正（2026-12-24）**：
    * **回放約 3 秒就顯示「播放結束」**：75 換成 Network.framework 的 WebSocket 後才有的問題。DVR 會定期送 ping；系統雖然會自動回 pong，仍把 ping 當成一則訊息交給 App，程式誤當成連線結束（即時影像也會一直重連）。`NVMSStream` 改為略過 ping／pong，模擬 DVR 也改成每 3 秒送一次 ping，以後在模擬器就抓得到。75 不要再使用。
    * **換日改用月曆**（`RecordingCalendar`）：只有有錄影的日期可以選，換日後停在同一時刻。tvOS 沒有系統的日期選擇器。
    * **時間軸可以操作**（`RemoteScrub`）：選到時間軸後左右滑動選時間，滑得越快跳越多，放開約半秒後播放；左右鍵一次 1 分鐘，按住會加速。SwiftUI 在 tvOS 沒有拖曳手勢，`onMoveCommand` 又分不出滑動和按鍵，所以用 UIKit 手勢。✅ 左右滑動使用者已在實機確認。
    * **回看加上聲音按鈕**：與放大畫面共用同一個開關；只有 1× 有聲音。
  * **2.1（76）之後：時間軸上下滑動調整範圍（2026-12-24）**：往上放大、往下縮小，24 小時～5 分鐘；上下鍵一次兩倍。放大後左右移動會跟著變細（左右鍵 1 分鐘 → 10 秒 → 1 秒），24 小時時的左右手感不變。一次滑動只認一個方向，不會邊選時間邊縮放。77 在 24 小時時往下滑會移到按鈕，使用者回報滑動時會跳到其他選項；之後改成**選到時間軸就鎖住，只有按返回鍵才回到按鈕**（再按一次才離開回看）。✅ 使用者用 78 實測，回報正常。
  * **2.1（78）之後：主畫面（2026-12-25，使用者要求；✅ 模擬器，⏳ 實機未測）**：原本的長選單改成三張卡片：**DVR**（選監控牆：全部攝影機、自訂畫面、單台 DVR；只有一面時直接進入）、**管理 DVR**（加入、編輯、移除；卡片會顯示幾台缺密碼或無法連線）、**設定**。開 App 仍直接進入上次的監控牆，按返回鍵到主畫面；想一開啟就看到主畫面，在設定關閉「開啟 App 時直接顯示監控牆」。停在主畫面或兩個清單太久，會自動回到監控牆。
  * **模擬器測試修正的問題**（結果見 `docs/test-results.md`「Apple TV 版」）：
    * 斷線後一換頁就看不出中斷：格子換頁、放大時會重新建立，中斷時間原本只記在格子裡。改由 `LostSignal.swift` 依攝影機記住，監控牆與放大共用；中斷過的要連續 3 秒都有新畫面才算恢復，因為影像損壞時每次重連常會解出一格壞畫面。
    * 帳號與位址欄用 `.asciiCapable`（`.URL` 會讓中文使用者跳出注音鍵盤）；最下排名稱避開提示列；監控牆收起後連按不再漏按；回看載入較久時控制列仍會收起。
  * **下次測試**：
    1. 開測試 DVR：`DEMO_DVR_PORT=18095 DEMO_DVR_CHANNELS=20 DEMO_DVR_EMPTY=19,20 DEMO_DVR_FAULT_FILE=/tmp/fault tools/demo-dvr/serve-mac.sh --local`，App 加入 `127.0.0.1`、Port 18095，帳密在 `tools/demo-dvr/local/credentials.json`。故障：把 `silent`／`audio`／`garbage` 寫進 `/tmp/fault`，清空恢復。
    2. 模擬器用電腦鍵盤打字前，輸入法先切到英文。
    3. ⏳ 實體 Apple TV：主畫面、整天連續執行、過熱與螢幕保護。Mac 與 iPhone 版：新的 WebSocket 連線。
  * 上傳 TestFlight：使用者決定（2026-12-24）iPhone 版還在 Apple 審核時就先加 tvOS 平台並上傳（各平台分開送審，互不影響；不要動到審核中的版本）。用 `tools/testflight.sh tv`（團隊沒有登記 Apple TV，Xcode 建不出開發描述檔，所以腳本封存時不簽章、補簽 iCloud 權限，匯出時才換成發佈簽章）。`release.sh` 也會核對 Apple TV 的前兩碼版本號。
* **Mac 全螢幕按鈕與離開後的版面（2026-12-23，Mac 2.1.2 build 73 已發佈；✅ 使用者更新後確認全螢幕正常；⏳ 錄影回放頁未個別確認）**：使用者回報「再按一次不會退出、按鈕沒變」「退出後 9 分割多出黑框」。只影響 Mac 版。
  * 按鈕原本只會「進入」。改成切換（`AppStore.toggleImmersive`，工具列、選單、Esc 共用），全螢幕中圖示與名稱變成「離開全螢幕」；動畫途中再按會忽略。
  * 黑框原因：離開時把原本收起的側邊欄打開，分割畫面變窄。改成還原成進入前的狀態；重開 App 後仍收起的情況，`columns` 是 `.automatic`，要讀分割視窗的實際狀態。
  * 在工具列按鈕的點擊處理途中直接呼叫 `toggleFullScreen`，離開時視窗會縮成最小尺寸，所以延後一拍（`DispatchQueue.main.async`）。
* **版本號集中管理（2026-12-22）**：使用者決定——前兩碼 Mac 與 iPhone 相同，第三碼各自加；內部版本號共用。寫在 `mac/Config/Version.xcconfig`，新增 `tools/testflight.sh`，規則見 `CLAUDE.md`。`release.sh` 已用來發佈 2.1.1；`testflight.sh` 只檢查過語法與共用函式，⏳ 尚未實際執行過（build 72 是手動上傳）。
* **回放切換日期不再跳到前一天 23:59:5x（2026-12-22，Mac 2.1.1 build 72 已發佈；iPhone／iPad TestFlight 2.1 build 72 已上傳，未上架；Duo 模擬器＋模擬 DVR 確認，⏳ 實體 DVR、實機與 Mac 畫面操作未測）**：使用者回報。Mac、iPhone、iPad 共用同一個播放器，一起修正。
  * 原因：DVR 從指定時間之前的關鍵幀送起，從 00:00 開始播時第一格是前一天的 23:59:5x，跨日自動換日（`followDay`）就把日期換回前一天。
  * 修正（`PlaybackStreamPlayer`）：早於起點當天 00:00（DVR 時區）的影格只解碼、不顯示也不回報時間。其他時間的跳轉不變，仍從前一個關鍵幀開始顯示；倒退 10 秒跨到前一天、播過午夜自動換日照舊。
  * 驗證指令：`dvrcli <host> <port> <user> playertest first <頻道> "yyyy-MM-dd 00:00:00"`，印出第一個顯示的影格。
* **iPhone Duo 滿版影像：按鈕全部移到右側、修正轉向後系統按鈕殘留（2026-12-22，TestFlight 2.1 build 71 已上傳，未上架；Duo 模擬器＋模擬 DVR 確認，⏳ 實機、iPad 與實體 DVR 未測）**：使用者回報。
  * 即時、回放、下載影片播放器與分割畫面的「結束全畫面」，原本在左側的按鈕（返回／結束全畫面、麥克風）排到右側欄最上面。只限 Duo（外螢幕與展開）；一般 iPhone 與 iPad 維持左右兩側。控制列上的速度「1×」不動。
  * 殘留的原因：展開再摺疊過一次後，在換頁動畫途中轉向，系統的直排按鈕欄不會收起來，前一頁的按鈕留在影像上。只隱藏導覽列不夠，改成滿版時整組 `.toolbar` 項目都不輸出，並隱藏系統返回鍵。之後新增滿版畫面也要照做。
  * 重現步驟：外螢幕直放 → 展開 → 摺疊（停在分割畫面）→ 進攝影機 → 按「錄影回放」的同時轉橫。
* **「下載項目」播放器改成「照片」風格（2026-12-22，TestFlight 2.1 build 70 已上傳，未上架；一般 iPhone 與 Duo 模擬器確認，⏳ 實機與 iPad 未測）**：使用者要求——詳細資訊一直顯示很擋畫面。
  * 影片資訊按 ⓘ 才出現：iPhone 直放從下方滑出半高，影像同時往上移；Duo 展開、iPad 與手機全畫面從按鈕彈出。看資訊時不會自動收起全畫面的控制列。
  * 分享、ⓘ、刪除在底部（Duo 由系統排進右側欄）；「儲存到照片」從「更多」選單移到右上角。標題下方加上日期與時間。
  * 全畫面的 ⓘ 用自己的開關（`showCinemaInfo`）：與工具列共用時，兩邊同時要彈出而都不出現。
* **iPhone Duo 全畫面置中、版面與其他機型一致（2026-12-22，TestFlight 2.1 build 70 已上傳，未上架；Duo 模擬器＋模擬 DVR 確認，⏳ 實機、iPad 與實體 DVR 未測）**：使用者回報。
  * 外螢幕回放：控制列不再顯示時間，寬度留給時間軸（錄影畫面上已有 DVR 的時間）。其他機型與展開後照舊顯示。
  * 展開後全畫面：影像原本只排在安全區域內，被右側的狀態列欄推偏，按鈕樣式也不同。即時與回放改用和其他機型相同的 `CinemaLayout`（刪除 `controlsBelow` 版面），滿寬置中，四角按鈕與下方控制列對齊。iPad 全畫面也套用同一版面。
  * 分割畫面全畫面同樣置中，「結束全畫面」移到左上角（Duo 之後又改到右上角，見上一項）。換頁改為自己排頁面（`pageDrag`）：分頁樣式的 `TabView` 與 `ScrollView` 都會自行避開兩側的欄，無法置中，改變寬度後還會停在兩頁之間。
  * 下載影片播放器的外螢幕控制列仍顯示時間（沒有要求改）。
* **移除 Mac 的資料夾同步、iCloud 加「立即同步」（2026-12-22，2.1 build 69，Mac 已發佈，取代 build 68；iPhone／iPad 隨 build 70 上傳 TestFlight）**：使用者要求；版本維持 2.1，只加內部版本號（`REPLACE=1 tools/release.sh 2.1 <內部版本號>`）。
  * 刪除 `SyncManager`。用過資料夾同步、又沒開 iCloud 的人，更新後提醒一次（`AppStore.retireFolderSync`）；雲端硬碟裡的檔案不動。
  * 「立即同步」（Mac、iPhone、iPad 共用）：合併一次，並改寫 iCloud 上的時間戳記 `ping`，其他裝置會收到通知但不回寫。實際傳送由系統安排，App 不能強制，也不知道對方何時收到；按下後停用 5 秒。
  * **Mac 版自動測試要用獨立的 Bundle ID**（`xcodebuild … -derivedDataPath build/DerivedDataTest PRODUCT_BUNDLE_IDENTIFIER=local.dvrviewer.uitest`）：`CFFIXED_USER_HOME` 只隔離檔案，不隔離 `UserDefaults`，用原本的識別碼測試會改到這台 Mac 的真實設定（曾蓋掉自訂畫面，已從快照還原）。
* **iPhone／iPad 自訂畫面，並以 iCloud 與 Mac 共用（2026-12-22，TestFlight 2.1 build 67 已上傳，未上架；Mac 2.1 build 68 已發佈；模擬器與模擬 DVR 確認，⏳ 真實 iCloud、實機與實體 DVR 未測）**：使用者要求。
  * 可把不同 DVR 的攝影機放在同一個畫面，最多 16 支、同一支只能放一次。`CustomViewEditor`：取名、勾選（編號是第幾格）、拖曳排序。清單上有獨立區段，可編輯、刪除、排序；設定的「初始畫面」也能選。
  * 分割數各畫面分開記住，只存在這台裝置。放大後左右滑或點下方小畫面，在這個畫面的攝影機之間切換，可跨 DVR；回放換台時沿用同一播放時間。不含多支同步回放。
  * 資料型別 `CustomView` 移到 `mac/Shared`，Mac 與 iOS 共用。同步：每個畫面一筆（`view.<UUID>`），逐個以最後修改的為準，順序另存；沒有攝影機的畫面不上傳。DVR 去重複時留下別名，讓畫面改指向保留的那台。畫面比 DVR 先同步到時，先略過那幾格並保留資料。
  * **2.1（build 68）發佈 Mac 版**，原有的自訂畫面更新後自動同步，README 已改。以本機真實存檔的副本模擬「2.0.1 → 2.1」：畫面不變、攝影機與順序正確送到 iPhone。
  * 隱私權政策（中、英）的同步內容已加上「自訂畫面」（2026-12-28）。
* **監視器清單收起／展開（2026-12-22，TestFlight 2.1 build 67 已上傳，未上架；模擬器確認）**：使用者要求。iPad 與 iPhone Duo 展開時的左側清單，點 DVR 名稱收起頻道，保留「所有畫面」；「⋯」選單有全部收起／展開。只存在這台裝置（`phone.collapsedDevices`）。編輯自訂畫面時也能收起。Mac 原本就有。
* **加入 DVR 的登入欄（2026-12-22，TestFlight 2.1 build 67 已上傳，未上架；模擬器確認）**：鍵盤「下一個」依序到底、可顯示密碼、位址與帳號直接用英文鍵盤、測試結果顯示在欄位下方；影像服務 Port 移到「進階」。
* **橫向分割的排列（2026-12-22，TestFlight 2.1 build 67 已上傳，未上架；模擬器確認）**：3、5、7 支等除不盡的數量，第一列放少一點並放大（`ChannelGridView.uneven`），例如 3 支排成上一下二，原本是一長條。
* **手機全畫面鎖住底部橫條（2026-12-22，TestFlight 2.1 build 67 已上傳，未上架；模擬器確認，⏳ 實機未測）**：使用者要求——橫向全畫面時很容易誤觸切換 App，要像遊戲一樣滑兩次才離開。
  * `fullScreenSystemGestures`（只有 iPhone 與 iPhone Duo）：橫條會自己變暗、消失，第一次滑只喚醒它，第二次才回主畫面或切換 App。即時、回放、分割畫面與下載影片的全畫面都有；直向一般畫面不變。iPad 維持隱藏橫條。
  * 要設在 `RootView`，分頁裡的設定傳不到外層。不能和 `persistentSystemOverlays(.hidden)`（自動隱藏橫條）一起用，原本的做法滑一次就會離開。
  * 系統限制：剛進全畫面、橫條還亮著的那幾秒，滑一次仍會離開。
  * 一般 iPhone 橫向全畫面的控制列與兩側下方按鈕往上移（離底邊 10 → 22 pt），不再和橫條重疊；iPhone Duo 不變。
* **回放時用說的標示下載時段（2026-12-22，TestFlight 2.1 build 66 已上傳，未上架；打字流程經模擬器確認，⏳ 真人語音、麥克風權限、實機與實體 DVR 未測）**：使用者要求——正在看回放時直接說要下載的時段。
  * 回放畫面的麥克風按鈕（導覽列、手機橫向全畫面、展開後的全畫面都有）→ `VoiceRangeSheet`：說「三點五分到三點八分」「剛剛那三十秒」「從這裡往後兩分鐘」，停頓 1.5 秒後標出段落並跳到起點，**按下載才會開始**。只說一個時間時只設起點，要自己按「設為起點」。聽錯可以直接改字，也可以全程打字。
  * 聽的時候暫停播放並關掉聲音，關閉視窗後恢復。以目前播放的攝影機、日期、時間為準；沒說上午下午時取離播放位置最近的；跨日、還沒錄到、超過 6 小時或聽不懂就說明原因，不猜。
  * 解析在 DVRKit 的 `SpokenRange`（純邏輯，有測試）。辨識用系統內建 `SpeechTranscriber`（zh-TW、裝置端，`VoiceListener`）；不支援的裝置（含所有模擬器）只能打字。`DictationTranscriber` 會漏掉數字，不拿來備援。
  * 隱私權政策（中、英）的麥克風說明已更新並公開（2026-12-28）。技術支援頁還沒有「用說的選時段」的說明。
* **Siri AI 整合（未做；使用者 2026-12-24 決定等春季開放送審再做）**：目前 App 沒有任何 App Intents，對 Siri 說「下載影片」會回答做不到，這是正常的；語音下載只在 App 內的麥克風按鈕。
  * iOS 27.3 可用 `@AppIntent(.tool)` 把功能交給 Siri，並在 `Skills.skillsbundle` 用 `SKILL.md` 寫使用說明，支援繁體中文。是否送雲端由 Siri 決定，App 不能指定。
  * 限制：[Apple 公告](https://developer.apple.com/news?id=gdk2umrf)說春季才開放 App Store 送審，沒有確切日期，條款未公布；媒體報導預覽期間只有開發版與 TestFlight 內部測試能用。現在送審會退件還是只是沒作用，Apple 沒有寫。模擬器不能測 Siri，要用實機。
  * 預定範圍：下載指定攝影機的某段時間，開始前先確認。正在看的攝影機可以用畫面標註（onscreen entity）告訴 Siri；「剛剛那 30 秒」要另外帶播放位置，是否可行要實機試過才知道。工具不能只在特定畫面才有用。
* **標示段落下載、iPhone Duo 全畫面修正（2026-12-22，TestFlight 2.1 build 66 已上傳，未上架；模擬器確認，⏳ 實機與實體 DVR 未測）**：使用者回報與要求。
  * 標示段落（`MarkBar`，iPhone／iPad）：回放時按標示按鈕設起點，再設終點，直接下載這一段。時間對齊整秒，時間軸以黃色標出範圍；長按起點或終點可跳過去；換日期會清除，摺疊或展開會保留。下載視窗有標示時直接用該範圍。
  * Duo 外螢幕全畫面：影像靠上，控制列整排放到影像下方並一直顯示，按鈕避開鏡頭（`CinemaLayout` 的 `below`）。
  * Duo 全畫面中展開：維持全畫面，內螢幕可以自由旋轉（原本仍鎖橫向），左側清單不會跑出來。
  * 程式審查後的修正：下載到「現在」的段落不再把 DVR 還在錄的部分算成缺少（DVRKit，Mac 也受影響，只檢查開始下載前 1 分鐘以前的錄影）；從左側選攝影機進全畫面後摺疊，維持全畫面與標示；標示列在大字級放得下。
* **「影片庫」改名「下載項目」，獨立成分頁（2026-12-22，TestFlight 2.1 build 65 已上傳，未上架；模擬器確認，⏳ 實機未測）**：使用者要求。下方較早的紀錄仍寫「影片庫」，指的是同一個功能。
  * `RootView`：TabView 兩個分頁「攝影機」「下載項目」（標籤上的數字是下載中與排隊中的數量）。iPhone 在底部、iPad 在上方、iPhone Duo 在右側欄。攝影機清單不再有這一列；下載視窗裡的入口與回放畫面的工作表也拿掉，「已開始下載」提示的按鈕改成切換分頁（手機全畫面時先轉回直向）。
  * 全畫面、手機橫放看影像時收起標籤列。iPad 放進分頁後的三個修正：左右分欄延伸到狀態列後面（`ignoresSafeArea`）；狀態列改由 `RootView` 隱藏；結束全畫面後短暫縮 1 pt，否則系統不重排，導覽列會和標籤列疊在同一排、返回鍵被蓋住。
  * 防止自動鎖定改由 `ScreenAwake` 依畫面登記，換分頁時不會互相蓋掉。
  * 切到「下載項目」時，攝影機分頁的即時與回放會停止，切回來接續。
* **iPhone／iPad 影片庫與播放器（2026-12-21，TestFlight 2.1 build 64 已於 2026-12-22 上傳，未上架；模擬器＋模擬 DVR 確認，⏳ 實機與實體 DVR 未測）**：使用者要求——原本下載要停在下載畫面等，完成後只能當場選分享或存照片，關掉就刪除。
  * 按「開始下載」後視窗就關閉，下載由 `DownloadLibrary` 在 App 內繼續；同一台 DVR 一次一段，其餘排隊。長度新增 1 小時。
  * 檔案在 `Application Support/DVR Viewer/Downloads/<UUID>/`（影片、縮圖、`item.json`），留到使用者刪除；不列入備份、不同步。DVR 改名或刪除後影片仍保留當時的名稱。
  * 入口：首頁／左側清單的「影片庫」、下載視窗裡的「影片庫」、開始下載後的提示「查看影片庫」。影片庫依錄影日期分組，可播放、分享、存到照片、單筆或多選刪除；失敗的可重新下載。
  * 播放器 `ClipPlayerView`＋`ClipPlayer`（AVPlayer）：倍速 0.5–8×、±10 秒、拖曳時間軸、聲音、雙指放大、橫向滿版（沿用 `CinemaLayout`），顯示錄影當時的 DVR 時間（影片有略過空檔時無法換算，不顯示）。`ZoomableVideo` 改成可放任何影像 View。
  * 切到背景或鎖定約 30 秒後 iOS 會暫停 App：停止並刪除半成品，回到前景自動**從頭**重新下載。App 被關閉則標成「App 已關閉，下載中斷」，由使用者按「重新下載」。
  * **補測與修正（2026-12-22，模擬器＋模擬 DVR）**：左滑取消、下載失敗、重新下載、存到照片與檔案、雙指放大、iPad 直橫向版面都測過，過程中修正：
    * **下載不完整卻顯示完成**（DVRKit，Mac 也受影響）：回放串流在 DVR 通知播放結束之前斷線或停住 20 秒，原本會把前半段當成完成。現在向 DVR 確認後面是否還有錄影，有（或查不到）就回報失敗；本來就沒有錄影則照舊算完成。伺服器沒道別就斷線時，系統不會馬上通知，要等 20 秒逾時。
    * 密碼被拒時，同一台 DVR 排隊中的下載一起停下，不會一段一段再試而鎖住帳號。
    * iPad 刪除確認框改從按下的按鈕或那一列彈出（原本跑到側邊欄上）。
    * 播放器在寬畫面（iPad 橫向）把影片資訊放右側（原本被影像擠到看不見）；用 `AnyLayout` 切換，影像 View 不會重建。
    * iPhone Duo（摺疊、半開、展開，播放中與全畫面切換都不黑畫面）：選取數量移到標題（原本浮在清單上擋住內容）；播放器右側資訊卡片不再伸到右側按鈕欄底下（只自訂左邊距，右邊由系統避開）。
    * Duo 展開時從左側選攝影機、進回放後摺疊，會跳回分割畫面（原有問題，與影片庫無關）：系統在選取改變的同一輪會清空堆疊，改成晚一輪再推入路徑，回放日期與時間會接續。摺疊時若開著下載視窗或影片庫視窗，視窗仍會關閉（下載不中斷）。
  * ⏳ 還沒測：實體 DVR 與實機、Mac 版 App 的下載失敗畫面（只用 `dvrcli` 確認）。待確認：從「回放 → 下載視窗 → 影片庫」打開播放器時，無障礙資訊讀到的是後面回放畫面的導覽列（從首頁進入則正確），VoiceOver 可能受影響。
  * 隱私權政策與技術支援頁的下載說明已更新並公開（2026-12-28）。
  * 背景繼續下載已於 2026-12-29 加入（見最上面）。
* **App Store 審查（iPhone／iPad 2.0 build 62，只上台灣）**：2026-12-21 首次提交，被自動分析誤判含 VPN 功能而拒絕（App 只有「建議使用 VPN」的文字）。已回覆說明、在審查備註補充並重新提交；2026-12-28 移出審查，改送 2.1（見最上面）。審查期間 NAS 上的模擬 DVR 與路由器轉發要保持開啟；結束後關閉轉發。
* **iPad 版與「初始畫面」（2026-12-21，TestFlight 2.0 build 62 已上傳，⏳ 實機未測）**：
  * 同一個 App 支援 iPhone 與 iPad（`TARGETED_DEVICE_FAMILY = "1,2"`，四個方向）。沿用左右分欄；單一攝影機畫面下方多出的空間列出同一台 DVR 其他攝影機的即時小畫面（`OtherCameras`，子串流），點一下換到主畫面；排不下全部時改成左右滑動，滑到才開始播放。
  * 接鍵盤：空白鍵播放／暫停、←→ 10 秒、Esc 結束全畫面。iPad 不強制轉向。
  * 設定 → 進階功能新增「初始畫面」：DVR 選擇器（預設）或直接進入選定的 DVR（`phone.startDevice`，只存在這台裝置）；關掉進階功能、或那台 DVR 被刪除時回到選擇器。
  * 分欄左側連線失敗時加「編輯…」（例如 iCloud 同步來的 DVR 還沒有密碼）。
  * 上架時需要 13 吋 iPad 的截圖；上架後通常不能再移除 iPad 支援。
* **2.0（build 61，已發佈）— iCloud 同步，Mac 與 iPhone 共用（2026-12-21）**：預設關閉，兩邊設定頁各自開啟。
  * 內容：DVR 清單（名稱、位址、Port、帳號、頻道名稱與順序、DVR 順序）走 iCloud 鍵值儲存，每台 DVR 一筆；密碼走 iCloud 鑰匙圈（`SyncedPasswords`），不放進鍵值儲存。2.0 的自訂畫面不走 iCloud，仍用原本的同步資料夾，兩種可同時開（下一版改為也走 iCloud，見最上面）。
  * 合併規則 `DVRKit/SyncMerge`：逐台以最後修改的為準，刪除也會同步；兩台裝置各自加入同一台 DVR（位址、Port、帳號相同）時保留較早的。換 iCloud 帳號、或在另一台按「刪除 iCloud 上的資料」時自動停止同步，本機 DVR 保留。
  * Mac 簽章：iCloud 權限需要描述檔，由 `tools/package-mac.sh` 打包時才加上（`Config/Mac.entitlements`），專案設定不變；除錯版與自行編譯的版本開關會停用。Developer ID 描述檔不限裝置，由 Xcode 自動取得，所以打包的 Mac 要在 Xcode 登入團隊帳號。上傳時螢幕要解鎖，鎖定時 Xcode 讀不到帳號憑證（`Failed to Use Accounts`，-25308）。
  * Mac 與 iPhone 的 Bundle ID 不同，共用 iPhone 的鍵值儲存識別碼與鑰匙圈群組 `P97GT4S4XG.io.github.doghsiao412.dvrviewer`。
  * 測試版：Mac 公證 DMG 只在本機 `dist/DVR-Viewer-2.0-test.dmg`，iPhone 2.0（60）已上傳 TestFlight。✅ 使用者以兩個測試版實測，Mac 與 iPhone 經 iCloud 同步正常。下次上傳 iPhone／iPad 版或發佈 Mac 版的內部版本號都要大於 69（Mac 2.1 build 69 已發佈）。
* **iPhone 介面：影像放到最大（2026-12-21，TestFlight 1.8 build 57 已上傳）**：
  * 橫向滿版（`CinemaLayout`）：影像用滿整個高度，按鈕移到左右黑邊（避開動態島），時間軸縮成影像底部一條，播放中 4 秒自動收起；取代原本蓋住半個畫面的玻璃面板。沒有黑邊的螢幕（iPhone Duo 外螢幕）按鈕避開鏡頭並自動收起。
  * 直放按「全畫面」會轉成橫向（`PhoneOrientation`），結束時轉回直向；Duo 展開內螢幕維持原本做法。
  * 直放影像貼齊左右邊緣；分割畫面「自動」在直放時把前幾支攝影機放大成整列（`ChannelGridView.mosaic`），所有攝影機仍在同一頁。
  * 「加入 DVR」的兩個 Port 留白就用預設值（灰色 80／6036），有輸入用輸入的。
  * 修正（DVRKit，Mac 共用）：暫停中跳轉會一直停在載入中 → 顯示新位置的第一格並維持暫停。
  * 注意：版面分支只能看系統的寬高類別，不能看量到的尺寸；尺寸在轉場途中會變，版面來回切換會讓影像圖層掉到被移除的畫面上（黑畫面）。
* **Mac 版 Release 改用 Developer ID 簽章，發佈流程加入公證（2026-12-21，1.8.1，build 58）**：Release 的 `CODE_SIGN_IDENTITY` 改為 `Developer ID Application`（團隊 `P97GT4S4XG`）並開啟 Hardened Runtime；Debug 仍用 Apple Development。打包拆成 `tools/package-mac.sh`（archive → export → 公證 App → DMG → 公證 DMG），`release.sh` 會呼叫它，並在改版本號之前先檢查憑證與公證登入。用 archive → export 是因為直接 build 不會重簽 Sparkle 內的輔助程式，公證會被退。
  * ✅ 本機確認：App、Sparkle 各元件與 DMG 都是 Developer ID 簽章，有時間戳記；App 以空白設定可啟動。
  * ✅ 公證實測通過（2026-12-21）：App 與 DMG 都是 Accepted、沒有問題項目，票券已附上，Gatekeeper 顯示 `Notarized Developer ID`；整個打包約 2 分 15 秒。公證登入資訊只設在這台 Mac，其他 Mac 要各自設定。
  * ✅ 使用者以公證過的 1.8 測試 DMG 實測，回報都正常。⏳ 從 1.8 以 Sparkle 更新到 1.8.1、更新後鑰匙圈是否詢問，待使用者確認（識別條件與 1.8 不同，可能問一次）。
  * 1.8.1 另含「暫停中跳轉停在載入中」的修正（iPhone 模擬器確認；Mac 版 ⏳ 未實際操作）。Release 只放 Mac 版，不再附 iPhone 未簽章 IPA（改走 TestFlight）。
  * 專案資料夾搬過位置後，封存若出現「There is no XCFramework found」，是 `mac/build/DerivedData/SourcePackages` 仍記著舊路徑，移走後重新解析套件即可。
* **已加入付費 Apple Developer Program、iPhone 版改 Bundle ID（2026-12-21，未發佈）**：團隊代號沿用 `P97GT4S4XG`；iPhone 版 Bundle ID 由 `local.dvrviewer.phone` 改為 `io.github.doghsiao412.dvrviewer`（已上傳過，不能再改），Mac 版不變。開發簽章編譯成功，描述檔效期 365 天。
  * 改 ID 後手機上會是另一個 App：要重新加入 DVR，舊 App 的設定與密碼不會搬過去（先在舊 App 刪除 DVR，再刪舊 App）。`KeychainStore.service` 與 Mac 版共用，不要改。
  * 開發簽章目前用萬用描述檔（`P97GT4S4XG.*`）。`tools/iphone-autoinstall.sh` 以 Bundle ID 找描述檔，不會找到萬用描述檔；付費後效期一年，之後用 TestFlight，排程維持停用。
  * **TestFlight**：App Store Connect 已建立 App「DVR Viewer」，1.8（build 56）於 2026-12-21 上傳成功，✅ 使用者以 TestFlight 裝到 iPhone 實機，回報測試都正常。封存檔與上傳設定在本機 `mac/build/testflight/`。上傳指令：`xcodebuild … archive` 後 `xcodebuild -exportArchive -archivePath <xcarchive> -exportOptionsPlist ExportOptions.plist -exportPath export -allowProvisioningUpdates`（method `app-store-connect`、destination `upload`）。iPhone 版的內部版本號與 Mac 版分開遞增（`project.pbxproj` 的 DVRViewerPhone）；`tools/release.sh` 會把兩邊改成同一個號碼，發佈 Mac 版時用的號碼要大於 iPhone 已上傳過的。
  * **模擬 DVR（`tools/demo-dvr/`）**：Python 標準函式庫寫的假設備，只播合成插畫影像，給審查、截圖與測試用；App 不用改。✅ `dvrcli` 與 iPhone 模擬器裡的 App 都能登入、即時、回放、跳到事件、下載。審查期間放在使用者家裡的 Mac（`serve-mac.sh`，Port 8090，路由器轉發；步驟見該資料夾的 README）。⏳ 家裡的 Mac 與外網連線尚未設定。
  * 已知小問題：iPhone「加入 DVR」連線失敗的訊息會被鍵盤擋住，使用者看不到。
  * 下一步：在家裡的 Mac 啟動模擬 DVR 並用行動網路確認連得到、真 DVR 操作影片、技術支援網址 → 送審；若要用公開連結讓別人測試，須先通過 Beta 版審查。
* **iPhone 版 App Store 上架準備（2026-12-21，未發佈、版本號未變）**：付費加入 Apple Developer Program 前能先做的項目，隱私權政策在 `docs/privacy/`；送審備註與評估只留在本機 `docs/app-store/local/`（不進 Git）。
  * ✅ 已完成：`mac/DVRViewerPhone/PrivacyInfo.xcprivacy`（UserDefaults `CA92.1`、不收集、不追蹤，已確認打包進 App）；`RecordingTranscriber.swift` 改為只在 macOS 編譯，iPhone 版不再連結 Speech 與 FoundationModels，Mac 版仍有；`Phone-Info.plist` 加 `ITSAppUsesNonExemptEncryption = NO`（加密運算都由系統提供）。DVRKit 60 項測試通過，iPhone（未簽章）與 Mac 編譯成功；⏳ iPhone 實機、Mac 逐字稿未實際操作。
  * 隱私權政策（中、英，只適用 iPhone 版）由 GitHub Pages 發佈（來源 main 的 `docs/`，`docs/_config.yml` 排除其他文件）：<https://doghsiao412.github.io/mac-dvr-viewer/privacy/>，聯絡方式為 GitHub Issues；iPhone 設定頁「關於」有連結。**App 的資料處理方式若有改變，要同步更新政策；新增 docs 文件時記得加進 `_config.yml` 的 exclude。**
  * 📝 草稿：送審備註（英）。
  * ⏳ 送審前處理：模擬 DVR 上線與操作影片。
  * 付費後才能做：App Store 截圖、技術支援網址、年齡分級、隱私問卷、正式簽章、TestFlight。
* **多台 Mac 協作（2026-12-19）**：本專案同時在多台 Mac 開發與發佈。CLAUDE.md 加「開始工作前先核對 GitHub 狀態」；`tools/release.sh` 發佈前自動核對（在 main、沒有落後 origin/main、tag／Release 尚未存在、內部版本號大於線上 appcast），不符就中斷。
* **回放改以 DVR 時區為準（2026-12-19，1.8 已發佈，build 56）**：原本錄影清單（`queryChlRecLog`，DVR 當地時間）一律用裝置時區換算，裝置與 DVR 時區不同時（例如人在國外用 iPhone）時間軸整段偏移。DVR 時區取自 `queryTimeCfg` 的 `timezoneInfo/timeZone`（POSIX TZ 字串，DVR 網頁 `js/app/System/dateAndTime.js` 共 60 種）＋`daylightSwitch`；新增 `DVRTimeZone`（依字串裡的夏令時間規則計算，不用系統時區表），`DVRConnection.timeZone` 連線時讀取，錄影區段、有錄影的日期、事件日期範圍改用它；讀不到時退回裝置時區。Mac 與 iPhone 回放的日期、今天／前後一天、跨午夜換日、時間軸、時間顯示、事件、下載（開始時間、檔名）、截圖檔名、逐字稿時間，以及即時畫面格子的時間，都以 DVR 時區顯示；時區與裝置不同時回放畫面顯示「時間以 DVR 時區（UTC+8）顯示」。注意 `Text(_:format:)` 的時區取自環境，須設 `.environment(\.timeZone, …)`。4 分割回放混用不同時區的 DVR 時，以選取格子的 DVR 為準。Mac 實體確認（TZ=Asia/Tokyo 啟動）；iPhone 只確認編譯。
* **異常輸入閃退修正（2026-12-19，1.7.1 已發佈，build 55）**：`SHFLFrame` 的 FILETIME 最高位元為 1 時 `Int64(ft)` 溢位當掉 → 改用 Double；`NVMSStream.parseFrame` 的「偏移,長度」為負數或過大時建立範圍當掉 → 視為無效；新增 `DVRHost`（整理主機名稱：去掉 scheme／路徑／IPv6 中括號、取出 Port，組網址時 IPv6 加中括號），`NVMSClient`／`NVMSStream`／`DVRConnection` 不再 `URL(string:)!`（原本輸入 `fe80::1` 或含空白的主機名稱會當掉）；Mac 與 iPhone 設備編輯畫面儲存前整理並驗證。`MalformedInputTests`（Mock）通過、Mac／iPhone 編譯成功；App 畫面與實體 DVR ⏳ 未實測。本版起第二台 Mac 也能發佈（Sparkle 私鑰與 Apple Development 憑證已匯入，Sparkle 工具可用 Xcode 抓下的 `SourcePackages/artifacts/sparkle/Sparkle/bin`）。
* **Mac 版改用 Apple Development 憑證簽章（2026-12-19，1.7 已發佈；測試用的 1.6.12 已刪除）**：原本臨時簽章（ad-hoc），鑰匙圈「分割區」以 cdhash 辨識 App，每次更新都要重新輸入鑰匙圈密碼。自簽憑證試過無效（非 Apple 發的憑證分割區仍是 cdhash）；改用 Apple ID 的 Apple Development 憑證（`CODE_SIGN_IDENTITY` 填憑證 SHA-1，團隊 P97GT4S4XG）後分割區為 `teamid:`，實測改版本號重編再開不再詢問。注意：①簽章內含 Apple ID 的 Email 與姓名（使用者同意）；②憑證 2027-10-31 到期，續期後名稱相同即可，SHA-1 要更新；③沒有這張憑證的人編譯時要加 `CODE_SIGN_IDENTITY=-`；④從 1.6.11 以前的版本更新上來會再問一次；⑤Sparkle 從臨時簽章的 1.6.11 更新到 1.6.12：✅ 使用者公司電腦實測正常、鑰匙圈只問一次。
* **空頻道自動略過（2026-12-19，1.6.11 已發佈）**：`DeviceModel` 連線時查 `queryChlsExistRec`；沒有錄影的頻道若主串流 5 秒無資料（`LiveTileController.mainStreamLimited`，由格子的 `reportsEmptyChannel` 回報）就記為空頻道，存在本機 UserDefaults（不同步）。Mac DVR 分割畫面與自動填入、iPhone 分割畫面與左右滑略過空頻道；兩邊側邊欄顯示灰色「無影像」，仍可點開或拖進自訂畫面。之後該頻道有錄影或主串流有畫面就自動取消。Mac 實體確認，iPhone 只確認編譯。
* **主串流沒資料時自動改子串流（2026-12-19，1.6.10 已發佈）**：外網 8083 那台 16 路 DVR 的第 13–16 路是沒接攝影機的空頻道，只有子串流（黑畫面＋OSD），主串流 `preview/open` 回 success 卻不送資料，1.6.9 預設主串流後這幾格一直「重新連線中／串流已結束」。（原先誤判為「主串流名額上限約 12 路」，1.6.10 的發佈說明也這樣寫；App 關閉時單獨測仍是 0 幀，16 路同開時 1–12 路全正常，已更正。）`LiveStreamPlayer` 改為：主串流開啟後 5 秒完全沒資料 → 視為名額已滿，該格改用子串流（`onMainStreamLimited`）；Mac 格子名稱旁顯示橘色「子」。重新整理版面或換頁時會再試主串流。iPhone 共用同一段邏輯（未加標示）。`dvrcli multilive／multiplayer` 加 `--main`、`--from`。CLI 與 Mac 除錯版實測可行；iPhone ⏳ 未實測。
* **1.6.5 已發佈（build 46）— Liquid Glass 規範修正（2026-11-28）**：依 liquid-glass 技能（部署 26.0、Xcode 27.2）檢查後修正高＋中優先 5 項：
  1. 不再玻璃疊玻璃：Mac 回放控制面板與 iPhone 橫放回放面板裡的播放鍵改 `.borderedProminent`；雲台面板的「預置點」改 `.bordered`，iPhone 工作表裡的雲台面板不畫自己的玻璃（`PTZPad(glassBackground: false)`）；側邊欄的更新提示改填色底。
  2. 玻璃上不用 `.secondary` 灰字（雲台面板的說明文字與圖示、更新提示）。
  3. 影片上的狀態與錯誤訊息（連線中、離線、重新連線、無法解碼、查詢錄影、播放結束、沒有錄影等）改用 `videoStatusBackground`（`.regularMaterial`＋固定深色），不再用玻璃。
  4. 影片上的名稱條（Mac 即時、回放 4 分割、iPhone 分割畫面）改 `videoLabelStyle`（55% 黑底白字）。
  5. 玻璃控制列（Mac 全螢幕回放上下列、雲台面板、iPhone 橫放控制列）改 `GlassEffectContainer`＋`.glassEffectTransition(.materialize)`，不再用透明度淡入淡出。
  * 驗證：Mac、iPhone 編譯通過；檢查工具只剩 4 處 iOS 27 淘汰寫法（低優先，未改）。Mac 測試模式截圖確認「查詢錄影中」改為深色材質底；名稱條與玻璃轉場在測試模式中看不到（不開影像、截圖不含玻璃），未實際確認。iPhone 模擬器系統未安裝（Xcode 27.2），未截圖。
  * 尚未處理：低優先 6–8（iOS 27 淘汰寫法、同心圓角、影片上改用 clear 玻璃）。

* **iPhone 左右滑切換攝影機（2026-11-26，使用者實機確認正常）**：`ZoomableVideo` 加 `onSwipe`：未放大時水平滑超過 60 pt（且明顯多於垂直）切換，滑動中畫面跟著移動、切換時輕震；放大時仍是平移；同一次觸控有捏合過不算；旁白提供「上一支／下一支攝影機」。單頻道即時在線上頻道間循環；回放在所有頻道間循環，從同一時間接著播（新頻道該時間無錄影時跳到下一段）。編譯通過；模擬器 iOS 執行環境不見了（Unavailable），未在模擬器測；使用者在 iPhone 實機確認切換正常。
  * 同時發現 Xcode Apple ID 在 11/18 登入後、11/23 前又被登出（11/18 也被登出過），自動續期 11/23 起失敗，App 11/25 過期；使用者 11/26 重新登入後手動安裝（描述檔 12/03 到期），並手動更新自動重裝的 last-install／profile-expires，避免排程用已提交舊版覆蓋。原因未明（同時期模擬器執行環境也消失，疑似清理工具）。
  * 2026-11-26 起使用者不再使用 Codex。

* **iPhone 設定畫面（2026-12-19，1.6.10 已發佈）**：首頁右上角齒輪 → `PhoneSettingsView`：「顯示進階功能」（`phone.advancedFeatures`）開啟後才出現「分割畫面使用流暢的子串流」（`phone.gridSubStream`），單頻道與回放的「流暢／高畫質」切換也只在進階功能開啟時顯示；未開啟一律主串流。另顯示版本。模擬器確認設定畫面、未開進階功能時單頻道不顯示畫質切換。
* **1.6.9（build 50，2026-12-19）— 預設高畫質**：使用者認為現在網速足夠，即時影像一律用主串流。Mac：`wantsMainStream` 未開進階功能時一律 true；進階功能新增「分割畫面使用流暢的子串流」（`gridSubStream`，預設關），開啟後才顯示「放大單一畫面時使用主串流」；逐支攝影機主／子串流、獨立視窗的串流選擇仍只在進階功能，獨立視窗預設主串流。iPhone：分割畫面、單頻道、回放預設主串流（單頻道與回放的「流暢／高畫質」切換保留，iPhone 沒有進階功能設定）。Mac 除錯版連區網那台 DVR 實測 16 路主串流：全部有畫面、約 11 Mbps、CPU 約 25%；其他 DVR（遠端主串流低幀率的那台）與 iPhone 16 路主串流未實測。
* **1.6.8（build 49，2026-12-19）— 串流保留區套用到 Mac、回放跨日**：`LiveStreamPool` 移到 `mac/Shared`，改為只接手閒置（已放開、保留 4 秒內）的串流，同一支攝影機同時在兩處顯示時各用各的。Mac `VideoTile` 改向保留區借串流：縮回分割畫面、換頁、換格子在 4 秒內回來直接接上；放大單一畫面時先借剛放開的子碼流顯示（`acquireIdle`），主碼流出畫面再換過去；新格子先等 80 ms 讓舊格子把串流還回。Mac 回放播過午夜（或倒退跨日）日期自動換過去、不中斷（`followDay`，先把 `lastStart` 記成新日期），起播不早於當天 00:00。Mac 除錯版實測（computer use）：放大立即有畫面、快速放大再縮回 16 格全部直接接上、回放正常；放大超過約 4 秒再縮回時其他格子會重新載入（保留時間刻意短，DVR 連線數有限）；跨日未實測。iPhone 模擬器確認換頁回來直接接上。發佈附未簽章 IPA（需自行用 Sideloadly 簽名）。
* **iPhone Duo 模擬器測試後修正（2026-12-19，模擬器確認，使用者實機確認正常）**：使用者裝好 iOS 27.3 模擬器執行環境後，在 iPhone Duo 模擬器連實體 DVR 測試。修正：結束全畫面後左側清單不回來（全畫面／橫放強制 `.detailOnly` 時不記錄系統寫回的值）；「結束全畫面」改為 `FullScreenExitButton`，有右側欄（Duo 狀態列那一欄）時放進去、位置同返回鍵；分欄時從分割畫面推入的單頻道仍列頻道清單（改看 `horizontalSizeClass`，推入的畫面拿不到外層環境值）；內螢幕選攝影機後摺疊按返回直接回首頁（摺疊時改成「分割畫面 → 這支攝影機」）。使用者選的建議：左側標出右側正在看的攝影機（`PhoneNav.watching`，眼睛／回放圖示，左右滑跟著移動）；分欄時分割畫面最小格寬 120 pt，16 路 4×4 一頁（內螢幕約 951×669 pt，右側約 547 pt）；（分欄單頻道雲台放影像下方、跨日時間加日期兩項試做後依使用者意見撤回）。回放跨日：播放時間跨過午夜（往後或倒退）日期直接換過去，只重新載入錄影範圍、影像不中斷（`followedDay`）；起播時間不早於當天 00:00（錄影段從前一天開始時從 00:00 播）。跨日自動換日未在畫面上實測。IPA：`mac/build/ipa/DVRViewerPhone-1.6.7-48-跨日切換.ipa`。
* **iPhone Duo 改用 NavigationSplitView＋串流保留區＋全畫面控制列不擋影像（2026-12-18，使用者實機確認正常）**：使用者回報上一版摺疊／展開都會重新載入（兩套畫面硬換算）。依 Apple iPhone Duo 說明（Tech Talk「Prepare your app for iPhone Duo」、開發者論壇）：NavigationSplitView 會依姿態自動收合／並排，導覽狀態由系統保留。首頁改為單一 `NavigationSplitView`（窄：DVR 清單→分割畫面；寬：左側所有攝影機），共用 `PhoneNav.selection／path`，刪除 `WideRootView` 與換算程式。即時串流改由 `LiveStreamPool` 持有（View 借用，放開後保留 4 秒，分割小格與單頻道分開），畫面重建時直接接手不重連；回放畫面若因版面改變重建，沿用原本攝影機與時間（`PhoneNav.note(sizeClass:)` 記錄寬度類別改變）。全畫面：導覽列一律隱藏、右上角結束按鈕；影像下方有 ≥120 pt 時控制列放影像下方（Duo 展開時），不夠才疊在影像上。Xcode 的 App Resizability 說明已由使用者匯出，但本工作階段未載入，未使用。使用者以 Sideloadly 安裝後實機確認摺疊／展開不再重新載入、全畫面不擋影像。IPA：`mac/build/ipa/DVRViewerPhone-1.6.7-48-官方分欄.ipa`。
* **iPhone Duo 摺疊／展開停在同一畫面＋全畫面（2026-12-18，使用者確認可用，但摺疊／展開會重新載入、全畫面控制列擋住影像；已由下一項取代）**：新增 `PhoneNav`（單欄路徑、分欄選取與路徑放在同一處），`PhoneRoute` 加 `.device`，版面改變時先換算再切換：分割畫面↔左側「所有畫面」、單頻道↔左側選該攝影機、回放保留並從同一時間接著播（回放回報時間，換算後 `initialResume` 載入當天並接續）；左右滑切換過的攝影機也會帶過去。全畫面：單頻道與回放在導覽列加「全畫面」（套用原本橫放的全螢幕版面，點一下顯示／隱藏控制，導覽列按鈕結束）；分割畫面隱藏導覽列與狀態列、右上角留結束按鈕；分欄時一併收起左側清單；換到別的畫面自動結束。只確認編譯（Xcode 的 CoreSimulator 版本過舊，模擬器停用）。IPA：`mac/build/ipa/DVRViewerPhone-1.6.7-48-同步與全畫面.ipa`。
* **iPhone Duo 展開內螢幕：類似電腦版的左右分欄（2026-12-07，使用者實機確認正常）**：可用區域寬 ≥ 700 pt 且高 ≥ 500 pt 時（展開約 951×669；一般 iPhone 橫放高度不足，維持單欄），首頁改為 `WideRootView`：左側 300 pt 列出所有 DVR（狀態點、在線數、「…」選單可編輯／重新連線／刪除）與每一支攝影機，每台 DVR 有「所有畫面」；右側顯示該 DVR 的分割畫面或單一攝影機，可再進回放。單頻道左右滑時左側選取跟著移動；分欄時單頻道頁不再列頻道清單（`phoneSplitLayout`）。左上角按鈕可隱藏側邊欄。不用 NavigationSplitView（在 iPhone 可能依尺寸類別收成單欄）。模擬器 iOS 執行環境仍不在，未在模擬器測；使用者以 Sideloadly 安裝後實機確認正常。已匯出 `mac/build/ipa/DVRViewerPhone-1.6.7-48-分欄版面.ipa`。
* **改用 Sideloadly 安裝 iPhone 版（2026-12-04）**：使用者發現 Xcode 的 Apple ID 被登出，是因為其他 App 用 Sideloadly 簽章。改為匯出未簽章 IPA（`xcodebuild archive` Release、`CODE_SIGNING_ALLOWED=NO`，Payload 打包）放在 `mac/build/ipa/`，由使用者用 Sideloadly 安裝。自動重裝排程已停用：`launchctl bootout` 並把 plist 改名為 `local.dvrviewer.phone-autoinstall.plist.disabled`（要恢復時改回原名並 `launchctl bootstrap gui/$(id -u)`）。
* **iPhone 自動重裝修正（2026-11-18）**：iPhone App 在 11/15 左右過期。原因：① Xcode 的 Apple ID 被登出（`DVTDeveloperAccountManagerAppleIDLists` 為空，xcodebuild 回報 No Accounts），無法產生新描述檔；② 腳本只看「上次安裝滿 5 天」，但 App 實際到期看描述檔建立日（重裝可能沿用舊描述檔）。`tools/iphone-autoinstall.sh` 改為：依描述檔到期前 2 天或安裝滿 5 天（取較早）續期，安裝後記錄 `profile-expires`；編出的描述檔剩不到 3 天時刪掉本機那份 `local.dvrviewer.phone` 描述檔重新產生；Xcode 未登入時通知「請到設定 → Accounts 登入」（一天一次）。使用者重新登入後已重裝（描述檔 11/25 到期，下次自動續期約 11/23）。

* **1.6.4 已發佈（build 45）— 介面規範修正：Mac 與 iPhone 高優先項目（2026-11-17）**：依 ehmo/platform-design-skills 的 macOS／iOS 規範與 UI UX Pro Max 手機清單檢查（Mac 照 Apple 規範、iPhone 用 UUPM＋iOS 規範，使用者同意此分工）。
  * Mac：新增「播放」選單（`PlaybackActions` 經 `focusedSceneValue` 提供；單鍵快捷鍵寫在名稱裡，⌘D、⌥⌘S 設在選單）；「檔案 → 加入 DVR…」⌘N（取代開新主視窗；主視窗關著時先打開）；`SidebarCommands`（⌃⌘S）；「輔助說明」連到 README；「畫面」選單加選取格子的聲音（⌥⌘A）、截圖（⌥⌘S）、雲台（⌥⌘T）；格子右鍵選單補上聲音、截圖、雲台、重設縮放；分割畫面方向鍵移動選取格子；側邊欄改成可選取的清單（方向鍵、Return 開啟，旁白讀成按鈕）；圖示按鈕加旁白名稱。
  * iPhone：DVR 清單在輔助使用大字級時改上下排列（模擬器確認圖示不再壓字）；聲音按鈕約 44 點；分割畫面工具列加上一頁／下一頁（模擬器確認可換頁）；旁白開啟時橫放控制列固定顯示。
  * 共用：雲台面板按鍵可用旁白操作（啟動時轉約半秒後停止）。
  * 驗證：Mac、iPhone 編譯通過；iPhone 以 iPhone Duo 模擬器實測上述兩項。Mac 選單結構已讀出確認，但驗證時螢幕鎖定、主視窗不是前景，選單項目是否正確啟用、右鍵選單與方向鍵**未實際操作**。
  * 尚未處理：兩份清單的中、低優先項目（Mac 7–12、iPhone 5–9）。

* **1.6.3 已發佈（build 44）— 程式審查修正（2026-11-15）**：密碼錯誤停止自動重試（`credentialsRejected`／`passwordRejected`）、`reqLogin` 逾時不送密碼、重新登入以連線物件協調、私有協定同頻道共用串流（`LiveKey` 頻道＋類型）、同步移除保留鑰匙圈密碼。新增 `dvrcli sharetest`、`logintest`（只能對本機假 DVR）。第二批（第 6–10 項）：同步檔背景讀取、連線失敗關閉連線、`State.undecodable` 無法解碼提示、私有協定登入被拒第二次即停止、WebSocket 建立逾時、訊息長度上限、`channelOrder` 重複不當掉。驗證見 `docs/test-results.md` 最後一節。

* ✅ **iPhone 雙指放大畫面（2026-11-13，使用者在 iPhone 確認操作順手）**：`mac/DVRViewerPhone/Views/ZoomableVideo.swift`，單頻道即時與回放頁使用。1–8 倍數位縮放、以手指位置為中心、放大後單指拖曳平移（不出界）、點兩下放大 2.5 倍／還原、左上角倍率按鈕點一下還原；切換頻道時還原。iPhone Duo 模擬器確認捏合、平移、還原；點兩下未能在模擬器測（連點送不出）。

* **1.6.2 已發佈（build 43）**：截圖儲存位置可自選（UserDefaults `snapshotFolderPath`；資料夾不存在或不可寫時退回「圖片／DVR Viewer」並在設定頁提示）。

* **iPhone 自動重裝（2026-11-08）**：`tools/iphone-autoinstall.sh` ＋ launchd `~/Library/LaunchAgents/local.dvrviewer.phone-autoinstall.plist`（每 30 分鐘）。上次成功安裝滿 5 天、iPhone 在線且解鎖時，用已提交版本（git archive HEAD）編譯並以 devicectl 安裝，成功／編譯失敗發通知。iPhone UDID 存在本機 `~/Library/Application Support/DVRViewerPhoneAuto/device-id`，不進 repo。紀錄 `~/Library/Logs/DVRViewerPhoneAuto.log`。

* **iPhone 版跟上 1.6（2026-11-08，已裝到使用者 iPhone）**：共用 DVRKit 已含舊韌體 nonce 登入、私有協定加密登入與關鍵幀解密、登入剩餘次數；`PTZPad.swift` 移到 `mac/Shared/`（iOS 按鍵 50 pt），單頻道頁右上角雲台按鈕開半高工作表。iPhone 編譯通過（未簽章）；無模擬器，畫面未驗證。區網搜尋 iPhone 不做（多播權限）。

* **1.6.1 已發佈（build 42）**：自訂畫面同一支攝影機只能在一格（`AppStore.slots` didSet 去重複、`assign` 已在別格時對調）。原因：兩格開同一路串流，DVR 會踢掉舊的，兩格輪流斷線（私有協定的接收端也是同頻道只送給最新任務）。未處理：獨立攝影機視窗與主畫面同時開同一支，理論上也會衝突。

* **1.6 已發佈（build 41）**：1.5.7 測試版 1–8（分支 `beta/lan-discovery`）併入 main：區網搜尋 DVR、舊韌體 nonce 登入、私有協定加密登入與關鍵幀 AES 解密、登入剩餘次數與 5 分鐘不重試、雲台控制。測試版預先發行已刪除。已知：iPhone 無區網搜尋；雲台方向轉動未在實體雲台驗證（使用者那台只能變焦）；那台子串流時間戳不準。

* **1.5.7 測試版 8（build 40，`v1.5.7-beta8`）**：變焦方向對調（照網頁）、對焦改「近／遠」文字。

* **1.5.7 測試版 7（build 39，`v1.5.7-beta7`）— 雲台控制**：`DVRConnection.ptzMove／ptzPresets／ptzGoToPreset／ptzChannelIds`、`PTZPad.swift`；放大畫面時滑鼠移上去出現雲台按鈕。`dvrcli ptz`（唯讀）／`ptz move`。實際轉動待使用者確認。

* **1.5.7 測試版 6（build 38，`v1.5.7-beta6`）— 加密關鍵幀解密**：加密韌體的關鍵幀影像資料開頭 128 bytes 為 AES-128-ECB，金鑰是私有協定登入回覆 @68 的 16 bytes。使用者那台以 dvrcli 實測即時與回放皆可解碼；App 介面待確認。

* **1.5.7 測試版 5（build 37，`v1.5.7-beta5`）**：加密韌體私有協定回覆類型為 0x0A（不是 0x06），統一處理。使用者那台待確認；影像訊框可能加密（見 test-results）。

* **1.5.7 測試版 4（build 36，`v1.5.7-beta4`）— 私有協定加密登入**：較新韌體連影像服務 Port 時 "head" 帶加密旗標與亂數，登入要送 SHA1(MD5大寫+亂數)、帳號 XOR；`TVTPrivateClient.loginPayload`。私有協定登入被拒後 5 分鐘不重試。現有兩台回歸通過；使用者那台待確認。

* **1.5.7 測試版 3（build 35，`v1.5.7-beta3`）**：測試版 2 在使用者那台登入後第一個查詢 Session 失效；改沿用 reqLogin 的 sessionId（doLogin 的備用）並加診斷訊息。區網搜尋已實體確認可用。

* **1.5.7 測試版 2（build 34，`v1.5.7-beta2`）— 舊韌體 nonce 登入**：`NVMSClient.login()` 先試 `reqLogin`，有 nonce 就送 SHA1(MD5大寫+nonce) 大寫雜湊並在之後每個請求帶 `<token>`；不支援就沿用 Base64。現有兩台實體回歸通過；使用者區網那台待確認。

* **1.5.7 測試版（build 33，GitHub 預先發行 `v1.5.7-beta1`、分支 `beta/lan-discovery`，未更新 appcast）— 區網搜尋 DVR**：新增 DVR 視窗加「搜尋區網中的 DVR」，用 TVT 原廠搜尋（234.55.55.55／.56:23456）＋ONVIF WS-Discovery，點結果帶入 IP、網頁 Port、影像服務 Port。`DVRKit/LANDiscovery.swift`、`dvrcli discover`。Mock 與本機假 DVR 驗證通過；**實體 DVR 未驗證**（Port 位元組順序待確認）。正式版請用 build ≥ 34。iPhone 無多播權限，不做。

* **未發佈 — 整晚穩定性測試與斷網誤判修正（2026-11-05）**：新增 `dvrcli soak`（長時間穩定性測試，只記數字）。兩台 DVR 各 4 路跑 14 小時：記憶體無增長、兩次網路中斷都自動接回。修正網路中斷被誤判為「同時影像連線已達上限」（會跳設定提示、上限被永久調低）：`DVRConnection.openLive` 判定上限前先確認網頁 API 有回應；WebSocket 全關後重設上限。已用本機轉發模擬斷網驗證。細節見 `docs/test-results.md`。

* **1.5.5 已發佈（build 31）— 開啟 App 時檢查更新＋左下角提示**：開啟後 3 秒背景檢查（設定可關）；用 Sparkle 溫和提醒（`supportsGentleScheduledUpdateReminders`、`standardUserDriverShouldHandleShowingScheduledUpdate` 回 false），發現新版時在側邊欄左下角顯示「有新版本 X」，點一下打開標準更新視窗。手動「檢查更新…」仍直接顯示標準視窗。

* **1.5.4 已發佈（build 30）— 放大單一畫面預設用主串流；自動更新改回 Sparkle 標準介面**（`SPUStandardUpdaterController`，移除自訂 DVRUserDriver／UpdateWindow、開啟時強制檢查與更新後提示）：`useMainStreamWhenEnlarged` 預設開啟（未設定過者套用預設），未開進階功能也套用；開關仍在「進階功能」內（預設開）。進階功能仍可逐支攝影機指定主／子串流。

* **回放日期選擇器（1.5.3／build 29）**：日期按鈕改開較大的月曆，可直接選年／月、點日期後套用並收起；保留前後一天與今天。日期區上下滾動可切換月份，觸控板累積位移且忽略慣性，避免連續跳月；只瀏覽月份不查錄影。Mac 編譯及離線日期／版面檢查通過，使用者已確認 Magic Mouse 可換月並同意打包；換月已加入 0.2 秒滑動過場。

* **1.5.2（build 28，2026-11-03）**：回放音訊移除內容猜編碼（指定片段確認誤切 μ-law），時間軸縮放與播放時間顯示拆成獨立 View／狀態，避免整頁高頻更新；逐格／非 1× 時清空殘留音訊。第二次時間軸修正：移除控制列 `ViewThatFits` 的兩套選單，改成依可用寬度只建立一套工具列；已實際操作確認播放中及暫停時選跨度、放大按鈕狀態正確，使用者已確認縮放「超順暢」，並確認聲音正常，兩項修正均通過使用者驗收。驗證與待確認項目見 `docs/test-results.md` 最後兩節。

* **iPhone 版（試作 ①–④ 完成，已在 iPhone 實機驗證）**：計畫 ① DVRKit 支援 iOS → ② 新增 iPhone App 最小版（加入 DVR、頻道清單、單頻道即時影像）→ ③ 手機介面（4 分割、全螢幕、橫放、回放時間軸、事件、下載存到照片／檔案）→ ④ 平台差異（無 Sparkle 改 TestFlight／Xcode 安裝、Info.plist 開放 HTTP 與區域網路權限、切背景後自動重連）。
  * ✅ ①（2026-10-31）：Package 加 `.iOS(.v26)`；macOS 專屬的 `XMLDocument` 改為跨平台 `DVRXMLElement`（`XMLParser`）；`AudioPlayer` 在 iOS 設定 `AVAudioSession`（.playback）。iOS 編譯成功、macOS 測試與 App 編譯通過、dvrcli 對實體 DVR 結果不變。**尚未在 iPhone 實機執行。**
  * ✅ ②（2026-10-31，**使用者已在 iPhone 實機確認即時影像**）：同一個 Xcode 專案新增 target `DVRViewerPhone`（`mac/DVRViewerPhone/`，Bundle ID `local.dvrviewer.phone`，Personal Team 自動簽章）。Mac 與 iPhone 共用的檔案移到 `mac/Shared/`（DeviceConfig、DeviceModel、KeychainStore、VideoRenderer、PlayerControllers；`VideoSurface` 以 `#if os` 分 NSView／UIView）。畫面：DVR 清單（滑動編輯／刪除）→ 加入 DVR（測試登入後才儲存）→ 頻道清單（離線頻道不可點）→ 單頻道即時影像（流暢／高畫質、聲音、直放 16:9、橫放全螢幕點一下顯示控制、觀看時不自動鎖定）。iPhone 實機編譯、簽章、安裝成功；使用者在 iPhone 信任開發者後，加入 DVR 並看到即時影像。
    * 免費 Personal Team 簽章 7 天到期，到期後需重新從 Xcode 安裝。
    * 這台 Mac 未安裝 iOS 模擬器執行環境（約 8 GB），目前直接用實機測試。
    * ~~App 圖示沿用 Mac 版~~：④ 已換成 iOS 專用圖示。
  * ✅ ③（2026-10-31，**使用者已在 iPhone 實機確認全部正常**）：
    * DVR 頁改為 4 分割即時影像（左右滑換頁；只有目前頁且畫面在最上層時連線，使用子碼流）；點一下放大（單頻道頁），長按選單可進回放。單頻道頁被回放頁蓋住時停止串流。
    * 回放頁（單頻道）：時間軸手指拖曳／點一下跳轉／雙指縮放；倒退・前進 10 秒、倍速 0.5–16×、畫質、聲音；日期前後一天＋日曆；這天沒錄影時提供最近有錄影的日期；橫放全螢幕。
    * 事件清單（底部面板）：類型篩選，點一下跳到該時間。
    * 下載：選開始時間與長度（30 秒–30 分）→ `RecordingExporter` 存成 MP4（暫存資料夾）→「儲存到照片」（只要求加入權限）或分享／存到「檔案」；關閉面板時刪除暫存檔。
    * 時間軸繪製抽到 `mac/Shared/TimelineStyle.swift`，Mac 版 `RecordTimeline` 改為呼叫共用程式（Mac App 重新編譯通過，外觀邏輯未改）。
  * ✅ ④（2026-10-31，**使用者已在 iPhone 實機確認全部正常**）：
    * 切到背景：所有設備斷線、畫面停止串流（`.inactive` 如控制中心不中斷）；回到前景：每台設備 `reconnect()` 換新連線，以連線為鍵的即時／回放畫面自動重新開始。
    * 回放：同一天重新載入錄影範圍時，從原本播放的時間接著播（背景回來、斷線重連都適用）。
    * 下載改用獨立連線＋`beginBackgroundTask`（約 30 秒），短暫切到其他 App 不中斷。
    * iOS 專用圖示：依 Mac 圖示構圖與配色重畫成 1024 滿版、無透明（產生腳本未提交，若要修改可重畫）。
  * ✅ iPhone Duo 版面最佳化（2026-10-31，使用者已確認展開時正常）：iPhone Duo 展開時約 951×669 pt（狀態列在右側直排）。
    * 分割數改為依螢幕大小自動決定：格寬 ≥ 180 pt 時一頁放最多頻道（上限 16）。模擬器展開時 4×4 一頁看完 16 路；摺疊（約 466 pt 寬）預估 2×4。右上角選單可手動選 單一／4／6／9／16 分割。
    * 回放頁寬螢幕（寬 > 高 × 1.15）版面：影像放最大，時間軸下方一列放 日期｜倒退・播放・前進｜時間・倍速・聲音；影像面積約為原本 2 倍。
    * 模擬器 16 路同時播：13 路很快出畫面；Camera8、13 黑畫面、Camera11 條紋（是否為攝影機本身狀況未確認）。
  * ✅ iPhone Duo 外螢幕（摺疊，約 466×678 pt）最佳化（2026-10-31，使用者已確認功能正常）：
    * 自動分割在外螢幕為 2×5（一頁 10 路）；移除底部頁碼點（右上角已有「1／2」），空間全給畫面。
    * 單頻道：影像下方空間足夠時列出同一台 DVR 的頻道（只有名稱，不播影像），點一下切換；目前頻道以藍色底標示。
    * 回放：直放版面把時間併到日期列；剩餘高度足夠時事件清單直接列在下方（點一下跳轉），工具列的「事件」按鈕隱藏。模擬器只有全天連續錄影的 DVR，有事件時的清單外觀未在模擬器確認。
    * 先前模擬器 Camera8 黑畫面，之後恢復正常（攝影機本身暫時狀況）。
  * ✅ 修正（2026-11-01，使用者已確認）：
    * 分割畫面攝影機名稱與影像錯亂（只有 8083）：**真正原因是設定**。iPhone 上 8083 的影像服務 Port 用了預設 6036，但同一個外網 IP 的 6036 是 **8082 那台 DVR**（8083 對應 6033，見 protocol-analysis §0）。8083 超過 WebSocket 上限（6 條）的格子改走私有協定時連到 8082，帳號相同可登入、頻道編號也相同，於是顯示別台的攝影機。Mac 版設定為 6033，不受影響。
      * DVRKit 防護：私有協定登入回應含設備序號，須與網頁 API 的 `sn` 一致，否則拒絕使用並回報「影像服務 Port … 連到的是另一台設備」。dvrcli 實測：8083+6033 正常、8083+6036 拒絕、8082+6036 正常（新增 `dvrcli … privid --service-port P`）。
      * iPhone：格子顯示「影像服務 Port 設定錯誤」（模擬器確認：8083 前 6 路正常，其餘 4 路顯示提示而非 8082 畫面）；編輯畫面說明改寫。
      * 另外仍保留：格子改以頻道 ID 識別（版面改變時重建播放器）。
      * ✅ 使用者把 8083 的影像服務 Port 改成 6033 後，iPhone 與模擬器 16 路全部正確（2026-11-01）。
    * 首頁「編輯」後點設備沒反應：編輯模式下連結會被停用。改為編輯模式點設備打開「編輯 DVR」，並加上左側刪除鈕（模擬器確認）。
  * 之後可做：多台 DVR 的自訂 4 分割、回放 4 分割、TestFlight 發佈（需付費 Apple Developer Program）。

* **1.5.1 已發佈（build 27）— 逐字稿潤飾、移除 Beta**：`TranscriptPolisher`（Apple Intelligence 校對錯字／標點，一句對一句，參考用），面板切換原始／潤飾後；dvrcli `--polish`。Whisper 試做後放棄。
* **1.5 已發佈（build 26）— 錄影逐字稿 Beta**：DVRKit `RecordingTranscriber`（回放串流取聲音 → SpeechTranscriber zh_TW，以錄影時間為辨識起點）、`TranscriptSummarizer`（FoundationModels）；回放頁右側「逐字稿」面板（T）；dvrcli `transcribe`（只印統計）。UI 標示 Beta：使用者要求更多實際資料測試後再拿掉。
* **1.4.3 已發佈（build 25）**：全螢幕改用 `windowToolbarFullScreenVisibility(.onHover)`，不再移除工具列；版面自動測試（Debug，`DVRVIEWER_UITEST`）驗證進出全螢幕版面正確。
* **1.4.2 已發佈（build 24）**：全螢幕進出改為等動畫完成才切換介面、隱藏介面時延伸到頂端；待使用者確認。
* **1.4.1 已發佈（build 23）**：修正切換分割數後版面跑掉（VideoSurface 圖層隨 frame 同步、即時分割改用 VStack／HStack）；待使用者確認。
* **1.4 已發佈（build 22）**：全螢幕隱藏介面（`store.immersive`、`ImmersiveSupport.swift`）。
* **1.3.2 已發佈（build 21）**：主視窗出現時一律靜音；設定新增「開啟時回到上次使用的畫面」（`restoreLastPosition`，預設開）。
* **1.3.1 已發佈（build 20）**：修正放大畫面時私有協定串流被舊格子關閉而中斷（TVTPrivateClient 接收端記下任務 GUID）；dvrcli `overlap` 驗證。
* **1.3 已發佈（build 19）**：錄影回放支援拖放攝影機（4 分割拖到格子／互換、單格拖入切換）。
* **1.2 已發佈（build 18）— 影像服務 Port 自動帶入**：登入後以 `queryUPnPCfg` 讀取 DVR 自己設定的 SERVICE Port；設定為預設（nil＝6036）時連線直接改用並存回設定，設備編輯畫面「測試並儲存」也會自動帶入。已自訂的 Port 不覆蓋（路由器非同號轉發時仍可手動填）。
* **1.1 已發佈（build 17）**：回放頁「事件」清單（移動偵測等，來源為錄影區段的非排程類型＋有權限時的系統日誌）；時間軸標記下載範圍（I／O、Shift＋拖曳），「下載」帶入精確到秒的範圍；單格回放介面不遮畫面、控制列播放鍵置中。dvrcli `events` 已對實體 DVR 驗證；App 介面使用者已確認；系統日誌合併未驗證。

* ~~appcast 改放 GitHub Releases 附件~~：✅ 0.8 完成（SUFeedURL＝releases/latest/download/appcast.xml；repo 根目錄 appcast.xml 仍需更新給 0.7.2 以前的版本）。
* 待使用者實際使用確認：16 路同時播（8083）、拖曳頻道、點選不延遲、讀取卡住自動恢復、鑰匙圈更新後只問一次、超過上限提示。
* 之後可做：自動輪播、全螢幕監看模式、多路同步回放、移動偵測事件清單。

### 多路同步回放（2026-10-31，步驟 ①②③ 已實作，④ 未做）

* **介面**：回放頁加 1／4／9 分割（同一台 DVR 選多支）；一條共用時間軸（拖曳、暫停、倍速、±10 秒全部一起）；時間軸顯示所選攝影機錄影範圍的合併；某格該時間無錄影顯示「無錄影」；聲音只播選取的格子；雙擊放大。
* **同步**：各播放器改用共用「回放時鐘」（目前每個 PlaybackStreamPlayer 各自依 FILETIME 控速）：超前的等待、落後的跳幀追上；暫停＝時鐘停止且停止 refresh_play_index 回報（DVR 自動停送）；拖曳＝全部從新時間重開（現有 seek 流程）；>4× 沿用 key_frame 模式。
* **DVR 限制**：8083 `playbackMaxWin`=8、WebSocket 約 6 條（與即時共用，切到回放時即時已關閉）→ 4 分割可行；9 分割需比照即時，超過上限改走私有協定（`openPlayback` 目前沒有此切換）。8082 全走同一條私有協定，單路下載約 14 倍速，4 路頻寬充裕。
* **步驟**：① dvrcli 加「同時回放 4 路」實測兩台 DVR（改動小，先做）② DVRKit 共用時鐘 ③ 回放頁多格＋共用時間軸＋合併錄影範圍 ④ 回放的連線上限切換（9 分割才需要）。工作量約為「多支下載」的 3–4 倍。

## Phase 1：研究與協定驗證 — ✅ 完成

- [x] 環境檢查、SuperLive Plus 靜態字串研究、2BAD/tvt 研究、A/B/C/D 分類
- [x] 分析工具（slp-watch、capture、pcap_analyze、dvr_probe、dvr-credentials）與 Mock 測試
- [x] 外網探測：6036（TVT `head`）、8083（DVR 網頁）開啟；554/ONVIF 不可用
- [x] **關鍵發現**：DVR 網頁（NVMS-9000）使用 HTTP XML + WebSocket（wasm 播放器），前端 JS 可讀 → 完整協定
- [ ] ~~SuperLive Plus 封包 A–D~~：暫不需要（若日後要用 6036 私有協定再做）

## Phase 2：原生通訊原型 — 進行中

`mac/Packages/DVRKit`（Swift Package）＋ `dvrcli` 命令列：

- [x] NVMSClient：doLogin/doLogout、系統能力、基本設定、時間、頻道、在線、錄影日期、錄影區段
- [x] NVMSStream：WebSocket 連線、preview/playback open/close、refresh_play_index、SHFL 訊框解析
- [x] 實體驗證 1–5、7、8（見 test-results）
- [x] SHFLFrame 解析、VideoDecoder（VideoToolbox，H.265/H.264，硬體）、Snapshot（JPEG + 亮度統計）
- [x] `dvrcli decode`（離線）與 `dvrcli snapshot`（即時）實體驗證
- [x] DVRConnection（登入去重、Session 失效自動重登）、LiveStreamPlayer（自動重連、主子串流切換）、PlaybackStreamPlayer（控速、暫停、倍速、關鍵幀模式、跳轉、逐格）
- [x] `dvrcli playertest live|playback` 實體驗證播放器控制（見 test-results）
- [x] 錄影下載：RecordingExporter（快速回放 → AVAssetWriter passthrough → MP4；壓縮 >3 秒空檔；可取消）；`dvrcli export` 實體驗證
- [ ] 主串流低幀率原因（可能是 DVR 遠端限制）
- [ ] Session 逾時自動重登

## Phase 3：正式 macOS 專案 — 進行中

`mac/DVRViewer.xcodeproj`（Xcode 16+ 資料夾同步群組，新增檔案不需改專案檔）＋ `mac/DVRViewer/`：

- [x] 設備管理：新增／編輯／移除、儲存前實際登入測試、Keychain 密碼、自動連線與重連、30 秒保活與在線狀態
- [x] 側邊欄（NavigationSplitView）：設備狀態、頻道清單、自訂名稱、拖曳排序、右鍵選單、每台 DVR 可收合（記憶狀態；全部收合／展開）
- [x] Live View：1/4/9/16 分割、點選或拖放頻道、雙擊放大、主／子串流、畫面比例、數位縮放（捏合＋拖曳）、截圖、離線／重連提示、版面記憶
- [x] 獨立攝影機視窗（多視窗、第二螢幕、可置頂）
- [x] Playback：日期、拖曳式時間軸（播放位置固定在中央紅線；拖曳／觸控板滑動平移後跳轉；捏合、滾輪、⌘±、選單縮放 24 小時→1 分鐘，刻度最細 5 秒；單擊跳轉；空白處跳到下一段）、播放／暫停、±10 秒、逐格、0.5–16 倍速、主／子串流、截圖
- [x] 鍵盤：⌘1–⌘4 分割、⌘↩ 放大、⌥⌘L／⌥⌘P 切換模式、空白鍵播放、←→ ±10 秒、. 逐格、⌘＋／⌘－ 時間軸縮放、Delete 從即時畫面移除選取格（僅即時畫面有焦點時，不攔截輸入框）
- [x] 回放當天無錄影：提示並提供前後最接近有錄影的日期按鈕（舊韌體 536870942 視為無錄影）
- [x] 設定頁（主串流偏好、截圖位置、安全說明）
- [x] 使用者實機確認：Live／Playback 畫面正常（2026-10-31）
- [x] 偵測 DVR 韌體是否支援 WebSocket 串流，不支援時顯示說明（第二台 DVR，8082）
- [x] **TVT 私有協定（6036）**：舊韌體 DVR 的即時與回放（DVRKit TVTPrivateClient；App 自動選擇傳輸方式；設備設定新增「影像服務 Port」）
- [x] 錄影下載（Export）：回放畫面「下載」按鈕（⌘D）→ 選擇開始時間／長度（1–60 分或自訂）／子主串流／儲存位置（預設 ~/Movies/DVR Viewer）；背景下載、工具列進度、取消、開啟／在 Finder 顯示
- [x] 聲音：G.711 A-law 解碼 + AVAudioEngine；即時畫面同時一格出聲（喇叭按鈕）、回放 1× 出聲與音量；WebSocket DVR 已驗證
- [x] 私有協定（舊韌體）聲音：即時 0x501／0x502、回放 0x803 @84=3（第三台 DVR 實測）
- [x] Sparkle 2.10.0 自動更新（appcast：repo 根目錄 `appcast.xml`；EdDSA 私鑰在開發者鑰匙圈 `local.dvrviewer.app`；`tools/release.sh` 發佈流程）、改以 DMG 發佈
- [x] 錄影下載含聲音：G.711 → PCM → AAC（8 kHz 單聲道），聲音晚到時先暫存影像（最多 8 秒）再決定是否建聲音軌；交錯寫入、補靜音避免 AVAssetWriter 互等卡死
- [x] 最低版本改為 macOS 26（App 與 DVRKit；Package tools 6.2）
- [x] 下載預設存到「下載項目」；下載視窗不再顯示清單，開始後關閉並有圖示以弧線飛到右上角下載按鈕（類似 Safari），按鈕彈跳
- [x] 開啟 App 時自動在背景檢查更新（SUEnableAutomaticChecks=YES、啟動 3 秒後 checkForUpdatesInBackground；設定頁可關閉）
- [x] 回放與下載固定主串流（移除子／主切換；實測 8083 主串流回放 8 fps、下載正常；私有協定回放本來就不分）
- [x] 介面 Liquid Glass：回放影像滿版＋浮動玻璃面板（上方頻道／日期、下方時間軸與控制）、畫面格玻璃名稱列與玻璃圓形按鈕（GlassEffectContainer）、玻璃狀態提示與 toast、主要按鈕 glassProminent
- [x] 多頻道同步回放（4 分割）、錄影書籤（三平台，2026-12-28）
- [x] App 圖示（程式繪製：攝影機＋錄影燈＋時間軸）、Release 打包 **v0.1**（arm64、ad-hoc 簽章、未公證）→ GitHub Release
## Phase 4：整合與優化 — 未開始

## 重要技術決策

| 日期 | 決策 | 理由 |
|---|---|---|
| 2026-10-30 | 分析工具用 Python 標準函式庫，不安裝 Wireshark | 不需管理員權限、可內建遮蔽 |
| 2026-10-30 | 不解密、不注入 SuperLive Plus | 安全原則 |
| 2026-10-30 | 不使用 Linux .so / VM 方案 | 違反原生直連原則 |
| 2026-10-31 | **採用 NVMS-9000 Web API（HTTP XML + WebSocket，:8083）為唯一通訊協定** | 實體驗證可用；協定由 DVR 自帶 JS 公開；RTSP/ONVIF 外網不可用；6036 私有協定需逆向，不必要 |
| 2026-10-31 | dvrcli 開發階段用 `/usr/bin/security` 讀 Keychain | 避免未簽章 CLI 觸發 Keychain 授權視窗；正式 App 用 Keychain Services 自有項目 |
| 2026-10-31 | 錄影下載採「快速回放 + 本機封裝 MP4」，不用 `createRecBackupTask` | 後者是備份到 DVR 端 USB；回放傳輸約 19 倍速，足以下載 |
| 2026-10-31 | Live 放大預設仍用子串流 | 實測此 DVR 主串流遠端約 1 fps、解析度與子串流相同（1280×720）；主串流改為手動選項 |
| 2026-10-31 | App 暫不啟用 Sandbox、ad-hoc 簽章、Swift 5 語言模式 | 先確保功能可用；DVRKit 套件維持 Swift 6 嚴格併發。Release 前再評估 Sandbox（需 network.client）與正式簽章 |
| 2026-10-31 | 新增 TVT 私有協定，並以 MediaStream 統一 WebSocket／私有協定 | 舊韌體（2020）無 WebSocket 串流；播放器與解碼不需區分來源 |
| 2026-10-31 | 自動更新採 Sparkle 2.10.0（SPM，exactVersion），appcast 放 GitHub raw、DMG 放 Release | 主流開源方案；選發佈超過兩週的版本（2.10.1 僅 6 天）；App 未公證，靠 EdDSA 簽章確保更新檔完整 |
| 2026-10-31 | 最低版本 macOS 26 | 使用 Liquid Glass API（glassEffect、GlassEffectContainer、.glass 按鈕） |
| 2026-10-31 | 下載的聲音轉 AAC（不保留 G.711） | MP4 不支援 G.711；AVAssetWriter 內建 AAC 編碼，相容性最好 |
| 2026-10-31 | 新韌體即時影像超過 WebSocket 上限（實測 6 條）時，多出的畫面自動改走私有協定 | 同一條 WebSocket 無法多工（536871004）；私有協定一條 TCP 可傳多路（SuperLive Plus 同樣做法），實測 16 路正常 |
| 2026-10-31 | 所有設備密碼存成同一筆鑰匙圈項目，啟動後只讀一次並快取於記憶體 | ad-hoc 簽章每次更新／編譯都會改變，macOS 會對每筆項目重新詢問；DVR 多時無法使用 |
| 2026-10-31 | 顯示使用 VideoToolbox 解碼 → AVSampleBufferDisplayLayer（DisplayImmediately） | 同一份解碼結果可直接截圖；回放節奏由 PlaybackStreamPlayer 依 FILETIME 控制 |

## 安全注意

- DVR 登入密碼經 **明文 HTTP**（Base64）傳送到外網 8083，這是 DVR 自身設計。建議日後改經 VPN 連線，或確認路由器僅允許必要來源。
