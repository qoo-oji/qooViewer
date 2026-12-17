#!/bin/bash
# リポジトリの約束事の検査をまとめて走らせる。コミット前に手元で、CI では check.yml が呼ぶ。
#
#   scripts/ci/check-all.sh          # 通常
#   scripts/ci/check-all.sh v1.42    # タグを打つ前に、バージョンと CHANGELOG の見出しも確かめる
#
# 個々の検査は同じフォルダの check-*.sh(1 検査 1 ファイル)。単独でも実行できる。
# ビルドそのものは対象外(build.yml / Xcode で行う)。
# 文書の検査(check-docs-links.sh)は手元だけで走らせ、CI(環境変数 CI が true)では飛ばす ―― CI に文書の検査を置かない
# (2026-12-17、依頼者の判断)。資源アクセス台帳も CI に置かず、scripts/ledger/local.sh で手元で確かめる(docs/16)。

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

tag="${1:-}"
failed=()

run() {
    local script=$1; shift
    printf '\n== %s ==\n' "$script"
    if ! "./$script" "$@"; then
        failed+=("$script")
    fi
}

run check-team-id.sh
run check-private-terms.sh
run check-extensions.sh
run check-fixtures.sh
run check-xcstrings.sh
run check-version.sh "$tag"
run check-package-pins.sh
run check-credits.sh
run check-eol.sh
if [ "${CI:-}" != "true" ]; then
    run check-docs-links.sh
fi
run check-test-waits.sh
run check-test-windows.sh
run check-workflows.sh
run check-api-bans.py

printf '\n'
if [ "${#failed[@]}" -eq 0 ]; then
    echo "all checks passed"
else
    echo "failed: ${failed[*]}" >&2
    exit 1
fi
