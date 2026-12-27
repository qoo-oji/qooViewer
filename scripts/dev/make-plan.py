#!/usr/bin/env python3
"""計画書を、毎回同じ手法・同じ構成で作る(2026-12-15、依頼者「毎回、計画書を同じ手法、同じ構成で生成しろ」)。

構成は TABLES だけが決める。表と箇条書きだけで、文章を書かない。
**必要最小限の決まり**: どの列も「読む者」(コード・テスト・依頼者の判断・依頼者が残せと言った記録)を持ち、読む者の無い列は置かない。
要求(.claude/requirements.md)は計画へ写さない ―― 要求は計画の列か、結果の確かめ(テスト・計測・--count・自分の点検)で満たす。
列を足したくなったら、まず読む者を書く。書けなければ足さない。

  make-plan.py --title T --ledger <build-ledger の出力>/ledger --types A,B [--callees S] [--compiler-sites F] --touch plan.touch.tsv > plan.md
      雛形を作る。触る所の一覧は計画に載せず、別のファイル(--touch)に出す(設計文書に実装の細目を載せない ―― 2026-12-15 に調べた
      設計文書の実践。755 行に手で「後」を書く欄は読む者がいなかった)。一覧は台帳(occ.tsv: 変える型の属性に触る関数、calls.tsv: 変える
      型を呼ぶ関数・その値を持つプロパティ)と、台帳の外のテストはコンパイラの一覧(F: `場所<TAB>行<TAB>欄`)から。
      台帳が出せないもの(新しいファイル・新しい関数・宣言の型だけが変わるプロパティ)は、計画の表 5 に手で足す。
  make-plan.py --check plan.md
      埋めた計画を確かめる: 表の並びと列 / 表の外の文章 / 表 2〜4 の各行に表 6 のテスト / 表 4 の候補が 2 つ以上で、選んだ形の差が最小。
  make-plan.py --consumed plan.md <base>
      実装を報告する前に確かめる(計画と同じ場所の plan.touch.tsv も読む):
      計画に無い変更(ファイル・関数の単位で、一覧と表 5 に無いもの)/ 既存テストの期待値の消失・既存テストの削除で、表 2 に結びつかないもの /
      アプリのコードが前より増えた(表 2 の
      「コードの量」の合意が無ければ)/ 表 3 の口と表 6 のテストがコードに無い。
  make-plan.py --count <base>
      前後の数(アプリの Swift の行・型の宣言・func。コメント・空行を除き、新しいファイルを含む)。前より増えたら形を見直す(要求 Q02・Q16)。

手順(毎回この順。2026-12-15 の DB 段 6 で通した順を書き残した)
  1. 台帳: `scripts/ledger/local.sh <dir>` で手元のビルドから `<dir>/out/ledger` を作る(CI では作らない ―― docs/16「作り方」)。
  2. 雛形: --types に変える @Model の型(設定の層なら NSUserDefaults・AppStorage)、--callees に窓口・ストアなど呼ばれる側の型を渡す。
     コンテナのファイルの層は --fs-files にファイルを `,` で並べる(そのファイルの中のファイル操作を、型を問わず一覧へ入れる)。出力は .claude/plans/<名前>-<日付>.md と .touch.tsv。
  3. 表を埋める。表 2 の「仕様の行」は docs・MANUAL の行番号まで書く。
  4. --check → 照合役(.claude/agents/spec-conformance-reviewer.md)→ 指摘を振り分けて直す。振り分けの表は <計画>.review.md に置く
     (計画のファイルに 7 つの表と最後の「## 引き継ぎ」のほかの節を足すと --check が落ちる)。
  5. 表 1・2 を依頼者に示し、合意を 1 問で伺う。
  6. 実装 → 全体のテスト(本体のリポジトリで、通常の署名で)。
  7. 保存データの読み書きの回数・メインの仕事が変わるなら、前後を同じテストで測る(数千〜数万件、時間は合否にせず添付と標準出力へ)。
     前の数は、計測のテストのファイルだけを残して `git stash push`(追跡しているファイルの変更だけ退避)→ 同じテストを流す →
     `git stash pop`。作業ツリー(.claude/worktrees)ではテストのホストが起動しないので使わない。結果はコミットメッセージに書く。
  8. --consumed と --count。出た所に合わせて表 3・5・6 と表 2 の「コードの量」を書き直す(下の書き方)。
  9. 照合役にもう一度 → 振り分け(同じ <計画>.review.md に追記)→ 報告。
 10. コミットの前に `scripts/ledger/local.sh` を通す(判定の要る差が出たら表に行を足す ―― docs/16「検査」)。push の前に、テストを含めて
     `QOO_CI_WARNINGS_AS_ERRORS=YES build-for-testing` で組んで警告 0 を確かめる(CI は警告を誤りにする。手元のテストの実行では確かめていない)。
     コミット・push・CI は依頼者に伺ってから。落ちる見込みの CI は回さない。

書き方(--check・--consumed が機械で照らすので、この形でないと通らない)
  - 表 3 の「口」: コードにある名前で書く(例 `legacyAnchors`・`init`)。先頭の語が func・@Test の行に無いと「コードに無い」と出る。
  - 表 3 の最後の列・表 5 の最後の列(要求 Q45「共通部品にあるものを新しく実装しない」): 既存の処理を移すなら移す元の関数と行、共通部品を
    使うならその名前、どちらも無ければ「無し」と調べた共通部品の場所(Services/ のどこを見たか)。空欄は --check が落とす。中身は照合役が
    Services/ と照らす。表 5 に無い新しい関数は --consumed が「計画に無い関数の変更」で止めるので、新しい関数はすべてこの列を通る。
  - 表 5: 1 行に 1 つの関数。「場所」はパスだけ(`(新)` や `・` で複数のファイルを並べない ―― 照合されない)。関数は --consumed が出した名前
    をそのまま書く。型の直下の let・import など囲む宣言の無い行は `(ファイルの先頭)`。テストのファイルは「関数」に何を変えたかを短く。
  - 表 6 の「テスト」: テストの関数名で始め、説明は直後の「(」の中に入れる(`oneRecordPerItem(…)`)。`・` で並べると先頭しか読まれない。
    自動のテストが無い行は、その理由を書いて表 7 に「根拠を求められた判断」として残す。
  - 期待値が消えた・消した既存のテストは、表 2 の番号を対象に持つ表 6 の行に関数名で書く。
  - 表 7 の外へ節を足さない(上の 4)。例外は最後の「## 引き継ぎ」(箇条書きだけ。CLAUDE.md の約束の置き場)。
"""
import collections
import os
import re
import subprocess
import sys

ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or "."

