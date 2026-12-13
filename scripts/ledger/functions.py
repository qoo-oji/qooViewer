"""関数の項目(docs/16「関数の行」)。items.py から呼ぶ。

行 = 範囲の中のアプリと XPC のファイル(生成物・パッケージは外す)の、
  - 明示の呼べる記号(役割が定義で暗黙でない 関数・メソッド・アクセサ・初期化子・解放子。プロトコルの中の要求は外す)と、
  - 型でない記号への明示の参照(暗黙の役割を持たない参照)を含む記号
の和に、容れ物の無い参照を持つファイルの (top):<ファイル> を足したもの。
鍵 = USR|扱う値の区分の一覧|値の操作の一覧。本体がパスを比べ始めるなどで一覧が変わると鍵が変わり、判定し直しになる。

扱う値の区分: 参照する宣言の path-decls の区分(パス・ページの鍵・書庫内のパス・パスを含む鍵・ボリュームの同定・パスの部分)と、
  自分の引数・戻り値の区分、値の操作が「パスを出す」の外部の記号を参照すれば「外部のパス」。
値の操作: 参照する外部の記号の値の操作(symbols.tsv の 5 列目)のうち 比べる・揃える・鍵・同定 と、
  扱い方が「?」の行を呼べば「アプリの判定を呼ぶ」(増えなくなるまで繰り返す)。
候補: パスの値に触れない → 扱わない。触れるが値の操作が無い → 組み立てる・表示する・渡すだけ。両方ある → ?(人が読む)。
表から消えた行と新しい行の改名の候補: USR からファイル内 private の識別子を除いて同じものが 1 つ → その判定。
  無ければ同じファイル・同じ名前(引数を除く)の消えた行が 1 つだけのとき → その判定。どちらも「前の判定」として出すだけ。
"""
import collections
import os
import re

from normalize import in_scope

APP = ("qooViewer/", "StackNestConnector/", "NetworkVolumeConnector/")
FUN = {12, 16, 17, 18, 22, 23, 24}
TYPE = {1, 4, 5, 6, 7, 8, 9, 10, 11}
PATHY = {"パス", "ページの鍵", "書庫内のパス", "パスを含む鍵", "ボリュームの同定", "パスの部分"}
OPS = ["比べる", "揃える", "鍵", "同定"]
CALLS_JUDGED = "アプリの判定を呼ぶ"
PRIVATE = re.compile(r"33_[0-9A-F]{32}LL")


def _cols(path):
    return [l.rstrip("\n").split("\t") for l in open(path, encoding="utf-8") if l.strip()]


def function_items(W, T, gen_usrs=frozenset()):
    cls = {c[0]: c[1] for c in _cols(os.path.join(T, "path-decls.tsv")) if c[0].split("#")[0] not in gen_usrs}
    vop = {c[0]: set(c[4].split(",")) for c in _cols(os.path.join(T, "symbols.tsv")) if len(c) > 4}
    op = {u: v & set(OPS) for u, v in vop.items() if v & set(OPS)}
    src = {u for u, v in vop.items() if "パスを出す" in v}
    L = _cols(os.path.join(W, "main.tsv"))
    app = lambda f: in_scope(f) and f.startswith(APP)
    kind, parent, name, where = {}, {}, {}, {}
    for c in L:
        if len(c) > 11 and app(c[2]) and int(c[5]) & 2:
            u = c[10]; kind[u] = int(c[6]); name[u] = c[9]; where.setdefault(u, f"{c[2]}:{c[3]}")
            if c[11]:
                parent.setdefault(u, c[11].split(" | ")[0].split(" ", 1)[0])
    explicit = set()
    for c in L:
        if len(c) > 11 and app(c[2]):
            r = int(c[5]); u = c[10]
            if r & 2 and not r & 256 and int(c[6]) in FUN:
                q = parent.get(u); d = 0
                while q and kind.get(q) not in (5, 6, 7, 8, 9) and d < 3:
                    q = parent.get(q); d += 1
                if not (q and kind.get(q) == 8):
                    explicit.add(u)
    touch = collections.defaultdict(set); ops = collections.defaultdict(set); rows = set(); calls = collections.defaultdict(set)
    for c in L:
        if len(c) < 12 or not app(c[2]) or not int(c[5]) & 4:
            continue
        cu = c[11].split(" | ")[0].split(" ", 1)[0] if c[11] else "(top):" + c[2]
        where.setdefault(cu, f"{c[2]}:{c[3]}")
        if int(c[6]) not in TYPE and not int(c[5]) & 256:
            rows.add(cu)
        if int(c[5]) & 32 and c[10] in kind:
            calls[cu].add(c[10])
        if cls.get(c[10]) in PATHY:
            touch[cu].add(cls[c[10]])
        if c[10] in src:
            touch[cu].add("外部のパス")
        if c[10] in op:
            ops[cu].update(op[c[10]])
    for k, v in cls.items():
        if "#" in k and v in PATHY:
            touch[k.split("#")[0]].add(v)
    allr = explicit | rows
    needs = {f for f in allr if f in touch and ops.get(f)}
    while True:
        add = {f for f in allr if f in touch and f not in needs and calls.get(f, set()) & needs}
        if not add:
            break
        needs |= add
        for f in add:
            ops[f].add(CALLS_JUDGED)
    items = {}
    for f in sorted(allr):
        t = ",".join(sorted(touch.get(f, ())))
        o = ",".join(x for x in OPS + [CALLS_JUDGED] if x in ops.get(f, ()))
        cand = "?" if f in needs else ("組み立てる・表示する・渡すだけ" if f in touch else "扱わない")
        items[f"{f}|{t}|{o}"] = (f"{name.get(f, f)} @ {where.get(f, '?')}", cand)
    return _with_rename_candidates(items, T)


def _with_rename_candidates(items, T):
    """表に無い「?」の項目に、表から消えた行の判定を「前の判定」として添える(壊し方の点検 B5・B6)。"""
    path = os.path.join(T, "functions.tsv")
    if not os.path.exists(path):
        return [(k, n, c) for k, (n, c) in items.items()]
    table = {c[0]: (c[1], c[2] if len(c) > 2 else "") for c in _cols(path)}
    gone = {k: v for k, v in table.items() if k not in items}
    by_private = collections.defaultdict(list); by_name = collections.defaultdict(list)
    for k, (judged, label) in gone.items():
        if not judged.strip() or judged.startswith("?"):
            continue
        by_private[PRIVATE.sub("", k.split("|")[0])].append(judged)
        by_name[_file_and_base(label)].append(judged)
    out = []
    for k, (label, cand) in items.items():
        if k not in table and cand == "?":
            hit = by_private.get(PRIVATE.sub("", k.split("|")[0]), [])
            if len(hit) != 1:
                hit = by_name.get(_file_and_base(label), [])
            if len(hit) == 1:
                cand = f"?(前の判定: {hit[0]} ―― 本体が変わったなら読み直す)"
        out.append((k, label, cand))
    return out


def _file_and_base(label):
    name, _, where = label.partition(" @ ")
    return (where.rsplit(":", 1)[0], name.split("(", 1)[0])
