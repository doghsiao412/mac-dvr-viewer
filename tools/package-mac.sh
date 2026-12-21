#!/bin/zsh
# 打包 Mac 版：封存 → 加上 iCloud 權限 → 以 Developer ID 匯出 → 公證 App → DMG → 公證 DMG
# 版本號取自專案設定；不會改版本號、不會發佈，可單獨執行來測試簽章與公證。
#
# 用法：tools/package-mac.sh <輸出的 .dmg> [預期的版本號，不符就中斷]
#       tools/package-mac.sh --check         只檢查憑證與公證登入資訊
#       SKIP_NOTARIZE=1 tools/package-mac.sh <輸出的 .dmg>   只簽章、不公證（測試用，不可發佈）
#
# 事前準備（每台要發佈的 Mac 各做一次）：
#   1. 鑰匙圈有「Developer ID Application」憑證與私鑰（團隊 P97GT4S4XG）
#   2. 公證登入資訊：xcrun notarytool store-credentials DVRViewer --apple-id <Apple ID> --team-id P97GT4S4XG
#      （密碼用 account.apple.com 產生的 App 專用密碼，只在終端機輸入）
#   3. Xcode 已登入該團隊的 Apple 帳號（匯出時取得含 iCloud 權限的描述檔）

set -euo pipefail
out="${1:-}"
[[ -z "$out" ]] && { sed -n '2,13p' "$0"; exit 1; }
cd "$(dirname "$0")/.."

team="P97GT4S4XG"
profile="${NOTARY_PROFILE:-DVRViewer}"
skip="${SKIP_NOTARIZE:-0}"

echo "■ 檢查簽章憑證與公證登入"
identity="$(security find-identity -v -p codesigning | awk -v t="($team)" '/Developer ID Application/ && index($0, t) {print $2; exit}')"
[[ -n "$identity" ]] || { echo "✖ 鑰匙圈沒有團隊 $team 的 Developer ID Application 憑證（或缺少私鑰）"; exit 1; }
if [[ "$skip" != 1 ]]; then
  xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 \
    || { echo "✖ 無法用「$profile」登入 Apple 公證服務：請先執行 notarytool store-credentials（見本檔開頭），或檢查網路"; exit 1; }
fi
echo "   ✓ 可用"
[[ "$out" == "--check" ]] && exit 0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# 送公證並等結果；不是 Accepted 就印出 Apple 的說明並中斷
notarize() {
  local json id st
  json="$(xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json)" || true
  id="$(plutil -extract id raw -o - - <<<"$json" 2>/dev/null)" || id=""
  st="$(plutil -extract status raw -o - - <<<"$json" 2>/dev/null)" || st=""
  if [[ "$st" != "Accepted" ]]; then
    echo "✖ 公證失敗（${st:-沒有回應}）：$json"
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$profile"
    exit 1
  fi
}

echo "■ Release 封存"
xcodebuild -project mac/DVRViewer.xcodeproj -scheme DVRViewer -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath mac/build/DerivedData \
  -archivePath "$work/DVRViewer.xcarchive" clean archive | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)"

# iCloud 同步的權限需要描述檔。專案本身不設（除錯版與自行編譯的人沒有描述檔會無法執行），在這裡才加上；
# 匯出時 Xcode 會放進不限裝置的 Developer ID 描述檔
echo "■ 加上 iCloud 權限"
codesign --force --sign "$identity" --options runtime --timestamp --entitlements mac/Config/Mac.entitlements \
  "$work/DVRViewer.xcarchive/Products/Applications/DVR Viewer.app"

echo "■ 以 Developer ID 匯出"
cat > "$work/ExportOptions.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$team</string>
</dict>
</plist>
XML
xcodebuild -exportArchive -archivePath "$work/DVRViewer.xcarchive" -exportPath "$work/export" \
  -exportOptionsPlist "$work/ExportOptions.plist" -allowProvisioningUpdates | grep -E "error:|EXPORT (SUCCEEDED|FAILED)"
app="$work/export/DVR Viewer.app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q ubiquity-kvstore-identifier && [[ -f "$app/Contents/embedded.provisionprofile" ]] \
  || { echo "✖ 匯出的 App 沒有 iCloud 權限或描述檔"; exit 1; }
ver="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ -z "${2:-}" || "$ver" == "$2" ]] || { echo "✖ 編譯出來的版本是 $ver，不是預期的 $2"; exit 1; }

# App 本身也要附上公證票券：Sparkle 更新或拖出 DMG 後，離線時也能通過檢查
if [[ "$skip" != 1 ]]; then
  echo "■ 公證 App（通常幾分鐘）"
  ditto -c -k --keepParent "$app" "$work/app.zip"
  notarize "$work/app.zip"
  xcrun stapler staple -q "$app"
  spctl --assess --type execute "$app"
fi

echo "■ 製作 DMG"
mkdir "$work/stage"
ditto "$app" "$work/stage/DVR Viewer.app"
ln -s /Applications "$work/stage/應用程式"
mkdir -p "$(dirname "$out")"
rm -f "$out"
hdiutil create -volname "DVR Viewer $ver" -srcfolder "$work/stage" -ov -format UDZO -fs HFS+ "$out" >/dev/null
codesign --sign "$identity" --timestamp "$out"

# 票券會寫進 DMG，所以一定要在 Sparkle 簽章之前完成
if [[ "$skip" != 1 ]]; then
  echo "■ 公證 DMG"
  notarize "$out"
  xcrun stapler staple -q "$out"
  spctl --assess --type open --context context:primary-signature "$out"
else
  echo "⚠️ 已略過公證：此 DMG 只供測試，不可發佈"
fi
hdiutil verify "$out" >/dev/null
echo "   ✓ $out"
