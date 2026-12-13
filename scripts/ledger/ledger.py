"""台帳の中身を作る(docs/16-resource-ledger.md「台帳の表」)。どれも判定の表(tables/)とコードから毎回作り直す。

使い方: ledger.py <作業フォルダ> <表のフォルダ> <qooViewer モジュールの記号のフォルダ> <リポジトリ>
出力(作業フォルダ/ledger/):
  files.tsv    ファイル → 機能(tables/files.tsv)
  occ.tsv      参照 1 件ごとの 層・操作・持ち主・関数(occurrences.py の出力に機能を足す)
  db.tsv       DB(SwiftData)のモデル → 機能・ファイル・持ち主・関数。モデルは @Model の付いた型をインデックスから引く
  fs.tsv       ファイルシステムに触る持ち主 → 操作・データの種類(tables/fs-owners.tsv)
  pref.tsv     設定(UserDefaults)の鍵 → 機能・場所・操作・持ち主・関数(鍵の式はソースの行から読む)
  shared.tsv   プロセス内の共有状態(static / グローバルの let・var)の区分・名前・型・ファイル
  calls.tsv    呼び出しの辺(関数の USR → 呼ぶ先の USR)
  functions.tsv 関数 → 名前・場所・機能・触る資源(層:操作)・扱う値の区分・値の操作・扱い方(tables/functions.tsv)
  routes.txt   機能ごとに、資源の層へ 直接 / 基盤(B-*・P-*)経由 で届く関数の数
  identity-entry-unused.tsv  同定の窓口のフォルダの関数のうち、アプリの中のどこからも呼ばれないもの(報告だけ。identity.py)
"""
import collections
import glob
import json
import os
import re
import sys

from normalize import in_scope

W, T, SG, REPO = sys.argv[1:]
O = os.path.join(W, "ledger")
os.makedirs(O, exist_ok=True)
main = os.path.join(W, "main.tsv")


def write(name, rows):
    with open(os.path.join(O, name), "w") as o:
        for r in rows:
            o.write("\t".join(map(str, r)) + "\n")


ff = {c[0]: c[1] for c in (l.rstrip("\n").split("\t") for l in open(os.path.join(T, "files.tsv")))}
write("files.tsv", sorted(ff.items()))
occ = [l.rstrip("\n").split("\t") for l in open(os.path.join(W, "occ.tsv"))]
write("occ.tsv", [[ff.get(r[0], "?")] + r for r in occ])

# DB: @Model の付いた型(マクロの参照の行の直後に定義がある型)
rows = [l.rstrip("\n").split("\t") for l in open(main, encoding="utf-8")]
macro_at = collections.defaultdict(list)
class_defs = collections.defaultdict(list)
for c in rows:
    if len(c) < 12 or not in_scope(c[2]):
        continue
    if c[10] == "s:9SwiftData5Modelyycfm" and int(c[5]) & 4:
        macro_at[c[2]].append(int(c[3]))
    if c[6] == "7" and int(c[5]) & 2:
        class_defs[c[2]].append((int(c[3]), c[10], c[9]))
musr = {}
for f, lines in macro_at.items():
    for ln in lines:
        after = sorted(d for d in class_defs[f] if d[0] >= ln)
        if after:
            musr[after[0][1]] = after[0][2]
models = set(musr.values())
refs = collections.defaultdict(set)
for c in rows:
    if len(c) >= 12 and in_scope(c[2]) and c[10] in musr and int(c[5]) & 4 and c[11]:
        refs[c[11].split(" | ")[0].split(" ", 1)[0]].add(musr[c[10]])
bymodel = collections.defaultdict(set)
for f, ln, layer, op, k, ow, fn, cu, ou in occ:
    if layer != "DB":
        continue
    ms = refs.get(cu, set()) or ({ow} if ow in models else {"(ストア全体)"})
    for m in ms:
        bymodel[m].add((ff.get(f, "?"), f, ow, fn))
write("db.tsv", [(m,) + x for m, s in sorted(bymodel.items()) for x in sorted(s)])

