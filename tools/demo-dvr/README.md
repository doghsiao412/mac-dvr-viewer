# 模擬 DVR

給 App Store 審查、截圖與測試用的假 DVR，只播放電腦畫的插畫影像（畫面右上角標示「模擬畫面 DEMO」）。DVR Viewer 不用改程式，照一般方式加入即可。

* 六個頻道，主串流 1280×720、子串流 640×360，H.264、15 fps，含合成環境音
* 最近 7 天的錄影、移動偵測事件、回放（倍速、跳轉、只送關鍵幀）、下載
* 沒有雲台、影像服務 Port（私有協定）與系統日誌

只實作 DVR Viewer 用到的指令，不含任何真實設備的程式或影像。

## 在 Mac 上執行（審查時採用）

需要 Xcode 或 Command Line Tools。第一次執行會自動產生影像，並在 `local/credentials.json` 產生帳號與隨機密碼（不進 Git、不會印在畫面上；每台 Mac 各自不同）。

只在本機測試：

```bash
tools/demo-dvr/serve-mac.sh --local
```

對區網與外網提供服務（Port 8090，可用 `DEMO_DVR_PORT` 改）：

```bash
tools/demo-dvr/serve-mac.sh
```

從外面連入的設定：

1. 執行上面的指令，畫面會顯示這台 Mac 的區網 IP。macOS 詢問是否允許連入時選「允許」。
2. 在路由器的 DHCP 設定把這個 IP 固定給這台 Mac，再把外部 TCP 8090 轉發到它的 8090。不要設 DMZ，也不用轉發其他 Port；8090 已被其他設備使用時換一個。
3. 確認路由器的 WAN IP 與外面查到的公開 IP 相同。不同代表電信業者用共用 IP（CGNAT），轉發不會通，要向業者申請獨立 IP 或改用雲端主機。
4. iPhone 關掉 Wi-Fi 用行動網路，在 App 加入 DVR：位址填公開 IP 或 DDNS 名稱、網頁 Port 填 8090、影像服務 Port 保持 6036。這一步通了，審查人員才連得到。
5. 公開 IP 可能會變，審查期間建議用 DDNS 名稱。

按 Control-C 停止。審查期間 Mac 要開機、登入並保持這個終端機視窗開著；重新開機後要再執行一次。結束後記得刪掉路由器的轉發。

## 測試選項

用環境變數設定，都不設時就是一般的六個頻道；正式給審查用時不要設。

| 變數 | 作用 |
|---|---|
| `DEMO_DVR_CHANNELS=20` | 頻道數（影像重複使用六個場景），測試分頁與輪播 |
| `DEMO_DVR_EMPTY=19,20` | 這些頻道當成沒接攝影機：沒有錄影、主串流不送資料 |
| `DEMO_DVR_FAULT_FILE=<檔案>` | 執行中改檔案內容就能切換即時影像的故障：`silent` 不送資料、`nomain` 只有主串流不送資料、`audio` 只送聲音、`garbage` 影像損壞、空白＝正常 |
| `DEMO_DVR_RECORD_DAYS=40` | 保留幾天的錄影（預設 7） |

## 放到 Linux 主機

需要 Python 3.8 以上，不用安裝套件。✅ 2026-12-21 在群暉 DSM 7.4（Python 3.8）以下面 NAS 的方式實際執行過；systemd 的做法 ⏳ 尚未測過。

1. 先在 Mac 產生影像，再把 `demo_dvr.py` 與 `local/` 整個複製到主機的 `/opt/demo-dvr/`。
2. 建立沒有登入權限的使用者 `demodvr`，並讓它擁有該資料夾。
3. 建立 `/etc/systemd/system/demo-dvr.service`：

   ```ini
   [Unit]
   Description=DVR Viewer demo device
   After=network-online.target

   [Service]
   User=demodvr
   ExecStart=/usr/bin/python3 /opt/demo-dvr/demo_dvr.py --host 0.0.0.0 --port 8080
   Restart=always
   NoNewPrivileges=true
   ProtectSystem=strict
   ProtectHome=true
   PrivateTmp=true

   [Install]
   WantedBy=multi-user.target
   ```

4. 防火牆只開 SSH 與 8080，再執行 `systemctl enable --now demo-dvr`。

## 放到 NAS（群暉）

不需要 root。先在 Mac 產生影像，再從 repo 根目錄複製過去並啟動（帳密由 NAS 自己產生在 `local/credentials.json`）：

```bash
COPYFILE_DISABLE=1 tar --no-xattrs -C tools/demo-dvr -czhf - demo_dvr.py serve-nas.sh local/scenes | ssh <帳號>@<NAS> 'mkdir -p ~/demo-dvr && tar -xzf - -C ~/demo-dvr && sh ~/demo-dvr/serve-nas.sh start'
```

`serve-nas.sh` 另有 `stop`、`status`。重新開機後不會自己啟動，要在「控制台 → 任務排程」加一個開機觸發的任務。對外開放時不要用這個方式（會以登入帳號的權限執行），改用下面的容器版。

### 容器版（Container Manager）

程式以 nobody 執行、檔案系統唯讀、只掛載需要的三項，NAS 重新開機後會自動啟動。✅ 2026-12-21 在群暉 DSM 7.4 啟動，從外網以固定 IP 連線、登入、查詢 6 個頻道成功。⏳ NAS 重新開機後自動啟動未測。

1. 在共用資料夾建立 `docker/demo-dvr/`，放入 `compose.yaml`、`demo_dvr.py`、`local/credentials.json` 與 `local/scenes/`。帳密檔要先存在（先執行一次 `demo_dvr.py` 會產生），容器不會寫入。
2. 資料夾權限 755、檔案 644（nobody 要讀得到）。
3. Container Manager → 專案 → 新增：路徑選該資料夾，使用現有的 `compose.yaml`，不要設定網頁入口。

## 安全

* 走未加密的 HTTP（與真的 DVR 相同），所以密碼只給這台用，不要與其他服務共用。
* 同一個 IP 連續輸錯 8 次會鎖 10 分鐘；正確的帳號與其他帳號分開計（群暉容器裡所有來源都是同一個 IP，否則別人亂猜會鎖到審查人員）；連線數、請求大小與登入數都有上限；不提供任何檔案下載。
* 審查結束後關掉，或刪除 `local/credentials.json` 重新產生密碼。

## 測試

```bash
python3 -B tools/demo-dvr/test_demo_dvr.py
```
