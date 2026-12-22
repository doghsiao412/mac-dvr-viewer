#!/bin/zsh
# 上傳 iPhone／iPad 版到 TestFlight：核對 GitHub → 加內部版本號並推送 → 封存 → 核對版本 → 上傳
#
# 用法：tools/testflight.sh [對外版本號] [內部版本號]
#   都不填：對外版本號不變，內部版本號自動加一。
#   對外版本號上架前不必改；上架後要加（前兩碼須與 Mac 版相同）。
#
# 事前準備：Xcode 已登入團隊 P97GT4S4XG 的 Apple 帳號。程式要先提交（工作目錄必須乾淨）。
# 失敗後重新上傳會再加一號，跳號沒關係。

set -euo pipefail
cd "$(dirname "$0")/.."
source tools/version-lib.sh

ver="${1:-$(version_get PHONE_VERSION)}"
version_check "$ver" "$(version_get MAC_VERSION)" "Mac 版"

echo "■ 核對 GitHub 狀態"
git_check
[[ -z "$(git status --porcelain)" ]] || { echo "✖ 有尚未提交的修改，請先提交"; git status -s; exit 1; }
live="$(live_build)"
next="$(next_build "$live")"
build="${2:-$next}"
(( build >= next )) || { echo "✖ 內部版本號 $build 已用過，至少要 $next"; exit 1; }
echo "   ✓ 將上傳 $ver（$build）"

# 先推送號碼再封存，另一台 Mac 就不會用到同一個
version_set PHONE_VERSION "$ver"
version_set BUILD_NUMBER "$build"
git commit -qm "iPhone／iPad 版 $ver（$build）：版本號" -- "$version_file"
git push -q origin main

out=mac/build/testflight
name="DVRViewer-$ver-$build"
mkdir -p "$out"
echo "■ 封存"
xcodebuild -project mac/DVRViewer.xcodeproj -scheme DVRViewerPhone -configuration Release \
  -destination generic/platform=iOS -derivedDataPath mac/build/DerivedDataPhone \
  -archivePath "$out/$name.xcarchive" -allowProvisioningUpdates archive > "$out/archive-$build.log" 2>&1 \
  || { grep "error:" "$out/archive-$build.log"; echo "✖ 封存失敗，見 $out/archive-$build.log"; exit 1; }
info="$out/$name.xcarchive/Info.plist"
got="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$info")（$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$info")）"
[[ "$got" == "$ver（$build）" ]] || { echo "✖ 封存的版本是 $got，不是 $ver（$build）"; exit 1; }

echo "■ 上傳"
cat > "$out/ExportOptions.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>P97GT4S4XG</string>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
XML
xcodebuild -exportArchive -archivePath "$out/$name.xcarchive" -exportOptionsPlist "$out/ExportOptions.plist" \
  -exportPath "$out/export-$build" -allowProvisioningUpdates > "$out/upload-$build.log" 2>&1 \
  || { grep -i "error" "$out/upload-$build.log"; echo "✖ 上傳失敗，見 $out/upload-$build.log"; exit 1; }
grep -E "Upload succeeded|warning:" "$out/upload-$build.log" || true
echo "完成：$ver（$build）已上傳，等 Apple 處理後會出現在 TestFlight"
