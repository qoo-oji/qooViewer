"""漏れの検査(計画 fs-commonization の表 1 の 8、2026-12-18): ファイルへ触る所が共通部品の外に無いか。

落とす(1 で終わる)のは次の 2 つ。数えるのは呼べる記号(関数・初期化子 ―― 名前に「(」がある記号)だけで、値の操作(層の操作 path)と
型・定数・構造体の欄は数えない(ファイルに触らない)。
  1. 層 FS・VOL・TRASH の外部シンボル(occ.tsv)を、ファイルシステムの窓口(qooViewer/Services/FileSystem/)の外のアプリのコードが
     呼ぶ。ただし窓口の読み手を受け取れず URL でしか開けない枠組み(FRAMEWORKS)は、同じ関数の中で `frameworkURL` を呼んでいれば通す。
  2. 取っ手の作る・移す・写す・消す口・ゴミ箱へ送る口・任意の場所への書き先(ENTRIES)を、窓口・保存データの窓口(Services/Persistence/)・利用者の
     項目の操作(Services/FileItems/)の外から呼ぶ(calls.tsv)。許す場所は 3 つの共通部品のフォルダで決まっていて、機能ごとの一覧は持たない。
     ファイル操作を持つパッケージの URL の口(ZIPFoundation の `Archive(url:)`)も、`frameworkURL` を呼ぶ関数からだけ。
引数: 台帳の出力先(build-ledger.sh の OUT)"""
import collections
import re
import sys

OUT = sys.argv[1]
WINDOW = "qooViewer/Services/FileSystem/"
WRITERS = (WINDOW, "qooViewer/Services/Persistence/", "qooViewer/Services/FileItems/")
# URL でしか開けない枠組み(表 1 の 8): 記号の「モジュール|型|名前」の頭
FRAMEWORKS = ("PDFKit|PDFDocument|", "AVFoundation|AVURLAsset|", "QuickLookThumbnailing|", "QuickLookUI|", "QuickLook|",
              "AppKit|NSWorkspace|icon(forFile:)", "AppKit|NSWorkspace|urlForApplication(toOpen:)",
              "AppKit|NSWorkspace|urlsForApplications(toOpen:)", "CoreGraphics|CGContext|init(_:mediaBox:_:)",
              "CoreGraphics|(top)|init(_:mediaBox:_:)")
# 取っ手の作る・移す・写す・消す口、ゴミ箱へ送る口、任意の場所への書き先 `WriteTarget.anyPlace`(USR の頭)。書く口(`write`・
# `openForWriting`)は書き先 `WriteTarget` を受け取るので、窓口が払い出した一時の項目へなら誰が書いてもよい ―― 見るのは任意の場所を作る所
ENTRIES = re.compile(r"^s:9qooViewer10FileAccessV(12createFolder|4move|4copy|8copyItem|6remove|9trashNow|10writeAlias|8makeLink)"
                     r"|^s:9qooViewer10FileSystemO5trash|^s:9qooViewer11WriteTargetO8anyPlace")
PACKAGE_URL = re.compile(r"^s:13ZIPFoundation7ArchiveC3url")

where = {}                      # 関数の USR → ファイル
leaks = []
occ = [l.rstrip("\n").split("\t") for l in open(f"{OUT}/occ.tsv", encoding="utf-8")]
for r in occ:
    if len(r) > 7 and r[7]:
        where.setdefault(r[7], r[0])
calls = [l.rstrip("\n").split("\t") for l in open(f"{OUT}/ledger/calls.tsv", encoding="utf-8")]
FRAMEWORK_URL = re.compile(r"^s:9qooViewer(10FileSystemO|10WorkFolderV)12frameworkURL")
framework_url = {caller for caller, callee in calls if FRAMEWORK_URL.match(callee)}
for r in occ:
    if len(r) < 8 or not r[0].startswith("qooViewer/") or r[0].startswith(WINDOW):
        continue
    if r[2] not in ("FS", "VOL", "TRASH") or r[3] == "path" or "(" not in r[4].split("|")[-1]:
        continue
    if r[4].startswith(FRAMEWORKS) and r[7] in framework_url:
        continue
    leaks.append(f"窓口の外でファイルへ触る\t{r[0]}:{r[1]}\t{r[4]}\t{r[6]}")
for caller, callee in calls:
    place = where.get(caller, "")
    if not place.startswith("qooViewer/"):
        continue
    if ENTRIES.match(callee) and not place.startswith(WRITERS):
        leaks.append(f"共通部品の外で作る・移す・写す・消す・書く\t{place}\t{callee}\t{caller}")
    if PACKAGE_URL.match(callee) and caller not in framework_url:
        leaks.append(f"パッケージに URL で開かせる(frameworkURL が無い)\t{place}\t{callee}\t{caller}")
for k in sorted(set(leaks)):
    print(f"leaks: {k}")
print(f"== leaks: {len(set(leaks))}")
sys.exit(1 if leaks else 0)
