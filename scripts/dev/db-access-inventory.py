#!/usr/bin/env python3
"""保存データの読み書きの共通化の洗い出しの道具(2026-12-07、段 0 で作り直した ―― 計画 docs/plans/db-access-plan-2026-12-07.md §9.3)。

仕様 docs/plans/db-access-spec-2026-12-07.md §8・§8.1 と、点検表 docs/plans/db-access-wait-checklist-2026-12-07.md §2.1 の拾い方を道具にしたもの。
**候補を拾うだけ**で、拾い違い・拾い漏れは人がコードを開いて決める(点検表 §2.1 の 3)。段ごとの作業表で、表の行を足す・確かめ直すときに使う。

    scripts/dev/db-access-inventory.py store-files     # ストアの型・変数か ModelContext を参照するアプリのファイル(§8.1)
    scripts/dev/db-access-inventory.py defaults-files  # UserDefaults を読み書きするファイル(§8.1)
    scripts/dev/db-access-inventory.py container-files # コンテナの中のファイルを読み書きするファイル(§8.1)
    scripts/dev/db-access-inventory.py wait-writes     # 待ち(await・sleep・asyncAfter・debounce)の後に書き込みがある関数(点検表 §2.1 の 1)
    scripts/dev/db-access-inventory.py confirm-writes  # 確認・パネル・シート・入力の提示から 14 行以内に書き込みがある所(点検表 §2.1 の 2)

出力は「ファイル:行: 中身」。数は最後の行に出す。
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True,
                           cwd=Path(__file__).resolve().parent, check=True).stdout.strip())

STORE_TYPES = r"\b(BookmarkStore|LayoutStore|BookMetadataStore|CollectionStore|FileRecordStore|ModelContext|modelContext)\b"
STORE_VARS = r"\b(bookmarkStore|layoutStore|metadataStore|collectionStore|fileRecords)\b"
DEFAULTS = r"\bUserDefaults\b|@AppStorage|\bdefaults\.(set|removeObject|object|string|bool|integer|double|data|array|dictionary)\("
CONTAINER_IO = r"\.write\(to:|createFile\(|Data\(contentsOf:|applicationSupportDirectory|cachesDirectory"

# 書き込み(点検表 §2.1 の 1 に書いた関数名の形と、保存先へ直に書くもの)。
WRITE = re.compile(
    r"\.(set|add|delete|remove|rename|create|apply|import|upsert|register|relocate|commit)[A-Z]\w*\(|"
    r"\.(set|add|delete|remove|rename|create|apply|upsert|register|relocate|commit)\(|"
    r"modelContext\.(insert|delete|save)\(|defaults\.(set|removeObject)\(|\.write\(to:|"
    r"\bpersistState\(|\bscheduleSave\(|readingState\??\.\w+\s*=[^=]")
WAIT = re.compile(r"\bawait\b|Task\.sleep|asyncAfter|debounce")
PRESENT = re.compile(
    r"\.alert\(|\.confirmationDialog\(|\.sheet\(|\.popover\(|WindowSheet\.|beginChoosing|chooseURLs|runModal\(|"
    r"ChoiceListSheet|onCommit|onSubmit")
FUNC = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|public|nonisolated|static|final|override|"
                  r"@MainActor|mutating)\s+)*func\s+(\w+)")


def swift_files(root: str) -> list[Path]:
    out = subprocess.run(["git", "ls-files", f"{root}/*.swift"], capture_output=True, text=True, cwd=ROOT, check=True).stdout
    return [ROOT / p for p in out.split()]


def code_lines(path: Path) -> list[str]:
    """コメントを消した行(行番号はそのまま)。"""
    lines = []
    for line in path.read_text(encoding="utf-8").split("\n"):
        stripped = line.lstrip()
        if stripped.startswith("//"):
            lines.append("")
            continue
        lines.append(re.sub(r"\s//.*$", "", line))
    return lines


def files_matching(pattern: str) -> int:
    rx = re.compile(pattern)
    n = 0
    for path in swift_files("qooViewer"):
        hits = [i + 1 for i, line in enumerate(code_lines(path)) if rx.search(line)]
        if hits:
            n += 1
            print(f"{path.relative_to(ROOT)}: {len(hits)} 行(最初 {hits[0]})")
    return n


def wait_writes() -> int:
    """関数の本文の中で、待ちの行より後に書き込みの行があるもの(待ちと書き込みの最初の組を出す)。"""
    n = 0
    for path in swift_files("qooViewer"):
        lines = code_lines(path)
        starts = [(i, m.group(1)) for i, line in enumerate(lines) if (m := FUNC.match(line))]
        starts.append((len(lines), ""))
        for (start, name), (end, _) in zip(starts, starts[1:]):
            wait_at = None
            for i in range(start, end):
                if wait_at is None and WAIT.search(lines[i]):
                    wait_at = i
                elif wait_at is not None and WRITE.search(lines[i]):
                    n += 1
                    print(f"{path.relative_to(ROOT)}:{start + 1}: {name} ―― 待ち {wait_at + 1} → 書き込み {i + 1}: {lines[i].strip()[:100]}")
                    break
    return n


def confirm_writes() -> int:
    n = 0
    for path in swift_files("qooViewer"):
        lines = code_lines(path)
        for i, line in enumerate(lines):
            if not PRESENT.search(line):
                continue
            for j in range(i + 1, min(i + 15, len(lines))):
                if WRITE.search(lines[j]):
                    n += 1
                    print(f"{path.relative_to(ROOT)}:{i + 1}: 提示 → 書き込み {j + 1}: {lines[j].strip()[:100]}")
                    break
    return n


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    command = sys.argv[1]
    if command == "store-files":
        n = files_matching(f"{STORE_TYPES}|{STORE_VARS}")
    elif command == "defaults-files":
        n = files_matching(DEFAULTS)
    elif command == "container-files":
        n = files_matching(CONTAINER_IO)
    elif command == "wait-writes":
        n = wait_writes()
    elif command == "confirm-writes":
        n = confirm_writes()
    else:
        print(__doc__, file=sys.stderr)
        return 2
    print(f"-- {n} 件")
    return 0


if __name__ == "__main__":
    sys.exit(main())
