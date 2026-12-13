#!/bin/bash
# 資源アクセス台帳を作り、判定の表(tables/)と突き合わせる(docs/16-resource-ledger.md)。
# 材料は extract.sh の出力(CI の xcode-27 のジョブが artifact「resource-ledger」に上げる物。手元で取り出した物も通せるが、
# 表に足す行は CI の材料から作る ―― Xcode の版で結果が違うことがある)。
#
# 使い方: build-ledger.sh <材料のフォルダ> <出力先>
# 表に無い項目・表にあって今は無い項目があれば、候補つきで出して 1 で終わる。
set -euo pipefail
[ $# -eq 2 ] || { echo "使い方: $0 <材料のフォルダ> <出力先>" >&2; exit 2; }
A=$(cd "$1" && pwd); OUT=$2
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$HERE/../.." && pwd)
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
case "$OUT/" in "$REPO"/*) echo "出力先がリポジトリの中です(中間物は数百 MB): $OUT" >&2; exit 2;; esac
export PYTHONPATH="$HERE"
cd "$OUT"

echo "材料の Xcode: $(head -1 "$A/xcode-version.txt" 2>/dev/null || echo 不明)"
python3 "$HERE/normalize.py" "$A" "$OUT"
python3 "$HERE/symbols.py" "$OUT" "$HERE/drafts"
python3 "$HERE/occurrences.py" "$OUT" "$HERE/tables"
python3 "$HERE/stringdecls.py" "$A/sg/qooViewer" "$A/sg/StackNestConnector" "$A/sg/NetworkVolumeConnector" "$OUT/decls.tsv"
python3 "$HERE/items.py" "$OUT" "$HERE/drafts" "$OUT/items"
# 台帳の中身(判定の表から引く。毎回コードから作り直すので、閉じの検査は要らない)
python3 "$HERE/ledger.py" "$OUT" "$HERE/tables" "$A/sg/qooViewer" "$REPO"
set +e
python3 "$HERE/check.py" "$OUT/items" "$HERE/tables" > "$OUT/check.log"; rc=$?
set -e
grep -v '^==' "$OUT/check.log" | head -200 || true
grep '^==' "$OUT/check.log" || true
if [ $rc -ne 0 ]; then
  echo "台帳の表と今のコードが合いません。表に無い項目は判定を tables/ に足し、今は無い項目は行を消してください(docs/16「落ちたとき」)。" >&2
fi
exit $rc