# FS
write("fs.tsv", [l.rstrip("\n").split("\t") for l in open(os.path.join(T, "fs-owners.tsv"))])

# 設定: 鍵の式をソースの行から読む
src = {}


def lines_of(f):
    if f not in src:
        src[f] = open(os.path.join(REPO, f), encoding="utf-8").read().split("\n")
    return src[f]


pref = []
for f, ln, layer, op, k, ow, fn, cu, ou in occ:
    if layer != "PREF" or f.startswith(("pkg/", "gen/")):
        continue
    s = lines_of(f)[int(ln) - 1]
    m = re.search(r"forKey:\s*([^)]*)\)", s) or re.search(r"forName:\s*([^)]*)\)", s)
    member = k.split("|")[-1]
    if m:
        e = re.sub(r"^Self\.", "", m.group(1).strip())
        dyn = not re.match(r'^(Keys\.[A-Za-z]+|[A-Za-z]+Key|"[^"]+"|[A-Za-z]+\.[A-Za-z]+Key|profile\.key\(Keys\.[A-Za-z]+)', e)
        b = ("動的:" if dyn else "") + (e if e.startswith(('"', "profile", "Keys")) else f"{ow}.{e}")
    elif member == "set(_:forKey:)":
        # 鍵が次の行以降にある呼び出し
        s5 = " ".join(lines_of(f)[int(ln) - 1:int(ln) + 4])
        m = re.search(r"forKey:\s*([^)]*)\)", s5)
        e = re.sub(r"^Self\.", "", m.group(1).strip()) if m else "?"
        b = e if e.startswith(('"', "profile", "Keys")) else f"{ow}.{e}"
    elif member in ("UserDefaults", "standard"):
        b = "(defaults の受け渡し)"
    else:
        b = "(キーを指定しない: " + member + ")"
    pref.append((b, ff.get(f, "?"), f, ln, op, ow, fn))
write("pref.tsv", pref)

# 共有状態(qooViewer モジュールの static / グローバルの let・var)
syms = []; kinds = {}
for jf in glob.glob(os.path.join(SG, "*.json")):
    for s in json.load(open(jf))["symbols"]:
        syms.append(s); kinds[s["names"]["title"]] = s["kind"]["identifier"]
reftypes = {t for t, k in kinds.items() if k in ("swift.class", "swift.actor")}
KNOWN_REF = (r"^(NS[A-Z]\w*|DispatchQueue|DispatchSemaphore|DispatchGroup|Mutex<.*>|OSAllocatedUnfairLock.*|NotificationCenter|"
             r"UserDefaults|FileManager|CIContext|Logger|URLSession|NSXPCConnection|Task<.*>|AnyCancellable|PassthroughSubject.*|"
             r"CurrentValueSubject.*|CGColorSpace|NWBrowser|QLThumbnailGenerator)$")
roots = dict(l.rstrip("\n").split("\t", 1) for l in open(os.path.join(os.path.dirname(SG.rstrip("/")), "..", "paths.tsv")))
repo_root = os.path.normpath(roots["repo"]) + "/"
shared = []
for s in syms:
    k = s["kind"]["identifier"]
    if k not in ("swift.type.property", "swift.var"):
        continue
    d = "".join(x["spelling"] for x in s.get("declarationFragments", []))
    if "{ get" in d:
        continue
    if k == "swift.type.property" and not re.search(r"\bstatic (let|var)\b", d):
        continue
    t = re.sub(r"\s*=.*$", "", d.split(":", 1)[1].strip() if ":" in d else "")
    uri = s.get("location", {}).get("uri", "")
    p = os.path.normpath(uri[len("file://"):]) if uri.startswith("file://") else ""
    f = p[len(repo_root):] if p.startswith(repo_root) else ""
    base = re.sub(r"[?!]$", "", t)
    if " var " in " " + d + " ":
        cls = "共有の可変状態(static var / グローバル var)"
    elif base in reftypes or re.match(KNOWN_REF, base):
        cls = "共有の参照型(static let)"
    else:
        cls = "定数"
    shared.append((cls, ".".join(s["pathComponents"]), t, f))
