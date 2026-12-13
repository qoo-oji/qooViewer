"""今の項目(4 種)を作る。どれも 鍵 \\t 読める名前 \\t 下書きの候補(docs/16-resource-ledger.md「項目と表」)。

使い方: items.py <作業フォルダ> <下書きのフォルダ> <出力フォルダ>
  files.tsv       鍵 = 範囲のファイルの鍵(normalize.py)。候補 = drafts/features.tsv の機能
  symbols.tsv     鍵 = 外部シンボルの USR。候補 = drafts/rules.tsv の層・操作
  fs-owners.tsv   鍵 = ファイルシステムに触る持ち主の型の USR(型の外なら (file))|ファイル|操作の組。候補 = drafts/bfs_rules.tsv のデータの種類
  path-decls.tsv  鍵 = String/URL の宣言の USR(引数は 関数の USR#位置)。候補 = drafts/pathdecl_rules.py の区分
"""
import collections
import os
import re
import sys

W, D, O = sys.argv[1:]
sys.path.insert(0, D)
from pathdecl_rules import candidate  # noqa: E402

os.makedirs(O, exist_ok=True)


def w(name, rows):
    with open(os.path.join(O, name), "w") as o:
        for r in rows:
            o.write("\t".join(r) + "\n")


def rules(name):
    return [(re.compile(c[0]), c[1]) for c in (l.rstrip("\n").split("\t") for l in open(os.path.join(D, name)))
            if c[0].strip() and not c[0].startswith("#")]


w("symbols.tsv", [(u, k, f"{layer}\t{op}") for k, layer, op, c, u, line in
                  (l.rstrip("\n").split("\t") for l in open(os.path.join(W, "classified.tsv")))])

fr = rules("features.tsv")


def feat_of(f):
    return next((fid for rx, fid in fr if rx.search(f)), "?")


scope = [l.strip() for l in open(os.path.join(W, "scope.txt")) if l.strip()]
w("files.tsv", [(f, f, feat_of(f)) for f in scope])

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

w("path-decls.tsv", [(u, f"{m}\t{k}\t{p}\t{n}\t{t}", candidate(k, n, t)) for u, m, k, p, n, t in
                     (l.rstrip("\n").split("\t") for l in open(os.path.join(W, "decls.tsv")))])
