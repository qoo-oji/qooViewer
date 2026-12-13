#!/bin/bash
# 資源アクセス台帳の材料を取り出す(docs/16-resource-ledger.md)。ビルドの後に走らせる。
#   インデックスの全出現(main.tsv.gz)・3 モジュールの記号(sg/)・取り出したときのパスの根(paths.tsv)・Xcode の版
# 台帳の表は CI(build.yml の xcode-27 のジョブ)が取り出した物から作る。手元の Xcode の版が違うと、同じコードでも
# 演算子の解決などが違い、表と合わないことがある(2026-12-13、27.1 と 27.2 で 2 件)。
#
# 使い方: extract.sh <DerivedData> <パッケージの取り出し先(…/checkouts)> <出力先>
set -euo pipefail
[ $# -eq 3 ] || { echo "使い方: $0 <DerivedData> <パッケージの取り出し先> <出力先>" >&2; exit 2; }
DD=$(cd "$1" && pwd); PKG=$(cd "$2" && pwd); OUT=$3
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$HERE/../.." && pwd)
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
case "$OUT/" in "$REPO"/*) echo "出力先がリポジトリの中です(中間物は数百 MB): $OUT" >&2; exit 2;; esac

xcodebuild -version > "$OUT/xcode-version.txt"
python3 "$HERE/dump_index.py" "$DD/Index.noindex/DataStore" "$OUT/main.tsv"
P="$DD/Build/Products/Debug"
args=()
for m in "$DD"/Build/Intermediates.noindex/GeneratedModuleMaps/*.modulemap; do args+=(-Xcc "-fmodule-map-file=$m"); done
while IFS= read -r i; do args+=(-Xcc "-I$i"); done < <(find "$PKG" -type d -name include)
for M in qooViewer StackNestConnector NetworkVolumeConnector; do
  rm -rf "$OUT/sg/$M"; mkdir -p "$OUT/sg/$M"
  xcrun swift-symbolgraph-extract -module-name "$M" -target arm64-apple-macos15.0 -sdk "$(xcrun --show-sdk-path)" \
    -I "$P" -F "$P" -F "$P/PackageFrameworks" "${args[@]}" \
    -minimum-access-level private -skip-synthesized-members -output-dir "$OUT/sg/$M"
done
printf 'repo\t%s\npkg\t%s\n' "$REPO" "$PKG" > "$OUT/paths.tsv"
rm -f "$OUT/main.tsv.gz"; gzip -6 "$OUT/main.tsv"
echo "取り出した: $OUT"
