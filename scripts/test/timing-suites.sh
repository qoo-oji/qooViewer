#!/bin/bash
# 計測の組(`struct …TimingTests`)を、xcodebuild に渡す形で 1 行に並べる。
#
#   scripts/test/timing-suites.sh skip    本体のテスト用(-skip-testing:…)
#   scripts/test/timing-suites.sh only    計測だけのテスト用(-only-testing:…)
#
# 一覧はテストのコードから作る。手で書いた一覧は、組を足したときに 2 度漏れた(2026-12-24・12-28)。
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

case "${1:-}" in
    skip) option=-skip-testing ;;
    only) option=-only-testing ;;
    *) echo "使い方: $0 skip|only" >&2; exit 2 ;;
esac
# 1 つも無ければ grep が失敗して、ここで止まる(空のまま渡すと、計測だけのつもりで全部が走る)
grep -rhoE --include='*.swift' '^([^/"]* )?(struct|class) [A-Za-z0-9]+TimingTests' qooViewerTests \
    | awk '{ print $NF }' | sort -u \
    | awk -v option="$option" '{ printf "%s%s:qooViewerTests/%s", (NR > 1 ? " " : ""), option, $0 } END { print "" }'
