"""判定の表に、表に無い項目の候補を足した「使う表」を作る(docs/16「作り方」の「使う表」、2026-12-17)。

台帳と同定の項目は、この使う表から作る。判定の表(tables/)は人の判定だけを持ち、表に無い項目は候補のまま使う ―― 新しいファイル・記号・
関数が出るたびに表へ行を写す手間をやめた(依頼者の判断)。判定の要る差だけは check.py が落とす。

  effective.py <作業フォルダ> <判定の表> <使う表>  使う表を判定の表の写しで作り、外部シンボルの候補を足す(build-ledger.sh)
  merge(name, items, committed, out)  committed の表の行に、items(鍵・読める名前・候補)のうち表に無い項目を、表の列の並びにして足し、
                                      out の表へ書く。
"""
import os


def _to_row(name, key, label, cand):
    """項目(鍵・読める名前・候補)を、判定の表の列の並びにする。"""
    if name == "symbols":
        layer, op, vop = (cand.split("\t") + ["", "", ""])[:3]
        return [key, layer, op, label, vop.removeprefix("値の操作: ")]
    if name == "path-decls":
        return [key, cand, "候補"] + label.split("\t")
    # files・fs-owners・functions: 鍵・判定・読める名前
    return [key, cand, label]


def merge(name, items, committed, out):
    rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(committed, f"{name}.tsv"), encoding="utf-8") if l.strip()]
    have = {r[0] for r in rows}
    rows += [_to_row(name, k, label, cand) for k, label, cand in items if k not in have]
    with open(os.path.join(out, f"{name}.tsv"), "w", encoding="utf-8") as o:
        for r in rows:
            o.write("\t".join(r) + "\n")


def symbol_items(W):
    """外部シンボルの項目(鍵・読める名前・候補)。symbols.py の出力から(items.py と、occurrences.py の前の使う表が使う)。"""
    vops = dict(l.rstrip("\n").split("\t") for l in open(os.path.join(W, "valueops.tsv")))
    return [(u, k, f"{layer}\t{op}\t値の操作: {vops.get(u, 'なし')}") for k, layer, op, c, u, line in
            (l.rstrip("\n").split("\t") for l in open(os.path.join(W, "classified.tsv")))]


if __name__ == "__main__":
    # 使い方: effective.py <作業フォルダ> <判定の表のフォルダ> <使う表のフォルダ>
    #   使う表のフォルダを判定の表の写しで作り直し、外部シンボルの候補を足す(occurrences.py の前。ほかの表は items.py が足す)。
    import shutil
    import sys
    W, committed, out = sys.argv[1:]
    shutil.rmtree(out, ignore_errors=True)
    shutil.copytree(committed, out)
    merge("symbols", symbol_items(W), committed, out)