# (表の名前, [(列, 読む者)])
TABLES = [
    ("表 1 作業の要件", [("番号", "依頼者の判断"), ("要件", "コード")]),
    ("表 2 見える振る舞い・保存データの変化", [("番号", "テスト"), ("main", "依頼者の判断"), ("後", "コード"),
                                     ("影響先(画面・ファイル・保存データ・作り直せるデータ)", "依頼者の判断"),
                                     ("出る場所", "テスト(実機)"), ("仕様の行(docs・MANUAL)", "コード(文書の直し)")]),
    ("表 3 窓口の形", [("口", "コード"), ("シグネチャ", "コード"),
                   ("既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所)", "--check・照合役")]),
    ("表 4 統一の組", [("組", "コード"), ("今の扱いの種類", "コード"), ("候補(・区切り、2 つ以上)", "--check"),
                   ("候補ごとの残る差の数(・区切り)", "--check"), ("選んだ形(残る差が最小)", "コード"), ("残る差(表 2 の番号)", "依頼者の判断")]),
    ("表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)", [("場所", "--consumed"), ("関数", "--consumed"),
        ("共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」)", "--check・照合役")]),
    ("表 6 確かめ", [("対象(表 2 の番号・表 3 の口・表 4 の組)", "テスト"), ("テスト", "テスト"), ("CI か実機(実機なら理由と声かけ)", "テスト")]),
    ("表 7 別の課題", [("種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断)", "依頼者が残せと言った記録"),
                   ("内容", "依頼者が残せと言った記録"), ("根拠(事実)", "依頼者が残せと言った記録")]),
]


def headers(i):
    return [c for c, _ in TABLES[i][1]]


def table(header, rows):
    out = ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)]
    for r in rows:
        out.append("| " + " | ".join(c.replace("|", "\\|") for c in r) + " |")
    return "\n".join(out)


