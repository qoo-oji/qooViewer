"""台帳の範囲と鍵を決める、ただ 1 つの場所(docs/16-resource-ledger.md「範囲」)。

取り出した材料(extract.sh の出力)の main.tsv.gz を読み、ファイルの列(2・3 列目)を次のように書き換えた main.tsv を作る。
後の手順はどれも「ファイルの列が / で始まらない = 範囲の中で、その文字列が鍵」とだけ見る(in_scope)。
  - アプリ・XPC のソース: リポジトリからの相対パス。今のチェックアウトの `git ls-files`(未追跡で無視されないものを含む)にある
    qooViewer/・StackNestConnector/・NetworkVolumeConnector/ の .swift だけ(インデックスの古いユニットは拾わない)
  - パッケージ: pkg/<取り出し先からの相対>。アプリ・XPC の 3 モジュールから参照をたどって届くモジュールのファイル(ヘッダーを含む)だけ。
    テストだけが使うモジュール(StackNestViewerKitTesting)は build-for-testing(local.sh)でインデックスに入るが、届かないので外れる
  - 生成物: gen/<ターゲット>/<ファイル>(…/<ターゲット>(-t)?.build/DerivedSources/<ファイル>)。届くモジュールのユニットのものだけ
  - それ以外(SDK・テスト・古いユニット): 元のパスのまま(範囲の外)
パスの綴りは、.. を畳み、/private/tmp・/private/var を /tmp・/var に揃える(インデックスに両方が混ざる)。
取り出したマシンのパスの根は paths.tsv から読むので、別のマシンの材料を通しても同じ鍵になる。

使い方: normalize.py <材料のフォルダ> <作業フォルダ>   出力: <作業フォルダ>/main.tsv・scope.txt
"""
import collections
import gzip
import os
import re
import subprocess
import sys

APP_MODULES = ("qooViewer", "StackNestConnector", "NetworkVolumeConnector")
APP_DIRS = ("qooViewer/", "StackNestConnector/", "NetworkVolumeConnector/")
GEN = re.compile(r"/([^/]+?)(?:-t)?\.build/DerivedSources/([^/]+)$")


def in_scope(f):
    return bool(f) and not f.startswith("/")


def spelling(p):
    p = os.path.normpath(p)
    if p.startswith("/private/") and p[8:].startswith(("/tmp/", "/var/")):
        p = p[8:]
    return p


def main():
    art, work = sys.argv[1:]
    here = os.path.dirname(os.path.abspath(__file__))
    repo_local = os.path.realpath(os.path.join(here, "..", ".."))
    roots = dict(l.rstrip("\n").split("\t", 1) for l in open(os.path.join(art, "paths.tsv")))
    repo = spelling(roots["repo"]) + "/"
    pkg = spelling(roots["pkg"]) + "/"
    ls = subprocess.run(["git", "-C", repo_local, "ls-files", "--cached", "--others", "--exclude-standard", "--"]
                        + [d + "*.swift" for d in APP_DIRS], capture_output=True, text=True, check=True).stdout.split("\n")
    app_files = {f for f in ls if f}

    cache = {}

    def raw_key(p):
        """範囲を絞る前の鍵(リポジトリ・パッケージ・生成物)。どれでもなければ None。"""
        if not p:
            return None
        if p in cache:
            return cache[p]
        q = spelling(p)
        k = None
        if q.startswith(pkg):
            k = "pkg/" + q[len(pkg):]
        elif "/DerivedSources/" in q:
            m = GEN.search(q)
            k = f"gen/{m.group(1)}/{m.group(2)}" if m else None
        elif q.startswith(repo):
            k = q[len(repo):]
            if k not in app_files:
                k = None
        cache[p] = k
        return k

    src = os.path.join(art, "main.tsv.gz")
    rows = [l.rstrip("\n").split("\t") for l in gzip.open(src, "rt", encoding="utf-8")]

    # パッケージのモジュールのうち、アプリ・XPC の 3 モジュールから参照をたどって届くもの
    defmod = {}
    for r in rows:
        if len(r) >= 11 and r[0] and int(r[5]) & 3:
            k = raw_key(r[2])
            if k and k.startswith("pkg/"):
                defmod.setdefault(r[10], r[0])
    refs = collections.defaultdict(set)
    for r in rows:
        if len(r) >= 11:
            m = defmod.get(r[10])
            if m and m != r[0]:
                refs[r[0]].add(m)
    reach = set(APP_MODULES)
    todo = list(APP_MODULES)
    while todo:
        for m in refs[todo.pop()]:
            if m not in reach:
                reach.add(m)
                todo.append(m)

    def key(module, p):
        k = raw_key(p)
        if k is None:
            return None
        if k.startswith(("pkg/", "gen/")) and module and module not in reach:
            return None
        return k

    os.makedirs(work, exist_ok=True)
    scope = set(app_files)
    with open(os.path.join(work, "main.tsv"), "w", encoding="utf-8") as o:
        for r in rows:
            if len(r) >= 3:
                for i in (1, 2):
                    k = key(r[0], r[i])
                    if k is not None:
                        r[i] = k
                        scope.add(k)
                    elif r[i]:
                        r[i] = spelling(r[i])
            o.write("\t".join(r) + "\n")
    with open(os.path.join(work, "scope.txt"), "w") as o:
        for f in sorted(scope):
            o.write(f + "\n")
    unreached = sorted({m for m in defmod.values()} - reach)
    print("範囲のファイル", len(scope), "届くパッケージのモジュール", len(reach) - len(APP_MODULES), "届かない", unreached)


if __name__ == "__main__":
    main()
