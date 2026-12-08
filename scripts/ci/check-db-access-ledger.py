#!/usr/bin/env python3
"""保存データの読み書きの共通化: 仕様と点検表のすべてのマスに、テスト・検査・理由のどれかが付いているかを確かめる。

計画 docs/plans/db-access-plan-2026-12-07.md §2。台帳は docs/plans/db-access-ledger.tsv(1 マス 1 行)。

    scripts/ci/check-db-access-ledger.py                  # 検査(「未」が 1 件でもあれば落ちる ―― 段 10 の形)
    scripts/ci/check-db-access-ledger.py --allow-pending  # 検査(「未」は件数を出すだけ ―― 段の途中)
    scripts/ci/check-db-access-ledger.py --write          # 表からマスを作り直して台帳を書き換える(状態と根拠は引き継ぐ)

マスの一覧は、毎回、仕様と点検表の markdown の表から作り直す(人が台帳へ書き写すと、表の行を足したときに漏れる)。
どの表のどの列をマスとして数えるかは下の TABLES に書く。表の見出しの行(列の名前の並び)で表を見分ける。

検査すること:
  1. 表にあって台帳に無いマス・台帳にあって表に無いマス・同じ名前のマスが 2 つ ―― 落ちる
  2. 台帳の「今の値」が表のマスと違う(表を直したのに台帳を見直していない)―― 落ちる
  3. 状態は 済 / 該当しない / 範囲外 / 未 の 4 つだけ。済・該当しない・範囲外は根拠が要る
  4. 済の根拠: 「ファイル名.swift.関数名」なら qooViewerTests の中のそのファイルに、その名前の関数が @Test として在ること。
     「check-….sh」「check-….py」なら scripts/ci/ に在って check-all.sh から呼ばれていること。根拠は「; 」で区切って複数書ける
  5. 未が残っている(--allow-pending の無いとき)
  6. 点検表 D2(ファイルごとのマス)を済にしたのに、そのファイルがもう無い ―― 落ちる(無いファイルは「該当しない」と理由。2026-12-08、
     段 5e-I のレビュー R5eI-4 ―― 消えたファイルの行を済にしていた)

--write で値の変わったマスは、状態が「未」でなければ「未」へ戻し、根拠の頭に「(値が変わった)」を付けて前の根拠を残す
(表の言うことが変わったのだから、根拠のテストが今もそれを確かめているかを見直させる)。
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True,
                           cwd=Path(__file__).resolve().parent, check=True).stdout.strip())
SPEC = ROOT / "docs/plans/db-access-spec-2026-12-07.md"
CHECKLIST = ROOT / "docs/plans/db-access-wait-checklist-2026-12-07.md"
LEDGER = ROOT / "docs/plans/db-access-ledger.tsv"
TESTS = ROOT / "qooViewerTests"
CHECK_ALL = ROOT / "scripts/ci/check-all.sh"
# 表 A をテストの資料にしたもの(段 6 の登録表のテストが期待値に使う ―― 計画 §3)。--write で作り、検査で表と合っているかを見る。
TABLE_A_SWIFT = ROOT / "qooViewerTests/Support/TableAExpectations.generated.swift"

STATUSES = ("済", "該当しない", "範囲外", "未")
HEADER = ("マス", "今の値", "状態", "根拠")


@dataclass(frozen=True)
class TableRule:
    """1 つの表をどうマスに分けるか。

    prefix: マスの名前の頭。header: 見出しの行の最初の数列(これで表を見分ける)。
    skip: マスとして数えない列(行の名前の列は常に除く)。per_row: 1 行を 1 マスとする(値は行の残りの列をつないだもの)。
    expect: 文書の中に、この見出しの表がいくつあるか(数が合わなければ落ちる ―― 表の見出しを変えて取りこぼすのを防ぐ)。
    """
    prefix: str
    source: Path
    header: tuple[str, ...]
    skip: tuple[str, ...] = ()
    per_row: bool = False
    expect: int = 1
    heading_key: bool = False  # マスの名前に、表の直前の見出しの記号を挟む(§5.3 の S1・S2 の表は見出しが同じ)
    dash_rows: str = "error"   # 行の名前が「―」の行: "skip"(点検表の拾い違いの並び)/ "second"(2 列目を名前にする)/ "error"


TABLES: tuple[TableRule, ...] = (
    # 表 0-1・0-2・0-3(仕様 §5.1)。「止める所」はマスではなく今のコードの判定の場所。
    TableRule("T01", SPEC, ("窓と本", "読む"), skip=("止める所(今 = 後)",)),
    TableRule("T02", SPEC, ("機能の状態",), skip=("止める所(今 = 後)",)),
    TableRule("T03", SPEC, ("プロセス",), skip=("止める所(今 = 後)",)),
    # 表 A(仕様 §5.2)。種類の性質(用途・由来・重さ・保存先)と今の窓口は分類で、マスは保存先をまたぐ操作への参加の列。
    TableRule("A", SPEC, ("#", "種類", "用途"), skip=("種類", "用途", "由来", "重さ", "窓口(今)"),
              dash_rows="second"),                                                                     # SwiftData
    TableRule("A", SPEC, ("#", "種類", "保存先"), skip=("種類", "保存先", "用途", "由来", "重さ", "窓口(今)"),
              dash_rows="second"),                                                                     # ファイル
    TableRule("A", SPEC, ("#", "種類(キー)"), skip=("種類(キー)", "用途", "由来", "重さ", "窓口(今)"),
              dash_rows="second"),                                                                     # UserDefaults
    # §5.3 の S1・S2 の操作(O1〜O13)。1 操作 1 マス(今 → 後)。S3〜S7 は種類 × 列。
    TableRule("A53", SPEC, ("操作", "今", "後"), per_row=True, expect=2, heading_key=True),
    TableRule("A53", SPEC, ("種類", "消す(1 冊)")),
    # 表 E(仕様 §5.4)。受け手 × 種類と、SwiftData の外の種類の知らせ(1 行 1 マス)。
    TableRule("E", SPEC, ("受け手", "S1 読書位置")),
    TableRule("E", SPEC, ("種類", "知らせ", "受け手"), per_row=True),
    # 表 B(仕様 §6)。「現実」は起きるかの分類で、マスではない。
    TableRule("B", SPEC, ("出来事", "現実", "S1 読書位置"), skip=("現実",)),
    TableRule("B", SPEC, ("出来事", "現実", "設定"), skip=("現実",)),
    # 表 C(仕様 §7.2・§7.3)。
    TableRule("C", SPEC, ("行", "E1 本を開く")),
    TableRule("C", SPEC, ("行", "E4 ほかの所が保存データを消した")),
    # 表 D と §8.2(仕様 §8)。1 箇所 1 マス。
    TableRule("D", SPEC, ("#", "箇所", "今していること"), per_row=True),
    TableRule("D2", SPEC, ("ファイル", "名前で書く `@Model` の型"), per_row=True),
    # §9 の変わるマス(9.1 と 9.2)。
    TableRule("V", SPEC, ("#", "変わること", "利用者に見える違い", "根拠", "現実"), per_row=True),
    TableRule("V", SPEC, ("#", "変わること", "利用者に見える違い", "根拠", "決め方"), per_row=True),
    # 点検表 §3(3.1〜3.5 の 5 つの表)。「場所」は行の説明で、マスは待ち・K1〜K6。
    TableRule("W", CHECKLIST, ("#", "場所", "待ち"), skip=("場所",), expect=5, dash_rows="skip"),
)

# 行・列の名前: 先頭の語が記号(S1・K12a・E1a・D-3・U7・O4・A1・E2・E3 など)ならその記号、そうでなければ文字列全体。
ID_TOKEN = re.compile(r"^[A-Z][A-Za-z0-9]*(?:-\d+)?[a-z]?(?:[・〜][A-Z][A-Za-z0-9]*[a-z]?)*$")


def plain(cell: str) -> str:
    cell = cell.strip()
    cell = re.sub(r"^\*\*(.*)\*\*$", r"\1", cell)
    return cell.strip()


def key_of(label: str) -> str:
    label = plain(label)
    first = label.split(" ", 1)[0].strip("`*")
    if ID_TOKEN.match(first):
        return first
    return label


def split_row(line: str) -> list[str]:
    body = line.strip()
    if body.startswith("|"):
        body = body[1:]
    if body.endswith("|"):
        body = body[:-1]
    # `\|` は表の中の縦棒。いったん置き換えてから分ける。
    parts = body.replace("\\|", "\x00").split("|")
    return [p.replace("\x00", "|").strip() for p in parts]


def tables_in(path: Path):
    """(開始行, 直前の見出し, 見出しの列, 行の列のリスト) を順に返す。"""
    lines = path.read_text(encoding="utf-8").split("\n")
    i = 0
    heading = ""
    while i < len(lines):
        if lines[i].startswith("#"):
            heading = lines[i].lstrip("#").strip()
        if lines[i].startswith("|") and i + 1 < len(lines) and re.match(r"^\|\s*:?-{3}", lines[i + 1]):
            start = i + 1
            header = split_row(lines[i])
            rows = []
            j = i + 2
            while j < len(lines) and lines[j].startswith("|"):
                rows.append((j + 1, split_row(lines[j])))
                j += 1
            yield start, heading, header, rows
            i = j
        else:
            i += 1


def merged(row: list[str], width: int) -> list[str] | None:
    """「| 値 ||||」のように右へつないだマスを、つないだ列すべてに同じ値を入れて見出しの幅にそろえる。

    markdown の表には列をつなぐ書き方が無いので、仕様・点検表では「値の後ろに空のマスを続ける」形で、1 つの値が右の列すべてに
    及ぶことを書いている(例: 表 A の F12「範囲外」、表 B の「表 C の各行」)。列が見出しより多いのは、つないだ所の縦棒が 1 本多いため。
    """
    if len(row) > width:
        if any(c for c in row[width:]):
            return None
        row = row[:width]
    elif len(row) < width:
        row = row + [""] * (width - len(row))
    # 末尾の空のマスの並びは、直前の値がつながったもの。
    end = len(row)
    while end > 1 and row[end - 1] == "":
        end -= 1
    if end < len(row):
        row = row[:end] + [row[end - 1]] * (len(row) - end)
    return row


def resolve_references(row: list[str], previous_row: list[str] | None) -> list[str]:
    """「同上」(上の行の同じ列)・「同左」(同じ行の左の列)を、指す先の文で書き添える(2026-12-07 の自己レビュー)。

    台帳の「今の値」が「同上」のままだと、指す先のマスを直しても台帳の値が変わらず、根拠のテストを見直させる検査(値が変われば
    「未」へ戻す)が働かない。「同上。…」「同左。…」のように続きのある書き方は、指す先の文に続きを足す。
    """
    out: list[str] = []
    for index, raw in enumerate(row):
        value = plain(raw)
        for word, source in (("同上", (previous_row[index] if previous_row and index < len(previous_row) else None)),
                             ("同左", (out[index - 1] if index > 1 else None))):
            if source is not None and (value == word or value.startswith(word + "。") or value.startswith(word + "(")):
                rest = value[len(word):]
                if rest.startswith("。"):
                    rest = rest[1:]
                    value = f"〔{word}: {source}〕" + (f"。{rest}" if rest else "")
                else:
                    value = f"〔{word}: {source}〕{rest}"
                break
        out.append(value)
    return out


@dataclass
class Cell:
    name: str
    value: str
    where: str  # 文書と行番号(落ちたときの案内)


def build_cells() -> tuple[list[Cell], list[str]]:
    cells: list[Cell] = []
    problems: list[str] = []
    found = {id(rule): 0 for rule in TABLES}
    for source in (SPEC, CHECKLIST):
        for start, heading, header, rows in tables_in(source):
            matched = [r for r in TABLES if r.source == source and tuple(header[:len(r.header)]) == r.header]
            if not matched:
                continue
            if len(matched) > 1:
                problems.append(f"{source.name}:{start}: 見出しが 2 つの規則に当てはまる({', '.join(r.prefix for r in matched)})")
                continue
            rule = matched[0]
            found[id(rule)] += 1
            prefix = rule.prefix
            if rule.heading_key:
                prefix += ":" + key_of(heading)
            # 同じ記号の行が 2 つある表(表 B の E8 の「足す」と「上書き」)は、その行だけ文字列全体を名前にする。
            short = [key_of(r[0]) for _, r in rows]
            previous_row: list[str] | None = None
            for lineno, row in rows:
                where = f"{source.name}:{lineno}"
                row = merged(row, len(header))
                if row is None:
                    problems.append(f"{where}: 列の数が見出しと違う(見出しは {len(header)} 列)")
                    continue
                row_key = key_of(row[0])
                if short.count(row_key) > 1 and row_key not in ("―", "-", ""):
                    row_key = plain(row[0])
                if row_key in ("―", "-", ""):
                    if rule.dash_rows == "skip":
                        continue
                    if rule.dash_rows == "second":
                        row_key = "―" + plain(row[1])
                    else:
                        problems.append(f"{where}: 行の名前が「―」")
                        continue
                if rule.per_row:
                    value = " | ".join(plain(c) for c in row[1:])
                    cells.append(Cell(f"{prefix}:{row_key}", value, where))
                    continue
                resolved = resolve_references(row, previous_row)
                previous_row = resolved
                for col, value in zip(header[1:], resolved[1:]):
                    if col in rule.skip:
                        continue
                    cells.append(Cell(f"{prefix}:{row_key}:{key_of(col)}", value, where))
    for rule in TABLES:
        if found[id(rule)] != rule.expect:
            problems.append(f"{rule.source.name}: 見出し {' | '.join(rule.header)} の表が {found[id(rule)]} 個(見込みは {rule.expect} 個)。"
                            "表の見出しを変えたなら check-db-access-ledger.py の TABLES も直す")
    seen: dict[str, str] = {}
    for c in cells:
        if c.name in seen:
            problems.append(f"同じ名前のマスが 2 つ: {c.name}({seen[c.name]} と {c.where})")
        else:
            seen[c.name] = c.where
    return cells, problems


def table_a_rows() -> list[tuple[str, str, dict[str, str]]]:
    """表 A の行を (保存先の節, 種類の記号, {列の見出し: 値}) で返す(つないだマスは広げる)。"""
    storage_by_header = {"用途": "SwiftData", "保存先": "File", "種類(キー)": "UserDefaults"}
    out = []
    for start, heading, header, rows in tables_in(SPEC):
        rule = next((r for r in TABLES if r.prefix == "A" and r.source == SPEC
                     and tuple(header[:len(r.header)]) == r.header), None)
        if rule is None:
            continue
        storage = storage_by_header[rule.header[2] if len(rule.header) > 2 else rule.header[1]]
        previous_row: list[str] | None = None
        for _, row in rows:
            row = merged(row, len(header))
            if row is None:
                continue
            key = key_of(row[0])
            if key in ("―", "-", ""):
                key = "―" + plain(row[1])
            resolved = resolve_references(row, previous_row)
            previous_row = resolved
            out.append((storage, key, dict(zip(header[1:], resolved[1:]))))
    return out


def swift_string(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def table_a_swift() -> str:
    lines = [
        "// 生成したファイル。手で直さない。仕様 docs/plans/db-access-spec-2026-12-07.md の表 A(§5.2)から",
        "// scripts/ci/check-db-access-ledger.py --write が作る(表を直したら作り直す。古いままだと check-all.sh が落ちる)。",
        "// 段 6 の登録表のテスト(計画 docs/plans/db-access-plan-2026-12-07.md §3)が、種類ごとの期待値として読む。",
        "",
        "nonisolated enum TableAExpectations {",
        "    struct Row: Sendable {",
        "        /// 保存先の節(\"SwiftData\" / \"File\" / \"UserDefaults\")。",
        "        let storage: String",
        "        /// 種類の記号(S1・K12a・F3 など。記号の無い行は「―」+ 種類の文)。",
        "        let kind: String",
        "        /// 列の見出し → マスの文(表のまま)。",
        "        let columns: [String: String]",
        "    }",
        "",
        "    static let rows: [Row] = [",
    ]
    for storage, kind, cols in table_a_rows():
        pairs = ", ".join(f"{swift_string(k)}: {swift_string(v)}" for k, v in cols.items())
        lines.append(f"        Row(storage: {swift_string(storage)}, kind: {swift_string(kind)}, columns: [{pairs}]),")
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


def read_ledger() -> list[list[str]]:
    if not LEDGER.exists():
        return []
    lines = LEDGER.read_text(encoding="utf-8").split("\n")
    out = []
    for n, line in enumerate(lines, 1):
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if tuple(parts) == HEADER:
            continue
        if len(parts) != 4:
            raise SystemExit(f"FAIL: {LEDGER.name}:{n}: 列が 4 つでない")
        out.append(parts)
    return out


def write_ledger(rows: list[list[str]]) -> None:
    text = ["# 保存データの読み書きの共通化の台帳(1 マス 1 行)。計画 docs/plans/db-access-plan-2026-12-07.md §2。",
            "# マスの一覧と「今の値」は scripts/ci/check-db-access-ledger.py --write が表から作る。手で書くのは「状態」と「根拠」だけ。",
            "\t".join(HEADER)]
    for r in rows:
        text.append("\t".join(x.replace("\t", " ").replace("\n", " ") for x in r))
    LEDGER.write_text("\n".join(text) + "\n", encoding="utf-8")


def test_functions() -> dict[str, str]:
    """qooViewerTests の各ファイルの中身(根拠の確かめに使う)。キーはファイル名。"""
    out = {}
    for p in TESTS.rglob("*.swift"):
        out.setdefault(p.name, "")
        out[p.name] += p.read_text(encoding="utf-8")
    return out


def has_test(text: str, func: str) -> bool:
    """`func 名(` の前、別の `func` が出てくるまでの間に `@Test` がある(`@Test(` が複数行に渡る書き方・属性やコメントを挟む書き方も)。"""
    for m in re.finditer(r"\bfunc\s+" + re.escape(func) + r"\s*\(", text):
        before = text[:m.start()]
        previous_func = before.rfind("func ")
        window = before[previous_func + 1:] if previous_func >= 0 else before
        if "@Test" in window:
            return True
    return False


def check_evidence(evidence: str, files: dict[str, str], check_all: str) -> list[str]:
    errs = []
    for item in [e.strip() for e in evidence.split(";") if e.strip()]:
        item = re.sub(r"\(.*\)$", "", item).strip()  # 引数の注記「関数名(引数)」を外す
        if re.match(r"^check-[\w-]+\.(sh|py)$", item):
            if not (ROOT / "scripts/ci" / item).exists():
                errs.append(f"検査 {item} が scripts/ci/ に無い")
            elif item not in check_all:
                errs.append(f"検査 {item} が check-all.sh から呼ばれていない")
            continue
        m = re.match(r"^([\w+]+\.swift)\.(\w+)$", item)
        if not m:
            errs.append(f"根拠「{item}」の形が読めない(「ファイル名.swift.関数名」か「check-….sh」)")
            continue
        file, func = m.groups()
        if file not in files:
            errs.append(f"{file} が qooViewerTests に無い")
        elif not has_test(files[file], func):
            errs.append(f"{file} に @Test の {func} が無い")
    return errs


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--allow-pending", action="store_true")
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    cells, problems = build_cells()
    if problems:
        for p in problems:
            print(f"FAIL: {p}", file=sys.stderr)
        return 1

    ledger = read_ledger()
    by_name = {r[0]: r for r in ledger}

    if args.write:
        rows = []
        changed = added = 0
        for c in cells:
            old = by_name.get(c.name)
            if old is None:
                rows.append([c.name, c.value, "未", ""])
                added += 1
            elif old[1] != c.value and old[2] != "未":
                rows.append([c.name, c.value, "未", f"(値が変わった){old[3]}"])
                changed += 1
            else:
                rows.append([c.name, c.value, old[2], old[3]])
        dropped = len(set(by_name) - {c.name for c in cells})
        write_ledger(rows)
        TABLE_A_SWIFT.write_text(table_a_swift(), encoding="utf-8")
        print(f"wrote {TABLE_A_SWIFT.relative_to(ROOT)}")
        print(f"wrote {LEDGER.relative_to(ROOT)}: {len(rows)} マス(新しく {added}、値が変わって未へ戻した {changed}、表から消えた {dropped})")
        return 0

    failures = 0

    def fail(msg: str) -> None:
        nonlocal failures
        failures += 1
        print(f"FAIL: {msg}", file=sys.stderr)

    names = {c.name for c in cells}
    missing = [c for c in cells if c.name not in by_name]
    extra = [n for n in by_name if n not in names]
    if missing:
        fail(f"表にあって台帳に無いマスが {len(missing)} 個(例: {', '.join(c.name for c in missing[:5])})。--write で足す")
    if extra:
        fail(f"台帳にあって表に無いマスが {len(extra)} 個(例: {', '.join(extra[:5])})。--write で消す")
    if len(by_name) != len(ledger):
        fail("台帳に同じマスの行が 2 つある")

    stale = [c for c in cells if c.name in by_name and by_name[c.name][1] != c.value]
    if stale:
        fail(f"表のマスの値が台帳と違う: {len(stale)} 個(例: {', '.join(c.name + ' ' + c.where for c in stale[:5])})。"
             "--write で写し直し、根拠のテストが今の値を確かめているか見直す")

    if not TABLE_A_SWIFT.exists() or TABLE_A_SWIFT.read_text(encoding="utf-8") != table_a_swift():
        fail(f"{TABLE_A_SWIFT.relative_to(ROOT)} が表 A と合っていない。--write で作り直す")

    files = test_functions()
    check_all = CHECK_ALL.read_text(encoding="utf-8")
    counts = {s: 0 for s in STATUSES}
    for name, value, status, evidence in ledger:
        if status not in STATUSES:
            fail(f"{name}: 状態「{status}」は {' / '.join(STATUSES)} のどれでもない")
            continue
        counts[status] += 1
        if status in ("該当しない", "範囲外") and not evidence.strip():
            fail(f"{name}: {status}の根拠(理由)が空")
        if status == "済":
            if not evidence.strip():
                fail(f"{name}: 済の根拠(テストか検査の名前)が空")
            if name.startswith("D2:") and not (ROOT / "qooViewer" / name[3:]).exists():
                fail(f"{name}: 済だがファイルが無い(無いファイルは「該当しない」と理由を書く)")
            for e in check_evidence(evidence, files, check_all):
                fail(f"{name}: {e}")

    summary = ", ".join(f"{s} {counts[s]}" for s in STATUSES)
    if counts["未"] and not args.allow_pending:
        fail(f"未のマスが {counts['未']} 個残っている")
    if failures:
        print(f"台帳: {len(ledger)} マス({summary})", file=sys.stderr)
        return 1
    print(f"ok:   台帳の {len(ledger)} マスが仕様と点検表の表と合っている({summary})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