def touch_rows(ledger, types, callees, compiler_sites, fs_files=frozenset()):
    loc, names = {}, {}
    for line in open(os.path.join(ledger, "functions.tsv"), encoding="utf-8"):
        c = line.rstrip("\n").split("\t")
        names[c[0]] = c[1] if len(c) > 1 else c[0]
        if len(c) > 2 and ":" in c[2]:
            loc[c[0]] = (c[2].rsplit(":", 1)[0], c[1])
    ops = collections.defaultdict(set)
    for line in open(os.path.join(ledger, "occ.tsv"), encoding="utf-8"):
        c = line.rstrip("\n").split("\t")
        if len(c) < 9 or c[3] not in ("DB", "PREF", "FS"):
            continue
        if c[3] == "FS" and c[1] not in fs_files:
            continue
        parts = c[5].split("|")
        if len(parts) >= 3 and (parts[1] in types or c[3] == "FS"):
            ops[(c[1], (c[6] + "." if c[6] else "") + c[7])].add(f"{c[4]}:{parts[1]}.{parts[2]}")
    prefixes = {}
    for usr in names:
        for t in callees:
            m = re.match(r"(s:9qooViewer\d+" + re.escape(t) + r"[CVO])", usr)
            if m:
                prefixes[m.group(1)] = t
    for line in open(os.path.join(ledger, "calls.tsv"), encoding="utf-8"):
        a, b = line.rstrip("\n").split("\t")[:2]
        for pre, t in prefixes.items():
            if b.startswith(pre) and not a.startswith(pre):
                where = loc.get(a, ("(プロパティ)", a))
                ops[where].add(f"call:{t}.{names.get(b, '(型)') if b != pre else '(型)'}")
    rows = [[f, fn, ", ".join(sorted(o)), ""] for (f, fn), o in sorted(ops.items())]
    files = {f for (f, _) in ops}
    misses = set()
    if compiler_sites:
        for line in open(compiler_sites, encoding="utf-8"):
            c = line.rstrip("\n").split("\t")
            if len(c) >= 3:
                rows.append([f"{c[0]}:{c[1]}", "", f"read:{c[2]}(コンパイラ)", ""])
                if not c[0].startswith("qooViewerTests/") and c[0] not in files:
                    misses.add(c[0])
    return rows, sorted(misses)


