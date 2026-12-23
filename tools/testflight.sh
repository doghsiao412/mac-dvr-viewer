#!/bin/zsh
# 上傳 iPhone／iPad 版或 Apple TV 版到 TestFlight：核對 GitHub → 加內部版本號並推送 → 封存 → 核對版本 → 上傳
#
# 用法：tools/testflight.sh [phone|tv] [對外版本號] [內部版本號]
#   平台不填：phone（iPhone／iPad）。
#   版本號都不填：對外版本號不變，內部版本號自動加一。
#   對外版本號上架前不必改；上架後要加（前兩碼須與 Mac 版相同）。
#
# 事前準備：Xcode 已登入團隊 P97GT4S4XG 的 Apple 帳號；App Store Connect 的 App 已加入該平台。程式要先提交（工作目錄必須乾淨）。
# 失敗後重新上傳會再加一號，跳號沒關係。

set -euo pipefail
cd "$(dirname "$0")/.."
source tools/version-lib.sh

platform=phone
if [[ "${1:-}" == (phone|tv) ]]; then platform="$1"; shift; fi
case "$platform" in
  phone) label="iPhone／iPad 版" key=PHONE_VERSION scheme=DVRViewerPhone os=iOS derived=DerivedDataPhone prefix=DVRViewer ;;
  tv) label="Apple TV 版" key=TV_VERSION scheme=DVRViewerTV os=tvOS derived=DerivedDataTV prefix=DVRViewerTV ;;
esac

# Apple TV：團隊沒有登記任何 Apple TV 時，Xcode 建不出封存要用的「開發」描述檔。
# 所以封存時不簽章，再把權限補簽進去（不補的話匯出後會少掉 iCloud），由匯出步驟換成發佈簽章
sign=(-allowProvisioningUpdates)
[[ "$platform" == tv ]] && sign=(CODE_SIGNING_ALLOWED=NO)

ver="${1:-$(version_get "$key")}"
version_check "$ver" "$(version_get MAC_VERSION)" "Mac 版"

echo "■ 核對 GitHub 狀態"
git_check
# Xcode 自動產生的共用 scheme 不影響 App 內容，不擋
dirty="$(git status --porcelain -- . ':!mac/DVRViewer.xcodeproj/xcshareddata')"
[[ -z "$dirty" ]] || { echo "✖ 有尚未提交的修改，請先提交"; echo "$dirty"; exit 1; }
live="$(live_build)"
next="$(next_build "$live")"
build="${2:-$next}"
(( build >= next )) || { echo "✖ 內部版本號 $build 已用過，至少要 $next"; exit 1; }
echo "   ✓ 將上傳 $label $ver（$build）"

# 先推送號碼再封存，另一台 Mac 就不會用到同一個
version_set "$key" "$ver"
version_set BUILD_NUMBER "$build"
git commit -qm "$label $ver（$build）：版本號" -- "$version_file"
git push -q origin main

out=mac/build/testflight
name="$prefix-$ver-$build"
mkdir -p "$out"
echo "■ 封存"
xcodebuild -project mac/DVRViewer.xcodeproj -scheme "$scheme" -configuration Release \
  -destination "generic/platform=$os" -derivedDataPath "mac/build/$derived" \
  -archivePath "$out/$name.xcarchive" "${sign[@]}" archive > "$out/archive-$build.log" 2>&1 \
  || { grep "error:" "$out/archive-$build.log"; echo "✖ 封存失敗，見 $out/archive-$build.log"; exit 1; }
info="$out/$name.xcarchive/Info.plist"
got="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$info")（$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$info")）"
[[ "$got" == "$ver（$build）" ]] || { echo "✖ 封存的版本是 $got，不是 $ver（$build）"; exit 1; }

if [[ "$platform" == tv ]]; then
  sed -e 's/\$(TeamIdentifierPrefix)/P97GT4S4XG./' -e 's/\$(CFBundleIdentifier)/io.github.doghsiao412.dvrviewer/' \
    mac/Config/Phone.entitlements > "$out/tv.entitlements"
  codesign -f -s - --entitlements "$out/tv.entitlements" "$out/$name.xcarchive/Products/Applications/DVR Viewer TV.app"
fi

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
echo "完成：$label $ver（$build）已上傳，等 Apple 處理後會出現在 TestFlight"
