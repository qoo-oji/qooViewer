#!/usr/bin/env python3
"""CLAUDE.md の決まりのうち、grep で判定できる禁止の書き方を検査する(2026-12-13)。規則の番号(COD-…)は、2026-12-15 に削除した旧い規約
(docs/conventions/coding.md)の番号をそのまま使う(後から足した規則は要求の番号 Q…。COD-266 だけは 2026-12-23 に空き番号へ足した)。各規則の中身は下の BANS の説明の列。

点検者に読ませて判定していた規則を機械の検査へ移した(.claude/plans/conventions-decisions-2026-12-09.md §8)。
今ある出現は許可の一覧(scripts/ci/api-bans-allow.txt: `規則 パス 数`)に載せ、**増えたものだけ**を止める。減ったら一覧を縮めさせる。
その行だけ許すときは、行に `qoo-allow: COD-<番号>` と理由を書く(String Catalog の文言は、その項目の comment に書く)。
既知の限界: 行の頭が `//` の行だけをコメントとして外す。複数行に分かれた呼び出しは見ない。

  scripts/ci/check-api-bans.py            検査する(増えていれば 1 で終わる)
  scripts/ci/check-api-bans.py --update   今の出現で許可の一覧を書き直す(減ったときに一覧を縮める。増やすのは規約違反)
"""
import collections
import fnmatch
import os
import re
import subprocess
import sys

ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or "."
ALLOW = os.path.join(ROOT, "scripts/ci/api-bans-allow.txt")

# (規則, 対象の glob, 除く glob, 正規表現, 説明)
BANS = [
    ("COD-35", "qooViewer/*.swift", [], r"URL\(fileURLWithPath:(?![^\n]*isDirectory:)", "向きを渡さない URL(fileURLWithPath:)"),
    ("COD-41", "qooViewer/*.swift", ["qooViewer/Services/Persistence/RecordExecutor.swift"], r"\bModelContext\(", "ModelContext を作る"),
    ("COD-42", "qooViewer/*.swift", [], r"@Attribute\(\s*\.unique", "@Attribute(.unique)"),
    ("COD-72", "qooViewer/*.swift", ["qooViewer/Models/BookLayoutSettings.swift"], r"\bhasEpubLayoutLock\b", "hasEpubLayoutLock"),
    ("COD-80", "qooViewer/*.swift", [], r"\b(?:BookPageListCache|ThumbnailDiskCache)\.shared\b", "ディスクキャッシュの .shared"),
    ("COD-89", "qooViewer/*.swift", [], r"\bZipArchiveReader\(url:|\bCGPDFDocument\(", "書庫・PDF を直に開く"),
    ("COD-111", "qooViewer/*.swift", ["qooViewer/Services/FileSystem/Access.swift"], r"resolvingBookmarkData:", "窓口(FileSystem/Access.swift)の外でブックマークを解く"),
    ("COD-126", "qooViewer/*.swift", ["qooViewer/Services/FileSystem/*"], r"(?<!Self)\.(?:moveItem|removeItem|trashItem)\(", "窓口(Services/FileSystem)の外で移動・削除"),
    ("COD-141", "qooViewer/*.swift", [], r"\bfunc perform\(_\s", "perform(_:) という名のアクション"),
    ("COD-179", "*", ["scripts/ci/*", "docs/*", "*.md"], r"maxw=", "?maxw="),
    ("COD-194", "qooViewer/*.swift", [], r"\bNSSound\.beep\(|\bNSBeep\(", "UserFeedback の外のビープ"),
    ("COD-195", "qooViewer/*.swift", [], r"\bpanel\.urls?\b", "panel.url(s) を読む"),
    ("COD-197", "qooViewer/*.swift", [], r"\.runModal\(\)", "runModal()"),
    ("COD-198", "qooViewer/*.swift", [], r"\.beginSheet\(", "beginSheet を直に呼ぶ"),
    ("COD-262", "qooViewer/Views/*.swift", [], r"(?:\bColor)?\.accentColor\b", "Color.accentColor を直に使う(選択の強調は SelectionEmphasis)"),
    ("COD-265", "qooViewer/Views/*.swift", [], r"NSCursor[^\n]*\.push\(\)", "NSCursor の push を直に書く"),
    ("COD-266", "qooViewer/*.swift", [], r"(?<!parent)\.help\(", ".help(出なくなることがある。.toolTip を使う ―― Views/ToolTip.swift)"),
    ("COD-278", "qooViewer/*.swift", [], r"\btagNames\b", "URL.tagNames"),
    ("COD-279", "qooViewer/*.swift", [], r"\bremovexattr\(", "removexattr"),
    ("COD-283", "qooViewerTests/*.swift", [], r"UserDefaults\.standard|\bSavedSettings\.app\b|\b(?:BookPageListCache|ThumbnailDiskCache|FileBrowserThumbnailDiskCache)\.shared\b|modelContainer\.mainContext",
     "テストが共有の状態に触れる"),
    ("COD-297", "qooViewer/*.swift", [], r"String\(localized:[^\n]*\blocale:", "String(localized:locale:)"),
    ("COD-299", "qooViewer/*.swift", [], r"\bWindow\(\"", "Window(\"key\", id:)"),
    ("Q41", "qooViewer/*.swift", ["qooViewer/Services/FileSystem/*"], r"\bFileSystem\.onCurrentThread\s*[({]",
     "メインで同期にファイルへ触る(ストアを開く所だけ。docs/06「文書の窓口」)"),
    ("Q42", "qooViewer/*.swift", ["qooViewer/Services/Archives/*"], r"^\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:struct|class|enum|protocol|typealias|func|var|let)\s+)?(?:ZIPFoundation|Unrar|SevenZip)\b",
     "書庫の共通部品(Services/Archives)の外で書庫のパッケージを使う(2026-12-18、.claude/plans/zip-writer-plan-2026-12-18.md)"),
]
# 日本語の UI 文言(String Catalog)の禁止語(COD-301・COD-303)
XCSTRINGS = "qooViewer/Resources/Localizable.xcstrings"
JA_BANS = [
    ("COD-301", r"エクスポート|インポート|消去|最近開いたファイル", "用語表の外の同義語"),
    ("COD-303", r"カバー(?!画像)", "「カバー画像」と「コレクション表紙」以外の「カバー」"),
]