def parse(path):
    sections, current, prose = collections.OrderedDict(), None, []
    for n, line in enumerate(open(path, encoding="utf-8").read().splitlines(), 1):
        if line.startswith("## "):
            current = line[3:].strip()
            sections[current] = []
        elif line.startswith("|") and current:
            sections[current].append([c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", line.strip()[1:-1])])
        elif line.strip() and not line.startswith(("# ", "- ")):
            prose.append(n)
    return sections, prose


def check(path):
    sections, prose = parse(path)
    problems = [f"{n}: 表と箇条書きの外の文章" for n in prose]
    # 最後の「## 引き継ぎ」(箇条書き)だけは許す ―― CLAUDE.md の「do it now or write it under the plan's「## 引き継ぎ」」。
    if list(sections) not in ([n for n, _ in TABLES], [n for n, _ in TABLES] + ["引き継ぎ"]):
        problems.append(f"表の並びが決まりと違う: {list(sections)}")
    body = {}
    for i, (name, _) in enumerate(TABLES):
        rows = sections.get(name, [])
        if not rows or rows[0] != headers(i):
            problems.append(f"{name}: 列が決まりと違う")
            continue
        body[name] = rows[2:]
    for r in body.get(TABLES[3][0], []):
        if len(r) < 5:
            continue
        cands, diffs = [c.strip() for c in r[2].split("・")], [d.strip() for d in r[3].split("・")]
        if len(cands) < 2 or len(cands) != len(diffs) or not all(d.isdigit() for d in diffs):
            problems.append(f"表 4: 「{r[0]}」の候補が 2 つ未満か、差の数と数が合わない")
        elif r[4] not in cands or int(diffs[cands.index(r[4])]) != min(int(d) for d in diffs):
            problems.append(f"表 4: 「{r[0]}」の選んだ形が、残る差の最も少ない候補でない")
    # 要求 Q45: 新しく書く口・関数は、共通部品に同じ働きが無いか調べた結果を必ず書く(空欄を通さない。中身は照合役が Services/ と照らす)
    for i in (2, 4):
        for r in body.get(TABLES[i][0], []):
            if r and r[0] and (len(r) < len(headers(i)) or not r[-1].strip()):
                problems.append(f"{TABLES[i][0]}: 「{r[0]} {r[1] if len(r) > 1 else ''}」の共通部品との重なりが空")
    tested = " ".join(r[0] for r in body.get(TABLES[5][0], []))
    for i in (1, 2, 3):
        for r in body.get(TABLES[i][0], []):
            if r and r[0] and r[0] not in tested:
                problems.append(f"{TABLES[i][0]}: 「{r[0]}」のテストが表 6 に無い")
    for p in problems:
        print(p)
    return len(problems)


def consumed(path, base):
    sections, _ = parse(path)
    changed = set(subprocess.run(["git", "diff", "--name-only", base], capture_output=True, text=True, cwd=ROOT).stdout.split())
    changed |= set(subprocess.run(["git", "ls-files", "--others", "--exclude-standard"], capture_output=True, text=True, cwd=ROOT).stdout.split())
    unused = []
    touch_path = re.sub(r"\.md$", "", path) + ".touch.tsv"
    touch = [l.rstrip("\n").split("\t") for l in open(touch_path, encoding="utf-8")] if os.path.exists(touch_path) else []
    if not touch:
        unused.append(f"触る所の一覧 {touch_path} が無い")
    rows5 = touch + [r[:2] for r in sections.get(TABLES[4][0], [])[2:] if r]
    code = subprocess.run(["git", "grep", "--untracked", "-h", "-e", "func ", "-e", "var ", "-e", "@Test"], capture_output=True, text=True, cwd=ROOT).stdout
    for i, col in ((2, 0), (5, 1)):
        for r in sections.get(TABLES[i][0], [])[2:]:
            name = re.sub(r"[`(].*", "", r[col]).strip()
            if name and name not in code:
                unused.append(f"{TABLES[i][0]}: 「{name}」がコードに無い")
    # 計画に無い変更(差分 − 表 5)。テストの有無に依らず拾う
    planned = {r[0].split(":")[0] for r in rows5 if r}
    for f in sorted(changed):
        if f.endswith(".swift") and f not in planned:
            unused.append(f"計画に無い変更: {f}(一覧と表 5 に無い)")
    # 計画に無い関数の変更(ファイルは計画にあっても、表 5 に無い関数を変えたら止める)。行を囲む宣言(func・init・var・let・subscript)の名前で照らす
    planned_funcs = collections.defaultdict(set)
    for r in rows5:
        if len(r) > 1 and r[1] == "(ファイルの先頭)":
            # 型の直下の let や import など、囲む宣言(func・init・var・let・subscript)が無い行
            planned_funcs[r[0].split(":")[0]].add(r[1])
        elif len(r) > 1 and r[1]:
            name = re.sub(r"^(?:getter|setter|modify|_modify|didSet|willSet|init):", "", r[1].split("(")[0].split(".")[-1])
            planned_funcs[r[0].split(":")[0]].add(name or "init")
    decl = re.compile(r"^\s*(?:@[\w()\": ,.]+\s+)*(?:(?:public|private|fileprivate|internal|static|class|final|nonisolated|override|mutating|lazy|convenience|required|@MainActor)\s+)*(?:func\s+(\w+)|(init)\b|var\s+(\w+)|let\s+(\w+)|subscript)")
    def enclosing(lines, ln):
        for k in range(min(ln, len(lines)) - 1, -1, -1):
            m = decl.match(lines[k])
            indent = len(lines[k]) - len(lines[k].lstrip())
            # 型の直下の宣言だけ(関数の中のローカルな var は囲む宣言ではない)。入れ子の型の中は 8 まで
            if m and (indent <= 4 or (indent <= 8 and not (m.group(3) or m.group(4)))):
                return next((g for g in m.groups() if g), "subscript")
        return "(ファイルの先頭)"
    for f in sorted(changed):
        if not (f.startswith("qooViewer/") and f.endswith(".swift")) or f not in planned:
            continue
        hunks = subprocess.run(["git", "diff", "-U0", base, "--", f], capture_output=True, text=True, cwd=ROOT).stdout
        after = open(os.path.join(ROOT, f), encoding="utf-8").read().splitlines() if os.path.exists(os.path.join(ROOT, f)) else []
        before = subprocess.run(["git", "show", f"{base}:{f}"], capture_output=True, text=True, cwd=ROOT).stdout.splitlines()
        names = set()
        for m in re.finditer(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))?", hunks, re.M):
            for start, n, lines in ((int(m.group(1)), int(m.group(2) or 1), before), (int(m.group(3)), int(m.group(4) or 1), after)):
                for ln in range(start, start + n):
                    if ln - 1 < len(lines) and lines[ln - 1].strip() and not lines[ln - 1].strip().startswith("//"):
                        names.add(enclosing(lines, ln))
        if not hunks.strip() and not before:
            # 新しいファイル(未追跡なら git diff に出ない): 中の宣言をすべて照らす ―― 要求 Q45(新しい関数は必ず表 5 の重なりの列を通る)
            for ln in range(1, len(after) + 1):
                if after[ln - 1].strip() and not after[ln - 1].strip().startswith("//"):
                    names.add(enclosing(after, ln))
        for name in sorted(names - planned_funcs.get(f, set())):
            unused.append(f"計画に無い関数の変更: {f} {name}(一覧と表 5 に無い)")
    # 合意していない振る舞いの変化: 既存テストの期待値(#expect・#require の中の文字列・数・true/false/nil)が消えたら、
    # その関数は表 2 の番号を対象に持つ表 6 の行のテストでなければならない。呼び方の書き換え(口の移し替え)は期待値が残るので拾わない
    agreed_numbers = {r[0] for r in sections.get(TABLES[1][0], [])[2:] if r and r[0]}
    agreed_tests = " ".join(r[1] for r in sections.get(TABLES[5][0], [])[2:]
                            if len(r) > 1 and any(n in r[0] for n in agreed_numbers))
    # 期待の行だけ(#require(…).name = … のような準備の代入は除く)
    asserts = lambda l: "#expect(" in l or ("#require(" in l and not re.search(r"\)\s*\.\w+\s*=[^=]", l))
    # 数は閉包の引数の略記(`$0`)を除く(期待値ではない)
    lit = re.compile(r'"[^"]*"|(?<!\$)\b\d+(?:\.\d+)?\b|\btrue\b|\bfalse\b|\bnil\b')
    for f in sorted(changed):
        if not (f.startswith("qooViewerTests/") and f.endswith(".swift")):
            continue
        hunks = subprocess.run(["git", "diff", "-U0", base, "--", f], capture_output=True, text=True, cwd=ROOT).stdout
        removed = collections.Counter(x for l in hunks.splitlines() if l.startswith("-") and not l.startswith("---")
                                      and asserts(l) for x in lit.findall(l))
        added = collections.Counter(x for l in hunks.splitlines() if l.startswith("+") and not l.startswith("+++")
                                    and asserts(l) for x in lit.findall(l))
        lost = removed - added
        if not lost:
            continue
        before = subprocess.run(["git", "show", f"{base}:{f}"], capture_output=True, text=True, cwd=ROOT).stdout.splitlines()
        names = set()
        for m in re.finditer(r"^@@ -(\d+)(?:,(\d+))?", hunks, re.M):
            start, n = int(m.group(1)), int(m.group(2) or 1)
            for ln in range(start, start + n):
                if ln - 1 < len(before) and asserts(before[ln - 1]) and set(lit.findall(before[ln - 1])) & set(lost):
                    for k in range(ln - 1, -1, -1):
                        fm = re.match(r"\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:\w+\s+)*func\s+(\w+)", before[k])
                        if fm:
                            names.add(fm.group(1))
                            break
        for name in sorted(names) or ["(関数を特定できない)"]:
            if name not in agreed_tests:
                unused.append(f"期待値が消えた既存テスト: {f} {name}(表 2 の番号を対象に持つ表 6 の行に無い)")
    # 消えた既存テスト(期待値の文字が無いテストも拾う): 基準にあった @Test の関数が今は無い
    testfn = re.compile(r"@Test\b[^\n]*\n(?:\s*@[^\n]*\n)*\s*(?:\w+\s+)*func\s+(\w+)")
    for f in sorted(changed):
        if not (f.startswith("qooViewerTests/") and f.endswith(".swift")):
            continue
        before = subprocess.run(["git", "show", f"{base}:{f}"], capture_output=True, text=True, cwd=ROOT)
        if before.returncode:
            continue
        now = open(os.path.join(ROOT, f), encoding="utf-8").read() if os.path.exists(os.path.join(ROOT, f)) else ""
        for name in sorted(set(testfn.findall(before.stdout)) - set(testfn.findall(now))):
            if name not in agreed_tests:
                unused.append(f"消えた既存テスト: {f} {name}(表 2 の番号を対象に持つ表 6 の行に無い)")
    # 増えた分: 減らすか、表 2 に「コードの量」の行を載せて合意を取る
    grown = [label for label, a, d in count(base, quiet=True) if a > d]
    if grown and not any("コードの量" in " ".join(r) for r in sections.get(TABLES[1][0], [])[2:]):
        unused.append(f"前より増えた: {'・'.join(grown)}(減らすか、表 2 に「コードの量」の行を載せて合意を取る)")
    for u in unused:
        print(u)
    return len(unused)


def count(base, quiet=False):
    # アプリのコードだけ(テストは数えない ―― 要求 Q02 は実装・保守のコスト)。コメントと空行は数えない。
    # 新しいファイル(未追跡)も数える。
    diff = subprocess.run(["git", "diff", base, "--", "qooViewer/*.swift"], capture_output=True, text=True, cwd=ROOT).stdout
    new_files = subprocess.run(["git", "ls-files", "--others", "--exclude-standard", "--", "qooViewer/*.swift"],
                               capture_output=True, text=True, cwd=ROOT).stdout.split()
    code = lambda s: s.strip() and not s.strip().startswith("//")
    plus = [l[1:] for l in diff.splitlines() if l.startswith("+") and not l.startswith("+++") and code(l[1:])]
    minus = [l[1:] for l in diff.splitlines() if l.startswith("-") and not l.startswith("---") and code(l[1:])]
    for f in new_files:
        plus += [l for l in open(os.path.join(ROOT, f), encoding="utf-8").read().splitlines() if code(l)]
    typ = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:public|private|fileprivate|internal|final|nonisolated)\s+)*(class|struct|enum|protocol|actor)\s+\w")
    fn = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:public|private|fileprivate|internal|static|final|nonisolated|override|mutating)\s+)*func\s")
    out = []
    for label, pat in (("行", None), ("型の宣言", typ), ("func", fn)):
        a = len(plus) if pat is None else sum(1 for l in plus if pat.match(l))
        d = len(minus) if pat is None else sum(1 for l in minus if pat.match(l))
        out.append((label, a, d))
        if not quiet:
            print(f"{label}\t+{a}\t-{d}\t差 {a - d:+d}")
    return out


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        sys.exit(1 if check(sys.argv[2]) else 0)
    if len(sys.argv) == 4 and sys.argv[1] == "--consumed":
        sys.exit(1 if consumed(sys.argv[2], sys.argv[3]) else 0)
    if len(sys.argv) == 3 and sys.argv[1] == "--count":
        count(sys.argv[2])
        return
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--title", required=True)
    ap.add_argument("--ledger", required=True)
    ap.add_argument("--types", required=True)
    ap.add_argument("--callees", default="")
    ap.add_argument("--compiler-sites", default="")
    ap.add_argument("--fs-files", default="")
    ap.add_argument("--touch", required=True)
    a = ap.parse_args()
    rows5, misses = touch_rows(a.ledger, set(a.types.split(",")), [t for t in a.callees.split(",") if t], a.compiler_sites,
                               frozenset(f for f in a.fs_files.split(",") if f))
    with open(a.touch, "w", encoding="utf-8") as out:
        for r in rows5:
            out.write("\t".join(r[:3]) + "\n")
    print(f"# {a.title}\n")
    for i, (name, _) in enumerate(TABLES):
        rows = [["台帳の漏れ", f"{m}(コンパイラに出て台帳に無い)", ""] for m in misses] if i == 6 else []
        print(f"## {name}\n\n{table(headers(i), rows)}\n")


if __name__ == "__main__":
    main()
