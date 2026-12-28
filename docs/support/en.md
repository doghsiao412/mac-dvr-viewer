---
layout: policy
title: DVR Viewer Support
lang: en
permalink: /support/en/
---

[繁體中文](../)

# DVR Viewer Support

DVR Viewer connects directly to your own DVR/NVR so you can watch live video and play back or download recordings. This page covers common questions about the iPhone and iPad app. If you can't find an answer, see [Contact](#contact) below. The app's interface is in Traditional Chinese, so the names of buttons and settings are shown in Chinese with a translation.

## What you need

* iOS 26 or iPadOS 26, or later.
* A DVR/NVR with the NVMS-9000 web interface, plus its address, user name and password. The account needs permission for live view and playback.
* The app does not include any cameras or recordings and cannot be used without a DVR. Connecting by QR code, serial number (P2P), RTSP or ONVIF is not supported.

## Adding a DVR

1. Tap "+" on the first screen.
2. Enter the DVR's IP address or host name, user name and password.
3. You can leave both ports blank to use the default values shown in gray. The web port (網頁 Port) is the one you use to open the DVR's web page in a browser.
4. Tap 測試並加入 (Test and Add). If iOS asks to find devices on your local network, choose Allow.

## Common questions

### I can't connect to the DVR

* On the same device, open `http://DVR-address:web-port` in Safari and check whether the DVR's sign-in page appears. If it doesn't, the problem is the network or the address rather than the app.
* At home or at work, make sure DVR Viewer is turned on in Settings → Privacy & Security → Local Network, and that your device is on the same network as the DVR.
* When you are away, you need to set up your network first: for example, use your router's remote access feature to connect back to the DVR's network, or have the router forward the DVR's ports. The DVR sends sign-in information over unencrypted HTTP, which others could intercept if you forward its ports, so we recommend the first option.

### The user name or password is wrong, or the account is locked

Check that the same user name and password work on the DVR's web page. After several failed attempts the DVR locks the account for a while, so wait before trying again. A forgotten password has to be reset on the DVR itself. Neither the app nor the developer can look it up.

### I see 影像服務 Port 設定錯誤 (Service port is set incorrectly)

This port leads to a different device, which usually happens when a router forwards several DVRs on different ports. Edit the DVR and change 影像服務 Port (service port) to the external port your router uses for this DVR. If you are not sure, leave it blank.

### Video is slow or stops

Watching many cameras at once uses more bandwidth. In the app's settings, turn on 顯示進階功能 (Show advanced features), then 分割畫面使用流暢的子串流 (Use the smoother substream in the grid).

### I can't find a recording

Check the date, and whether the DVR's hard disk still has recordings for that day. Only the colored parts of the timeline have recordings. The DVR may have overwritten older ones.

### Where are downloaded videos?

In the 下載項目 (Downloads) tab on the first screen. Videos stay in the app until you delete them. From there you can also save them to Photos or Files, or share them with another app. Deleting the app also deletes the videos kept in it.

### I have to enter the password again after iCloud Sync

Passwords sync through iCloud Keychain. On each device, turn on syncing in Settings → your name → iCloud → Passwords, and make sure iCloud Sync is also turned on in the app.

## Contact
{: #contact}

Please open an issue on [GitHub Issues](https://github.com/doghsiao412/mac-dvr-viewer/issues) (a free GitHub account is required). Include:

* Your device model and iOS/iPadOS version
* The app version (in the app's settings, under 關於, About)
* Your DVR's model and the error text shown on screen

Issues are public and visible to anyone, so **please do not post your DVR's IP address, user name, password or camera footage**.

[Privacy Policy](../../privacy/en/)

DVR Viewer is an independent, unofficial app and is not affiliated with any DVR manufacturer. For hardware faults, warranty or password resets, contact your equipment supplier.
