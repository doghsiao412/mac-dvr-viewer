# 版本號與 GitHub 狀態的共用函式（給 release.sh、testflight.sh 用；先 cd 到 repo 根目錄再 source）
version_file=mac/Config/Version.xcconfig
repo="doghsiao412/mac-dvr-viewer"

version_get() { sed -n -E "s/^$1 = ([0-9.]+)[[:space:]]*$/\1/p" "$version_file"; }
version_set() { sed -i '' -E "s/^$1 = .*/$1 = $2/" "$version_file"; [[ "$(version_get "$1")" == "$2" ]]; }

# 對外版本號格式正確，且前兩碼與另一個平台相同
version_check() {   # <新版本> <另一個平台的版本> <另一個平台的名稱>
  [[ "$1" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || { echo "✖ 版本號格式要是 2.1 或 2.1.1：$1"; exit 1; }
  local a=("${(@s:.:)1}") b=("${(@s:.:)2}")
  [[ "$a[1].$a[2]" == "$b[1].$b[2]" ]] && return 0
  echo "✖ 前兩碼必須與 $3 相同（$1 對 $2）。出新功能版本時，先把 $version_file 的兩個版本一起改掉並提交"
  exit 1
}

# 在 main、沒有落後 origin/main（本專案在多台 Mac 上開發與發佈）
git_check() {
  git fetch -q origin --tags
  [[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || { echo "✖ 請在 main 分支發佈"; exit 1; }
  local behind=$(git rev-list --count HEAD..origin/main)
  (( behind == 0 )) || { echo "✖ 本機 main 落後 origin/main $behind 個 commit（其他 Mac 有新修改）：請先 git pull --ff-only"; exit 1; }
}

# 線上 Mac 版的內部版本號（讀不到時為空）
live_build() {
  curl -fsSL "https://github.com/$repo/releases/latest/download/appcast.xml" 2>/dev/null \
    | sed -n 's:.*<sparkle\:version>\([0-9][0-9]*\)</sparkle\:version>.*:\1:p' | head -1 || true
}

# 下一個內部版本號：專案與線上 Mac 版較大的加一
next_build() {   # <線上的內部版本號>
  local cur=$(version_get BUILD_NUMBER) live=${1:-0}
  echo $(( (cur > live ? cur : live) + 1 ))
}
