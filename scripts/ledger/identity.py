"""同定の共通部品の 2 つの項目(docs/16「同定の処置と記録の書き手」)。items.py・ledger.py から呼ぶ。

identity-dispositions.tsv
  行 = 関数の項目(functions.py)のうち、鍵の値の操作に「揃える」か「同定」を含むもの(素材を直に使う関数)。
  鍵 = 関数の USR。候補 = 窓口のファイル(WINDOW)なら「窓口」、外なら空(読んで「除外:<区分>」を決める)。
record-owners.tsv
  行 = 記録の窓口の書く口(WRITERS)を呼ぶアプリの関数(窓口のフォルダの中の呼び出しは除く)。
  鍵 = 呼ぶ側の USR|呼ぶ口の一覧。口が増える・減ると鍵が変わり、判定し直しになる。候補は空(札・操作・時期を読んで決める)。
identity-entry-unused.tsv(ledger.py の出力。報告だけ)
  窓口のフォルダの関数のうち、アプリの中のどこからも呼ばれないもの。
"""
import collections
import os

from normalize import in_scope

# 窓口(共通部品)のファイル。計画「窓口の公開の形」: A・B・C は Identity/、ボリュームの一覧はファイルシステムの窓口の Volumes.swift(2026-12-17 の段 2 で MountTable から移した)、ブックマークの解決は
# ファイルシステムの窓口の Access.swift(2026-12-17 の段 3 で BookmarkResolution から移した。どれも「同定の素材を直に使ってよい」所)。
# 段 4(2026-12-17、読む側)で項目の情報(番号・デバイス・ボリュームの UUID)・一覧・読み手の鍵もファイルシステムの窓口へ移したので、
# 窓口のフォルダ全体を窓口とする。
WINDOW = ("qooViewer/Services/Identity/", "qooViewer/Services/FileSystem/")
RECORDS_FILE = "qooViewer/Services/Identity/ItemRecords.swift"
WRITERS = ("register", "backfill", "rekey", "keep", "migrateIfNeeded")
# 除外の区分(この一覧に無い理由では除外できない。docs/16)
EXCLUSIONS = ("許可のブックマーク", "パスでない文字列", "書き出す名前", "書庫の中の名前", "ファイル操作の手順", "ボリュームの一覧と取り外し",
              "フォルダの走査と大きさ", "見張り", "表示だけ", "通信の宛先", "テスト用の口", "拡張子で種類を決める",
              "アプリの保管庫", "リンク・エイリアスの項目の先")
OWNERS = ("layout", "bookmark", "metadata", "collection", "folderSetting", "history", "lastBook", "exportFolder",
          "autoRenameTarget", "externalCover")
OPERATIONS = ("書く", "付け替える", "片付ける", "移行")
PHASES = ("起動の組み立て", "起動の準備", "実行中")


def _rows(W):
    return [l.rstrip("\n").split("\t") for l in open(os.path.join(W, "main.tsv"), encoding="utf-8") if l.strip()]


# ファイルシステムの窓口が返す同定の材料(計画 fs-commonization の表 1 の 8、段 6 の見直し 2026-12-18)。窓口のフォルダで定義された
# この名前の記号を窓口の外で読む関数も、外部シンボルの「揃える」「同定」と同じく処置の対象にする。
MATERIALS = ("node", "nameOnDisk", "volumeIdentifier", "bookmark", "resolveBookmark", "bookmarkRecordedPath")
FS_WINDOW = "qooViewer/Services/FileSystem/"


def material_readers(W):
    """窓口の同定の材料を読む、窓口の外の関数(USR → 名前 @ 場所)。"""
    rows = _rows(W)
    materials = set(); name = {}; where = {}
    for c in rows:
        if len(c) > 11 and in_scope(c[2]) and int(c[5]) & 2:
            name.setdefault(c[10], c[9]); where.setdefault(c[10], f"{c[2]}:{c[3]}")
            if c[2].startswith(FS_WINDOW) and c[9].split("(", 1)[0] in MATERIALS:
                materials.add(c[10])
    out = {}
    for c in rows:
        if len(c) < 12 or not in_scope(c[2]) or c[2].startswith(WINDOW) or not int(c[5]) & 4 or c[10] not in materials:
            continue
        if not c[2].startswith("qooViewer/") or not c[11]:
            continue
        cu = c[11].split(" | ")[0].split(" ", 1)[0]
        out.setdefault(cu, f"{name.get(cu, cu)} @ {where.get(cu, '?')}")
    return out


def disposition_items(function_rows, W=None):
    out = []
    seen = set()
    for key, label, _ in function_rows:
        usr, _, vops = (key.split("|") + ["", ""])[:3]
        if not ({"揃える", "同定"} & set(vops.split(","))):
            continue
        where = label.partition(" @ ")[2]
        out.append((usr, label, "窓口" if where.startswith(WINDOW) else ""))
        seen.add(usr)
    if W is not None:
        out += [(u, label, "") for u, label in material_readers(W).items() if u not in seen]
    return sorted(out)


def writer_usrs(rows):
    """記録の窓口の書く口の USR → 口の名前。"""
    out = {}
    for c in rows:
        if len(c) > 11 and c[2] == RECORDS_FILE and int(c[5]) & 2:
            base = c[9].split("(", 1)[0]
            if base in WRITERS:
                out[c[10]] = base
    return out


def owner_items(W):
    rows = _rows(W)
    writers = writer_usrs(rows)
    called = collections.defaultdict(set); where = {}; name = {}
    for c in rows:
        if len(c) > 11 and in_scope(c[2]) and int(c[5]) & 2:
            name.setdefault(c[10], c[9]); where.setdefault(c[10], f"{c[2]}:{c[3]}")
    for c in rows:
        if len(c) < 12 or not in_scope(c[2]) or c[2].startswith(WINDOW) or not int(c[5]) & 4 or c[10] not in writers:
            continue
        if not c[2].startswith(("qooViewer/", "StackNestConnector/", "NetworkVolumeConnector/")):
            continue
        cu = c[11].split(" | ")[0].split(" ", 1)[0] if c[11] else "(top):" + c[2]
        called[cu].add(writers[c[10]])
    return sorted((f"{u}|{','.join(sorted(ops))}", f"{name.get(u, u)} @ {where.get(u, '?')}", "") for u, ops in called.items())


def unused_entries(W):
    """窓口のフォルダで定義された関数のうち、アプリの中のどこからも呼ばれないもの(テストだけが呼ぶものを含む。置き換えで使われなくなった口)。"""
    rows = _rows(W)
    defs = {}
    for c in rows:
        if len(c) > 11 and c[2].startswith(WINDOW) and int(c[5]) & 2 and int(c[6]) in {12, 16, 17, 18, 22, 23, 24} \
                and not int(c[5]) & 256:
            defs.setdefault(c[10], (c[9], f"{c[2]}:{c[3]}"))
    used = set()
    for c in rows:
        if len(c) > 11 and in_scope(c[2]) and int(c[5]) & 4 and c[10] in defs:
            used.add(c[10])
    return sorted((u, n, w) for u, (n, w) in defs.items() if u not in used)
