# 模擬 DVR

給 App Store 審查、截圖與測試用的假 DVR，只播放電腦畫的插畫影像（畫面右上角標示「模擬畫面 DEMO」）。DVR Viewer 不用改程式，照一般方式加入即可。

* 六個頻道，主串流 1280×720、子串流 640×360，H.264、15 fps，含合成環境音
* 最近 7 天的錄影、移動偵測事件、回放（倍速、跳轉、只送關鍵幀）、下載
* 沒有雲台、影像服務 Port（私有協定）與系統日誌

只實作 DVR Viewer 用到的指令，不含任何真實設備的程式或影像。

## 在 Mac 上執行

```bash
swiftc -O -swift-version 5 tools/demo-dvr/make-scenes.swift -o /tmp/make-scenes && /tmp/make-scenes tools/demo-dvr/local/scenes
```

```bash
python3 tools/demo-dvr/demo_dvr.py --port 8080
```

第一次啟動會在 `local/credentials.json` 產生帳號與隨機密碼（不進 Git、不會印在畫面上）。預設只有本機連得到；要讓其他裝置連入時加 `--host 0.0.0.0`。

App 加入 DVR 時：位址填這台電腦，網頁 Port 填 8080，影像服務 Port 保持 6036。

## 放到 Linux 主機

需要 Python 3.9 以上，不用安裝套件。⏳ 尚未在 Linux 實際測過。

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

## 安全

* 走未加密的 HTTP（與真的 DVR 相同），所以密碼只給這台用，不要與其他服務共用。
* 同一個 IP 連續輸錯 8 次會鎖 10 分鐘；連線數、請求大小與登入數都有上限；不提供任何檔案下載。
* 審查結束後關掉，或刪除 `local/credentials.json` 重新產生密碼。

## 測試

```bash
python3 -B tools/demo-dvr/test_demo_dvr.py
```
