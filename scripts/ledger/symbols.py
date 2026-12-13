"""外部シンボル(範囲の中で参照され、範囲の中で定義されていないもの)を集め、モジュール・型・メンバーを決め、下書きの規則で層・操作の候補を付ける。

使い方: symbols.py <作業フォルダ> <下書きのフォルダ>
出力: valueops.tsv(USR 値の操作の候補)・external.tsv(モジュール 名前 種類 参照の数 USR)・extsyms.tsv(モジュール 型 名前 種類 数 USR)・
      classified.tsv(照合の文字列 層 操作 数 USR 規則の行。規則に当たらないものは層・操作が ?)
"""
import collections
import os
import re
import subprocess
import sys

from normalize import in_scope

W, D = sys.argv[1:]
main = os.path.join(W, "main.tsv")

# 外部シンボル
defined = set(); usr_module = {}; refs = collections.Counter(); names = {}; kinds = {}
for line in open(main, encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    if len(c) < 11:
        continue
    mod, _, f, _, _, roles, k, sk, lang, name, usr = c[:11]
    roles = int(roles)
    if in_scope(f):
        if roles & 0b11:
            defined.add(usr)
        if roles & 4:
            refs[usr] += 1; names[usr] = name; kinds[usr] = (k, sk, lang)
    elif roles & 0b11 and usr not in usr_module:
        usr_module[usr] = mod or f
ext = {u: n for u, n in refs.items() if u not in defined}
with open(os.path.join(W, "external.tsv"), "w") as o:
    for u, n in sorted(ext.items(), key=lambda x: (-x[1], x[0])):
        o.write(f"{usr_module.get(u, '?')}\t{names[u]}\t{kinds[u][0]}\t{n}\t{u}\n")

# Swift の USR を読める名前へ
sw = sorted(u for u in ext if u.startswith("s:"))
out = subprocess.run(["xcrun", "swift-demangle", "--compact"], input="\n".join("$s" + u[2:] for u in sw),
                     capture_output=True, text=True, check=True).stdout.split("\n")
dem = dict(zip(sw, out))

decl = {}
for line in open(main, encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    if len(c) < 12:
        continue
    u = c[10]
    if u in ext and u not in decl and not in_scope(c[2]) and int(c[5]) & 3:
        rel = c[11].split(" | ")[0] if c[11] else ""
        decl[u] = (c[0] or ("hdr:" + c[2].split("/include/")[-1]), rel.split(" ", 1)[1] if " " in rel else "")


def strip(d):
    d = re.sub(r"^(static |property descriptor for |protocol witness for |nominal type descriptor for |type metadata for |merged |protocol conformance descriptor for )+", "", d)
    d = re.sub(r"\(extension in ([A-Za-z_0-9]+)\):", "", d)
    d = re.sub(r"<[^<>]*>", "", d); d = re.sub(r"<[^<>]*>", "", d)
    return d


syms = []
for u, cnt in ext.items():
    name, kind = names[u], int(kinds[u][0])
    dmod, dparent = decl.get(u, ("", ""))
    if u.startswith("s:"):
        parts = re.split(r"[ (:]", strip(dem.get(u, "")), 1)[0].split(".")
        mod = parts[0]
        if mod == "__C":
            mod = dmod or "__C"
        typ = parts[1] if len(parts) > 2 else ("(top)" if len(parts) == 2 else "")
        if len(parts) == 2 and kind == 1:
            typ = "(module)"
        if typ.startswith("__C"):
            typ = ""
        if mod == "__C" or not mod:
            mod = dmod or "?"
    elif u.startswith("c:@M@"):
        mod = u[5:].split("@")[0]; typ = "(import)"
    elif u.startswith("c:@macro@"):
        mod = dmod or "macro"; typ = "(macro)"
    else:
        mod = dmod or "?"
        m = re.search(r"\((?:cs|pl|cy)\)([A-Za-z_0-9]+)", u)
        typ = m.group(1) if m else (dparent or "(top)")
    if typ in ("", "(top)"):
        typ = "(top)"
    syms.append((mod, typ, name, kind, cnt, u))
with open(os.path.join(W, "extsyms.tsv"), "w") as o:
    for r in sorted(syms):
        o.write("\t".join(map(str, r)) + "\n")

# 下書きの規則で候補を付ける(正は tables/symbols.tsv)
rules = []
for i, l in enumerate(open(os.path.join(D, "rules.tsv")), 1):
    if not l.strip() or l.startswith("#"):
        continue
    c = l.rstrip("\n").split("\t")
    rules.append((re.compile(c[0]), c[1], c[2], i))
with open(os.path.join(W, "classified.tsv"), "w") as o:
    for m, t, n, k, cnt, u in sorted(syms):
        mem = n.replace("getter:", "")
        if mem.startswith("setter:"):
            mem = "=" + mem[7:]
        key = f"{m}|{t}|{mem}"
        hit = next(((layer, op, line) for rx, layer, op, line in rules if rx.search(key)), ("?", "?", 0))
        o.write(f"{key}\t{hit[0]}\t{hit[1]}\t{cnt}\t{u}\t{hit[2]}\n")

# 値の操作の候補(drafts/valueop_rules.tsv。当たった行の操作をすべて合わせる。正は tables/symbols.tsv の 5 列目)
vrules = []
for l in open(os.path.join(D, "valueop_rules.tsv")):
    if l.strip() and not l.startswith("#"):
        c = l.rstrip("\n").split("\t")
        vrules.append((re.compile(c[0]), c[1]))
ORDER = ["比べる", "揃える", "鍵", "同定", "パスを出す"]
with open(os.path.join(W, "valueops.tsv"), "w") as o:
    for m, t, n, k, cnt, u in sorted(syms):
        mem = n.replace("getter:", "")
        if mem.startswith("setter:"):
            mem = "=" + mem[7:]
        hit = {op for rx, op in vrules if rx.search(f"{m}|{t}|{mem}")}
        o.write(f"{u}\t{','.join(x for x in ORDER if x in hit) or 'なし'}\n")
print("外部シンボル", len(syms))
