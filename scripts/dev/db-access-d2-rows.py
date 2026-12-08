#!/usr/bin/env python3
"""台帳の点検表 D2(ファイルごとのマス)を、各行の値を切らずに全部読んで一覧にする(手元用。CI には載せない)。

2026-12-08、保存データの読み書きの共通化の段 5e-I のレビュー R5eI-3・4(利用者の決定「台帳は機械で判断する」): 済にする行を、行末を切った
一覧から手でまとめて決め、残っていた「記: register」と、もう無いファイルを見落とした。済にする前にこれを通し、出てきた一覧から決める。

使い方:
    scripts/dev/db-access-d2-rows.py --done ブ,レ,メ,コ      # 済んだ窓口(D2 の値の「ブ:」「レ:」…の頭の字)を渡す

各行について: 状態、ファイルが在るか、許可の残り(scripts/ci/persistence-access-allowlist.txt)にそのファイルの `@Model` の型の名前が残っているか、
値の中の窓口のうち済んでいないもの、を出す。最後に「済にしてよい候補」(状態が未・ファイルが在る・型の名前が残っていない・済んでいない窓口が無い)と、
「済なのに、済んでいない窓口か型の名前が残っている行」(見直す)と、「該当しないにする候補」(ファイルが無いのに未か済)を出す。判断は一覧を見てから(この道具は台帳を書き換えない)。
"""
import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LEDGER = ROOT / "docs/plans/db-access-ledger.tsv"
ALLOWLIST = ROOT / "scripts/ci/persistence-access-allowlist.txt"
MODELS = {"BookReadingState", "Bookmark", "BookLayoutSettings", "PageLayoutOverride", "PageRotationOverride", "BookMetadata",
          "BookLibrary", "BookCollection", "CollectionItem", "FileRecord"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--done", default="", help="済んだ窓口の頭の字(カンマ区切り。例: ブ,レ,メ,コ)")
    args = parser.parse_args()
    done = {d.strip() for d in args.done.split(",") if d.strip()}

    remaining_models = {}
    for line in ALLOWLIST.read_text(encoding="utf-8").splitlines():
        parts = line.split("\t")
        if len(parts) == 3 and parts[1] in MODELS:
            remaining_models.setdefault(parts[0], []).append(f"{parts[1]}×{parts[2]}")

    candidates, missing, premature = [], [], []
    for line in LEDGER.read_text(encoding="utf-8").splitlines():
        cols = line.split("\t")
        if len(cols) < 4 or not cols[0].startswith("D2:"):
            continue
        name, value, status = cols[0], cols[1], cols[2]
        path = name[3:]
        exists = (ROOT / "qooViewer" / path).exists()
        models = remaining_models.get(f"qooViewer/{path}", [])
        windows = re.findall(r"(?:^|\| |/ )([^\s:|/]+): ", value)
        pending = [w for w in windows if w not in done]
        print(f"{name}\t{status}\t{'在る' if exists else '無い'}\t型の残り={','.join(models) or '―'}\t済んでいない窓口={','.join(pending) or '―'}\t値={value}")
        if status == "済" and (pending or models):
            premature.append(name)
        if not exists and status != "該当しない":
            missing.append(name)
        elif status == "未" and exists and not models and not pending:
            candidates.append(name)
    print("\n済にしてよい候補(一覧を見てから決める):")
    for c in candidates:
        print(f"  {c}")
    print("\n済なのに、済んでいない窓口か型の名前が残っている(見直す):")
    for p_ in premature:
        print(f"  {p_}")
    print("\n該当しないにする候補(ファイルが無い):")
    for m in missing:
        print(f"  {m}")


if __name__ == "__main__":
    main()
