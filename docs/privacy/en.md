---
layout: policy
title: "DVR Viewer for iPhone and iPad: Privacy Policy"
lang: en
permalink: /privacy/en/
---

[繁體中文](../)

# DVR Viewer for iPhone and iPad: Privacy Policy

Effective date: December 28, 2026

This policy covers the iPhone and iPad app only. The Mac app works differently and is not covered here.

DVR Viewer lets you view your own DVR/NVR (security camera recorder). **The developer does not receive any of your data.** There is no developer-run server, no sign-up, no advertising, no tracking, and no analytics or third-party statistics tools.

## Data the app handles

| Data | Why | Where it is kept |
|---|---|---|
| The DVR name, IP address or host name, ports and user name you enter | To connect to your DVR | In this app's private storage on your device (an ordinary settings file that does not contain the password) |
| Your DVR password | To sign in to your DVR | In the device Keychain |
| Display settings (grid size, quality, sound, PTZ speed and so on), your custom views, and the list of channels with no video | To remember your choices | In this app's private storage on your device |
| Bookmarks you add (the camera, the time and any note you type; no video) | To take you back to that recording | In this app's private storage on your device |
| Live video, recordings, audio and event lists | To show them to you | Handled in memory during playback; the app does not save them automatically |
| Recordings you choose to download | To watch them in Downloads (下載項目), save them or share them | In this app's private storage on your device, until you delete them in Downloads or delete the app. They are not included in device backups |
| What you say after you tap the microphone button | To mark the time range to download | Converted to text on your device as you speak. The audio is not saved or uploaded |

## iCloud sync (off by default)

You can turn on iCloud Sync in Settings so that iPhones, iPads and Macs signed in to the same Apple Account share the same DVR list, custom views and bookmarks. When it is on:

- DVR names, IP addresses or host names, ports, user names, channel names and order, custom views (their names and camera layouts), and bookmarks (the camera, time and note) are stored in **your own iCloud**.
- DVR passwords are stored in iCloud Keychain, end-to-end encrypted by Apple. If you have not turned on iCloud Keychain, passwords stay on the device.
- Video, recordings and downloaded files are not synced.

Apple handles this data under your iCloud settings and Apple's privacy policy, and the developer cannot read it. You can turn sync off at any time, or tap "Delete Data from iCloud" in Settings.

## Where the app connects

The app connects only to **the DVR addresses you enter** (and, when iCloud Sync is on, iOS transfers your settings through Apple's iCloud), to sign in, get video and recordings, look up events, and move PTZ cameras when you ask it to. Your data does not pass through servers run by the developer or any other company. Your DVR may keep its own log of sign-in times and source IP addresses; that is controlled by your DVR.

### Connections may not be encrypted

DVRs of this type usually use unencrypted HTTP or a manufacturer-specific connection. Your user name, password and video may be sent without encryption, or with only simple processing that does not prevent eavesdropping, and could be intercepted by others on the same network or along the way. When you are away, first connect back to your DVR's network through an encrypted connection that you have set up yourself (for example, your router's remote access feature) rather than exposing your DVR directly to the internet.

## Permissions

- **Local Network**: to connect to a DVR on the same network.
- **Photos (add only)**: used only when you tap to save a recording to Photos. The app does not read your photos.
- **Microphone**: used only when you tap the microphone button during playback to say which time range to download. Speech recognition runs on your device, and the audio is not uploaded or saved. The first time you use it, iOS may download the speech recognition files it needs from Apple.

The app does not use the camera, location or contacts.

## Sharing with third parties

The app does not give your data to any third party (iCloud Sync, which you choose to turn on, is provided by Apple as described above). When you use the iOS share sheet, or save a video to Photos or Files, the video goes to the app or service you choose and is then handled under that service's policy.

If you have agreed in your device settings to share analytics with app developers, Apple may provide the developer with crash reports and usage statistics. These come from Apple, and you can turn this off in Settings → Privacy & Security → Analytics & Improvements.

## Keeping and deleting data

Data stays on your device until you delete it:

- Deleting a DVR in the app removes its settings and bookmarks, and its password from the Keychain. If iCloud Sync is on, it is also removed from iCloud and from your other devices that have sync turned on. That DVR's list of channels with no video stays until you delete the app.
- Deleting the app removes everything in its private storage. **iOS may keep the password in the Keychain**, so delete your DVRs in the app before deleting the app itself.
- Deleting a recording in Downloads removes the video file from the app.
- Videos you saved to Photos or Files, or shared, must be deleted by you.

If you back up your device (to iCloud or a computer), the app's settings may be included in the backup; how the Keychain is backed up is controlled by iOS. Unless you turn on iCloud Sync, the app does not sync data to iCloud.

Deleting the app does not delete data already synced to iCloud. If you no longer need it, first tap "Delete Data from iCloud" in Settings.

You can stop the app from using this data at any time by turning off its Local Network, Photos or Microphone permission in Settings, or by deleting the app.

## Other people's privacy

Security footage may show other people. Please make sure you have the right to view, download and share it, and follow your local laws.

## Changes

If this policy changes, we will update this page and its effective date.

## Contact

For questions, please open an issue on [GitHub Issues](https://github.com/doghsiao412/mac-dvr-viewer/issues). Issues are public and visible to anyone, so **please do not post your DVR's IP address, user name, password or camera footage**.

DVR Viewer is an independent, unofficial app and is not affiliated with any DVR manufacturer.
