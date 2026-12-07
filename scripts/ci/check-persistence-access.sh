#!/bin/bash
# 保存先(SwiftData・UserDefaults・コンテナのフォルダ)へ直に触る書き方を、許した所の外に増やさない(2026-12-07。
# 仕様 docs/plans/db-access-spec-2026-12-07.md の M6、計画 docs/plans/db-access-plan-2026-12-07.md の段 0・段 9)。
#
# 機能には窓口の値の型と関数だけを見せ、`ModelContext`・`UserDefaults`・コンテナのパス・`@Model` の型を見せない(仕様 §1・M1)。
# ここでは、アプリとテストのコード(コメントを除く)から下の TOKENS を数え、ファイル × 書き方ごとの数が
# scripts/ci/persistence-access-allowlist.txt(許可の残り)と同じであることを確かめる。
#   - 許可の残りより多い(新しい直のアクセス)→ 落ちる。窓口の関数を使う
#   - 許可の残りより少ない(移した)→ 落ちる。許可の残りを減らす(`--write` で書き直し、差分を見て確かめる)
# 許可の残りは段 0 の時点の箇所をすべて並べたもので、段ごとに減らし、段 9 で窓口・保存先の部品・組み立て・
# コンテナを作る所・起動前の移行・許したテストだけにする。
#
#   scripts/ci/check-persistence-access.sh           # 検査
#   scripts/ci/check-persistence-access.sh --write   # 今の数で許可の残りを書き直す(減らしたときだけ使う。増やすのは段の作業表で理由を書いてから)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode="${1:-check}"
allowlist=scripts/ci/persistence-access-allowlist.txt

# 追跡していない新しいファイルも数える(コミットの前に手元で落ちるように)。
counts=$(git ls-files --cached --others --exclude-standard 'qooViewer/*.swift' 'qooViewerTests/*.swift' | python3 -c '
import re, sys
# 数える書き方。名前は許可の残りの 2 列目。`.modelContext(` は `modelContext` に含めて数える。
TOKENS = [
    ("FetchDescriptor", r"\bFetchDescriptor\b"),
    ("ModelContext", r"\bModelContext\b"),
    ("modelContext", r"\bmodelContext\b"),
    # 保存(2026-12-08、段 1 のレビュー R1-1)。`modelContext` の語の数だけでは、窓口の insert・delete が増えて --write したときに紛れた
    # 保存を見分けられず、部品から借りた `storage.context.save()` は数える語が無く素通りした。名前に関わらず「…context.save(」を数える。
    ("context.save(", r"\b\w*[cC]ontext\.save\("),
    ("@Query", r"@Query\b"),
    (".modelContainer(", r"\.modelContainer\("),
    ("UserDefaults.standard", r"\bUserDefaults\.standard\b"),
    ("UserDefaults(suiteName:", r"\bUserDefaults\(suiteName:"),
    ("@AppStorage", r"@AppStorage\b"),
    ("applicationSupportDirectory", r"\bapplicationSupportDirectory\b"),
    ("cachesDirectory", r"\bcachesDirectory\b"),
    # 10 の @Model の型(QooViewerApp.modelTypes)。生成に限らず、型として名前を書くことも数える。
    ("BookReadingState", r"\bBookReadingState\b"),
    ("Bookmark", r"\bBookmark\b"),
    ("BookLayoutSettings", r"\bBookLayoutSettings\b"),
    ("PageLayoutOverride", r"\bPageLayoutOverride\b"),
    ("PageRotationOverride", r"\bPageRotationOverride\b"),
    ("BookMetadata", r"\bBookMetadata\b"),
    ("BookLibrary", r"\bBookLibrary\b"),
    ("BookCollection", r"\bBookCollection\b"),
    ("CollectionItem", r"\bCollectionItem\b"),
    ("FileRecord", r"\bFileRecord\b"),
]
compiled = [(name, re.compile(rx)) for name, rx in TOKENS]

def strip_comments(text):
    # /* … */ を消し、行ごとに // 以降のコメントと文字列の中身を消す(コメント・文字列の中で型の名前を書くのはアクセスではない。
    # 文字列の中の "https://" をコメントと取り違えない)。複数行の文字列(""")は行ごとに見るだけの近似。
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    out = []
    for line in text.split("\n"):
        in_str = False
        kept = []
        i = 0
        while i < len(line):
            c = line[i]
            if in_str:
                if c == "\\":
                    i += 2
                    continue
                if c == "\"":
                    in_str = False
                    kept.append(c)
                i += 1
                continue
            if c == "\"":
                in_str = True
                kept.append(c)
            elif line.startswith("//", i):
                break
            else:
                kept.append(c)
            i += 1
        out.append("".join(kept))
    return "\n".join(out)

for path in sys.stdin.read().split():
    text = strip_comments(open(path, encoding="utf-8").read())
    for name, rx in compiled:
        n = len(rx.findall(text))
        if n:
            print(f"{path}\t{name}\t{n}")
')

if [ "$mode" = "--write" ]; then
    {
        echo "# 保存先へ直に触る書き方の許可の残り(scripts/ci/check-persistence-access.sh)。ファイル<TAB>書き方<TAB>数。"
        echo "# 段ごとに減らし、段 9 で窓口・保存先の部品・組み立て・コンテナを作る所・起動前の移行・許したテストだけにする"
        echo "# (計画 docs/plans/db-access-plan-2026-12-07.md)。増やすのは段の作業表に理由を書いてから。"
        printf '%s\n' "$counts" | LC_ALL=C sort
    } > "$allowlist"
    ok "許可の残りを書き直した: $(printf '%s\n' "$counts" | grep -c .) 行"
    finish
    exit 0
fi

if [ ! -f "$allowlist" ]; then
    fail "$allowlist が無い"
    finish
fi

diff_out=$(diff <(grep -v '^#' "$allowlist" | LC_ALL=C sort) <(printf '%s\n' "$counts" | LC_ALL=C sort) || true)
if [ -n "$diff_out" ]; then
    fail "保存先への直のアクセスの数が許可の残りと違う(< 許可の残り / > 今のコード)。増えたなら窓口の関数を使う。減ったなら --write で許可の残りを減らす:"
    printf '%s\n' "$diff_out" | grep '^[<>]' >&2
else
    ok "保存先への直のアクセスは許可の残り($(grep -vc '^#' "$allowlist") 行)の中だけ"
fi

finish
