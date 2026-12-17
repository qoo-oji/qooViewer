#!/bin/bash
# 資源アクセス台帳を手元のビルドから作って確かめる(docs/16「作り方」)。アプリのコードを変えたコミットの前に走らせる。
# CI では走らせない(2026-12-17、依頼者の判断: 文書・台帳の検査を CI に置かない。配るアプリは手元のビルドなので、正本も手元の Xcode)。
#
#   1. 作業フォルダの DerivedData へ Debug を build-for-testing で組む(索引を作るため。署名しない ―― 組むだけで、テストのホストは起動しない)
#   2. extract.sh で材料を取り出す
#   3. build-ledger.sh で台帳を作り、判定の表と突き合わせる(判定の要る差があれば 1 で終わる)
#
# 使い方: local.sh [作業フォルダ](既定 ~/Library/Caches/qooViewer-ledger。リポジトリの外。中間物は数 GB)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$HERE/../.." && pwd)
WORK=${1:-$HOME/Library/Caches/qooViewer-ledger}
mkdir -p "$WORK"; WORK=$(cd "$WORK" && pwd)
case "$WORK/" in "$REPO"/*) echo "作業フォルダがリポジトリの中です: $WORK" >&2; exit 2;; esac

echo "組む: $WORK/dd"
# -packageAuthorizationProvider netrc: Sparkle の書庫を取るときにキーチェーンのダイアログを出さない
xcodebuild -project "$REPO/qooViewer.xcodeproj" -scheme qooViewer -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath "$WORK/dd" -clonedSourcePackagesDirPath "$WORK/spm" -packageAuthorizationProvider netrc \
  DEVELOPMENT_TEAM= CODE_SIGNING_ALLOWED=NO -quiet build-for-testing
"$HERE/extract.sh" "$WORK/dd" "$WORK/spm/checkouts" "$WORK/mat"
"$HERE/build-ledger.sh" "$WORK/mat" "$WORK/out"
