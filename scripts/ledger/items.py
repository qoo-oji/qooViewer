"""今の項目(5 種)を作る。どれも 鍵 \\t 読める名前 \\t 下書きの候補(docs/16-resource-ledger.md「項目と表」)。

使い方: items.py <作業フォルダ> <下書きのフォルダ> <出力フォルダ> <判定の表> <使う表>
  関数の項目は使う表(判定の表 + 表に無い項目の候補。effective.py)から作る。ファイル・持ち主・宣言・関数の候補も使う表へ足す。
  files.tsv       鍵 = 範囲のファイルの鍵(normalize.py)。候補 = drafts/features.tsv の機能
  symbols.tsv     鍵 = 外部シンボルの USR。候補 = drafts/rules.tsv の層・操作
  fs-owners.tsv   鍵 = ファイルシステムに触る持ち主の型の USR(型の外なら (file))|ファイル|操作の組。候補 = drafts/bfs_rules.tsv のデータの種類
  path-decls.tsv  鍵 = String/URL の宣言の USR(引数は 関数の USR#位置、戻り値は #ret)。候補 = drafts/pathdecl_rules.py の区分。生成物の記号は外す
  functions.tsv   鍵 = 関数の USR|扱う値の区分|値の操作。候補 = 扱わない / 組み立てる・表示する・渡すだけ / ?(functions.py)
  identity-dispositions.tsv  鍵 = 揃える・同定の素材を直に使う関数の USR。候補 = 窓口のフォルダの中なら「窓口」(identity.py)
  record-owners.tsv          鍵 = 記録の書く口を呼ぶ関数の USR|呼ぶ口。候補は空(identity.py)
"""
import collections
import os
import re
import sys

W, D, O, T, E = sys.argv[1:]
sys.path.insert(0, D)
from effective import merge, symbol_items  # noqa: E402
from pathdecl_rules import candidate  # noqa: E402

os.makedirs(O, exist_ok=True)


def w(name, rows):
    with open(os.path.join(O, name), "w") as o:
        for r in rows:
            o.write("\t".join(r) + "\n")


def rules(name):
    return [(re.compile(c[0]), c[1]) for c in (l.rstrip("\n").split("\t") for l in open(os.path.join(D, name)))
            if c[0].strip() and not c[0].startswith("#")]


w("symbols.tsv", symbol_items(W))

fr = rules("features.tsv")


def feat_of(f):
    return next((fid for rx, fid in fr if rx.search(f)), "?")


scope = [l.strip() for l in open(os.path.join(W, "scope.txt")) if l.strip()]
file_rows = [(f, f, feat_of(f)) for f in scope]
w("files.tsv", file_rows)
merge("files", file_rows, T, E)

ff = {f: feat_of(f) for f in scope}
g = collections.defaultdict(set); nm = {}
for l in open(os.path.join(W, "occ.tsv")):
    f, ln, layer, op, k, ow, fn, cu, ou = l.rstrip("\n").split("\t")
    if layer in ("FS", "VOL", "TRASH"):
        key = (ou or "(file)", f)
        g[key].add(op); nm[key] = (ff.get(f, "?"), ow or "(file)", f.split("/")[-1])
PKG_KIND = {"P-zip": "本;選択;任意", "P-7z": "本", "P-rar": "本", "P-qoometa": "アプリ:qooMeta の規則(バンドル)", "P-stacknest": "本"}
br = rules("bfs_rules.tsv")
rows = []
for key, ops in sorted(g.items()):
    F, ow, fn = nm[key]
    label = f"{F}|{ow}|{fn}"
    if F.startswith(("P-", "G-")):
        cand = PKG_KIND.get(F, "システム")
    elif set(ops) <= {"path", "none"}:
        cand = "パスの値"
    else:
        cand = next((b for rx, b in br if rx.search(label)), "?")
    rows.append((f"{key[0]}|{key[1]}|{','.join(sorted(ops))}", label, cand))
w("fs-owners.tsv", rows)
merge("fs-owners", rows, T, E)

# 生成物(gen/…)で定義された記号。文字列・アセットの記号の引数・戻り値は、文言の直しで変わるので項目にしない
gen_usrs = set()
for l in open(os.path.join(W, "main.tsv"), encoding="utf-8"):
    c = l.split("\t", 11)
    if len(c) > 10 and c[2].startswith("gen/") and int(c[5]) & 2:
        gen_usrs.add(c[10])
decl_rows = [(u, f"{m}\t{k}\t{p}\t{n}\t{t}", candidate(k, n, t)) for u, m, k, p, n, t in
             (l.rstrip("\n").split("\t") for l in open(os.path.join(W, "decls.tsv")))
             if u.split("#")[0] not in gen_usrs]
w("path-decls.tsv", decl_rows)
merge("path-decls", decl_rows, T, E)

from functions import function_items  # noqa: E402
from identity import disposition_items, owner_items  # noqa: E402
function_rows = function_items(W, E, gen_usrs)
w("functions.tsv", function_rows)
merge("functions", function_rows, T, E)
w("identity-dispositions.tsv", disposition_items(function_rows, W))
w("record-owners.tsv", owner_items(W))