write("shared.tsv", sorted(shared))

# 経路
deffile = {}; calls = collections.defaultdict(set)
for c in rows:
    if len(c) < 12 or not in_scope(c[2]):
        continue
    roles = int(c[5]); u = c[10]
    if roles & 2 and u not in deffile:
        deffile[u] = c[2]
    if roles & 4 and c[11]:
        calls[c[11].split(" | ")[0].split(" ", 1)[0]].add(u)
write("calls.tsv", sorted((u, v) for u, vs in calls.items() for v in vs if v in deffile))
RES = {"FS", "VOL", "TRASH", "PREF", "DB", "IPC", "NET", "PB", "WS", "QL", "DNOTIF", "SOUND", "LOG", "OSINFO", "BUNDLE", "DYN"}
direct = collections.defaultdict(set)
for f, ln, layer, op, k, ow, fn, cu, ou in occ:
    if layer in RES and cu:
        direct[cu].add(layer)


def feat(u):
    return ff.get(deffile.get(u, ""), "?")


memo = {}


def via_base(u, depth, seen):
    if u in memo:
        return memo[u]
    if u in seen or depth > 40:
        return set()
    seen.add(u)
    out = set(direct.get(u, ()))
    for v in calls.get(u, ()):
        if feat(v)[:2] in ("B-", "P-"):
            out |= via_base(v, depth + 1, seen)
    memo[u] = out
    return out


dct = collections.defaultdict(lambda: collections.defaultdict(set))
bse = collections.defaultdict(lambda: collections.defaultdict(set))
for u, layers in direct.items():
    for L in layers:
        dct[feat(u)][L].add(u)
for u in list(calls):
    F = feat(u)
    if F[:2] in ("B-", "P-", "G-", "?"):
        continue
    for v in calls[u]:
        if feat(v)[:2] in ("B-", "P-"):
            for L in via_base(v, 0, set()):
                bse[F][L].add(u)
order = ["FS", "VOL", "TRASH", "PREF", "DB", "IPC", "NET", "PB", "WS", "QL", "LOG", "OSINFO", "BUNDLE", "DYN"]
with open(os.path.join(O, "routes.txt"), "w") as o:
    o.write("機能ごとに 直接/基盤経由 で届く関数の数\n" + "feature".ljust(14) + "".join(L.rjust(9) for L in order) + "\n")
    for F in sorted(set(dct) | set(bse)):
        if F[:2] in ("F-", "U-"):
            o.write(F.ljust(14) + "".join((f"{len(dct[F][L])}/{len(bse[F][L])}" if dct[F][L] or bse[F][L] else ".").rjust(9)
                                          for L in order) + "\n")
print("台帳:", O, "モデル", len(models), "設定の参照", len(pref), "共有状態", len(shared))

# 関数: USR・名前・場所・機能・触る資源(層:操作)・扱う値の区分・値の操作・扱い方(tables/functions.tsv の判定)
res = collections.defaultdict(set)
for r in occ:
    if r[2] != "NONE" and len(r) > 7 and r[7]:
        res[r[7]].add(f"{r[2]}:{r[3]}")
frows = []
for c in (l.rstrip("\n").split("\t") for l in open(os.path.join(T, "functions.tsv")) if l.strip()):
    usr, vals, vops = (c[0].split("|") + ["", ""])[:3]
    name, _, where = c[2].partition(" @ ") if len(c) > 2 else ("", "", "")
    frows.append([usr, name, where, ff.get(where.rsplit(":", 1)[0], "?"), ",".join(sorted(res.get(usr, ()))), vals, vops, c[1]])
write("functions.tsv", sorted(frows, key=lambda r: (r[2], r[1])))

from identity import unused_entries  # noqa: E402
unused = unused_entries(W)
write("identity-entry-unused.tsv", unused)
print("同定の窓口で、アプリの中から呼ばれない関数:", len(unused), "(ledger/identity-entry-unused.tsv)")
