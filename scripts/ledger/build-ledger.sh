#!/bin/bash
# 資源アクセス台帳を作り、判定の表(tables/)と突き合わせる(docs/16-resource-ledger.md)。
# 材料は extract.sh の出力(手元のビルドから。local.sh がビルドから続けて走らせる ―― CI では作らない。2026-12-17、依頼者の判断)。
#
# 使い方: build-ledger.sh <材料のフォルダ> <出力先>
# 判定の要る差(check.py の冒頭)があれば 1 で終わる。表に無い項目・今は無い項目は、数と一覧を出すだけ(表に無い項目は候補で台帳を作る)。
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
# 使う表(判定の表 + 表に無い項目の候補。effective.py)。外部シンボルはここで、ほかの表は items.py が足す
python3 "$HERE/effective.py" "$OUT" "$HERE/tables" "$OUT/tables"
python3 "$HERE/occurrences.py" "$OUT" "$OUT/tables"
python3 "$HERE/stringdecls.py" "$A/sg/qooViewer" "$A/sg/StackNestConnector" "$A/sg/NetworkVolumeConnector" "$OUT/decls.tsv"
python3 "$HERE/items.py" "$OUT" "$HERE/drafts" "$OUT/items" "$HERE/tables" "$OUT/tables"
# 台帳の中身(使う表から引く。毎回コードから作り直すので、閉じの検査は要らない)
python3 "$HERE/ledger.py" "$OUT" "$OUT/tables" "$A/sg/qooViewer" "$REPO"
set +e
python3 "$HERE/check.py" "$OUT/items" "$HERE/tables" > "$OUT/check.log"; rc=$?
# 漏れの検査(ファイルへ触る所が共通部品の外に無いか。leaks.py の冒頭)。結果は check.log の後ろへ
python3 "$HERE/leaks.py" "$OUT" >> "$OUT/check.log"; leak=$?
[ $leak -ne 0 ] && rc=1
set -e
grep -v '^==' "$OUT/check.log" | head -200 || true
grep '^==' "$OUT/check.log" || true
if [ $rc -ne 0 ]; then
  echo "判定の要る差があります。同定の処置・記録の書き手・永続化を包む記号の層・候補の出ない外部シンボルの行を tables/ に足すか、漏れ(leaks:)を窓口の口へ移してください(docs/16「検査」の表)。" >&2
fi
exit $rc
