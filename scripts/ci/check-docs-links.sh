#!/bin/bash
# docs/ に仕様書だけがあることと、docs/・.claude/plans/ の Markdown にある相対リンクの先が実在することを確かめる。
#
# docs/README「本書はソースを指す地図」。ファイル名の変更や章の分割でリンクが切れても
# 誰も気づかないので、ここで拾う。見出しアンカー(#…)は確かめない(見出しの書き換えで
# 頻繁に変わるうえ、切れても致命的ではない)。http(s) と mailto は対象外。
#
# docs/ に置くのは仕様書だけ(README.md と NN-*.md)。作業の計画・調査・監査の記録は .claude/plans/ へ
# (2026-12-24、依頼者の判断。混ざっていて、文書の点検のたびに対象の取り違えが起きた)。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 - <<'EOF'
import os, re, sys

link = re.compile(r"\]\(([^)\s]+)\)")
failed = 0
checked = 0
for root, _, files in os.walk("docs"):
    for name in sorted(files):
        path = os.path.join(root, name)
        if name != ".DS_Store" and not re.fullmatch(r"docs/(README|\d\d-[a-z0-9-]+)\.md", path):
            failed += 1
            print("FAIL: %s は仕様書ではない(作業の記録は .claude/plans/ へ)" % path, file=sys.stderr)

for root, _, files in list(os.walk("docs")) + list(os.walk(".claude/plans")):
    for name in sorted(files):
        if not name.endswith(".md"):
            continue
        path = os.path.join(root, name)
        text = open(path, encoding="utf-8").read()
        for target in link.findall(text):
            if target.startswith(("http://", "https://", "mailto:", "#")):
                continue
            target = target.split("#", 1)[0]
            checked += 1
            resolved = os.path.normpath(os.path.join(root, target))
            if not os.path.exists(resolved):
                failed += 1
                print("FAIL: %s → %s が存在しない" % (path, target), file=sys.stderr)
if failed == 0:
    print("ok:   docs/ は仕様書だけで、相対リンク %d 件はすべて実在する(.claude/plans/ を含む)" % checked)
sys.exit(1 if failed else 0)
EOF
