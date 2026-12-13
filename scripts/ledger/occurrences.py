"""参照 1 件ごとに 層・操作(tables/symbols.tsv の判定)と、含む関数・その持ち主の型を付ける。

使い方: occurrences.py <作業フォルダ> <表のフォルダ>
出力: occ.tsv(ファイル 行 層 操作 照合の文字列 持ち主の型 関数の名前 関数の USR 持ち主の USR)
表に無い外部シンボルの参照は層・操作を ? にする(閉じの検査がその記号を落とす)。
"""
import os
import sys

from normalize import in_scope

W, T = sys.argv[1:]
main = os.path.join(W, "main.tsv")
judged = {}
for l in open(os.path.join(T, "symbols.tsv")):
    c = l.rstrip("\n").split("\t")
    judged[c[0]] = (c[1], c[2])
cls = {}
for l in open(os.path.join(W, "classified.tsv")):
    k, layer, op, cnt, u, line = l.rstrip("\n").split("\t")
    cls[u] = (k,) + judged.get(u, ("?", "?"))

TYPES = {5, 6, 7, 8, 9, 10}
parent = {}; kind = {}; name = {}
for line in open(main, encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    if len(c) < 12 or not in_scope(c[2]):
        continue
    u = c[10]
    kind[u] = int(c[6]); name[u] = c[9]
    if int(c[5]) & 3 and c[11] and u not in parent:
        parent[u] = c[11].split(" | ")[0].split(" ", 1)[0]


def owner(u):
    for _ in range(8):
        if not u:
            return "", ""
        if kind.get(u) in TYPES:
            return name.get(u, "?"), u
        u = parent.get(u)
    return "", ""


with open(os.path.join(W, "occ.tsv"), "w") as o:
    for line in open(main, encoding="utf-8"):
        c = line.rstrip("\n").split("\t")
        if len(c) < 12:
            continue
        u = c[10]
        if u not in cls or not int(c[5]) & 4 or not in_scope(c[2]):
            continue
        k, layer, op = cls[u]
        cont = c[11].split(" | ")[0] if c[11] else ""
        cu = cont.split(" ", 1)[0]
        fname = cont.split(" ", 1)[1] if " " in cont else ""
        ow, ou = owner(cu)
        o.write("\t".join([c[2], c[3], layer, op, k, ow, fname, cu, ou]) + "\n")
