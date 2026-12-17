"""参照 1 件ごとに 層・操作(使う表の symbols.tsv。判定の表 + 表に無い記号の候補 ―― effective.py)と、含む関数・その持ち主の型を付ける。

使い方: occurrences.py <作業フォルダ> <表のフォルダ>
出力: occ.tsv(ファイル 行 層 操作 照合の文字列 持ち主の型 関数の名前 関数の USR 持ち主の USR)、
      models.tsv(`@Model` の型とそのメンバーの USR → モデルの名前。ledger.py の db.tsv が使う)
使う表にも無い外部シンボルの参照は層・操作を ? にする(使う表は全部の記号を持つので、ふつうは起きない)。

`@Model` の型のメンバー(属性・init・メソッド)への明示の参照も層 DB の行にする(docs/16「暗黙の永続化」、2026-12-14 の G1):
SwiftData はマクロが作るアクセサの中で読み書きし、それはモデルのファイルの中の暗黙の参照にしか現れない。呼ぶ側はアプリの中の
宣言を参照するだけで外部の記号を通らないので、外部の記号だけで層を付けると、属性を読み書きする関数が DB の操作に出なかった。
モデルの型は `@Model` から機械で決まるので、判定の表の行は増やさない。操作は 読み 8 → read、書き 16 → write、init → create、メソッド → call。
"""
import collections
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
MODEL_MACRO = "s:9SwiftData5Modelyycfm"
parent = {}; kind = {}; sub = {}; name = {}
macro_at = collections.defaultdict(list); class_defs = collections.defaultdict(list)
for line in open(main, encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    if len(c) < 12 or not in_scope(c[2]):
        continue
    u = c[10]
    kind[u] = int(c[6]); sub[u] = int(c[7]); name[u] = c[9]
    if int(c[5]) & 3 and c[11] and u not in parent:
        parent[u] = c[11].split(" | ")[0].split(" ", 1)[0]
    # @Model の型 = マクロの参照の行の直後に定義があるクラス
    if u == MODEL_MACRO and int(c[5]) & 4:
        macro_at[c[2]].append(int(c[3]))
    if c[6] == "7" and int(c[5]) & 2:
        class_defs[c[2]].append((int(c[3]), u))
models = {}
for f, lines in macro_at.items():
    for ln in lines:
        after = sorted(d for d in class_defs[f] if d[0] >= ln)
        if after:
            models[after[0][1]] = name[after[0][1]]
# メンバー: 属性(インスタンス・型)・init・メソッド。アクセサ(サブ種別あり)は属性の参照と重なるので外す
MEMBER = {16, 17, 18, 19, 20, 21, 22}
members = {}
for u, k in kind.items():
    if k not in MEMBER or sub.get(u):
        continue
    q = parent.get(u)
    for _ in range(3):
        if q in models:
            members[u] = models[q]
            break
        q = parent.get(q)
with open(os.path.join(W, "models.tsv"), "w") as o:
    for u, m in sorted({**models, **members}.items()):
        o.write(f"{u}\t{m}\n")


def model_op(u, roles):
    k = kind[u]
    if k == 22:
        return "create"
    if k in (19, 20, 21):
        return "write" if roles & 16 else "read"
    return "call"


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
        if not int(c[5]) & 4 or not in_scope(c[2]):
            continue
        if u in cls:
            k, layer, op = cls[u]
        elif u in members and not int(c[5]) & 256:
            k, layer, op = f"qooViewer|{members[u]}|{name[u]}", "DB", model_op(u, int(c[5]))
        else:
            continue
        cont = c[11].split(" | ")[0] if c[11] else ""
        cu = cont.split(" ", 1)[0]
        fname = cont.split(" ", 1)[1] if " " in cont else ""
        ow, ou = owner(cu)
        o.write("\t".join([c[2], c[3], layer, op, k, ow, fname, cu, ou]) + "\n")