def tracked():
    out = subprocess.run(["git", "-C", ROOT, "ls-files", "--cached", "--others", "--exclude-standard"], capture_output=True, text=True).stdout
    return [p for p in out.splitlines() if p]


def count():
    found = collections.Counter()
    where = collections.defaultdict(list)
    files = tracked()
    for rule, glob_, excludes, pattern, _ in BANS:
        rx = re.compile(pattern)
        for path in files:
            if not fnmatch.fnmatch(path, glob_) or any(fnmatch.fnmatch(path, e) for e in excludes):
                continue
            try:
                lines = open(os.path.join(ROOT, path), encoding="utf-8", errors="replace").read().splitlines()
            except (IsADirectoryError, FileNotFoundError):
                continue
            for n, line in enumerate(lines, 1):
                stripped = line.lstrip()
                if stripped.startswith("//") or f"qoo-allow: {rule}" in line:
                    continue
                if rx.search(line):
                    found[(rule, path)] += 1
                    where[(rule, path)].append(n)
    xc = os.path.join(ROOT, XCSTRINGS)
    if os.path.isfile(xc):
        import json
        data = json.load(open(xc, encoding="utf-8"))
        for key, entry in (data.get("strings") or {}).items():
            ja = (((entry.get("localizations") or {}).get("ja") or {}).get("stringUnit") or {}).get("value") or ""
            for rule, pattern, _ in JA_BANS:
                if re.search(pattern, ja) and f"qoo-allow: {rule}" not in (entry.get("comment") or ""):
                    found[(rule, XCSTRINGS)] += 1
                    where[(rule, XCSTRINGS)].append(key[:40])
    return found, where


def load_allow():
    allowed = collections.Counter()
    if os.path.isfile(ALLOW):
        for line in open(ALLOW, encoding="utf-8"):
            parts = line.split()
            if len(parts) == 3 and not line.startswith("#"):
                allowed[(parts[0], parts[1])] = int(parts[2])
    return allowed


def main():
    found, where = count()
    if "--update" in sys.argv:
        # 一覧を縮めるためだけに使う。増える所があれば書かない(増やすなら、その行に qoo-allow と理由を書く)。
        allowed = load_allow()
        grown = [k for k, n in found.items() if n > allowed.get(k, 0)]
        if allowed and grown and "--allow-increase" not in sys.argv:
            for rule, path in grown[:20]:
                print(f"FAIL: {rule} {path} が {allowed.get((rule, path), 0)} 件から {found[(rule, path)]} 件に増える。--update は一覧を縮めるためだけに使う")
            return 1
        with open(ALLOW, "w", encoding="utf-8") as f:
            f.write("# scripts/ci/check-api-bans.py の許可の一覧(規則 パス 数)。--update で今の出現から作る。数を増やして違反を通さない。\n")
            for (rule, path), n in sorted(found.items()):
                f.write(f"{rule} {path} {n}\n")
        print(f"ok:   許可の一覧を書き直した({len(found)} 件)")
        return 0
    allowed = load_allow()
    bad = [(k, n) for k, n in sorted(found.items()) if n > allowed.get(k, 0)]
    # 直して減ったのに一覧が大きいままだと、後から同じ数まで増やせてしまう ―― 一覧を縮めさせる(2026-12-13 の壊し方の点検)
    stale = [(k, n) for k, n in sorted(allowed.items()) if found.get(k, 0) < n]
    for (rule, path), n in stale:
        print(f"FAIL: {rule} {path} は {found.get((rule, path), 0)} 件に減った(一覧は {n} 件)。`scripts/ci/check-api-bans.py --update` で一覧を縮める")
    if bad or stale:
        desc = {b[0]: b[4] for b in BANS} | {b[0]: b[2] for b in JA_BANS}
        for (rule, path), n in bad:
            print(f"FAIL: {rule}({desc[rule]}): {path} に {n} 件(許可は {allowed.get((rule, path), 0)} 件)。行: {where[(rule, path)][:10]}")
        print("規約の書き方へ直すか、その行に `qoo-allow: <規則>` と理由を書く(規則の中身は check-api-bans.py の BANS)。")
        return 1
    print(f"ok:   規約の禁止の書き方は増えていない({len(BANS) + len(JA_BANS)} 規則)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
