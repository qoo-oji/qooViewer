"""閉じの検査: 今の項目(items/)と判定の表(tables/)を鍵で突き合わせる。
表に無い項目(候補つき)・表にあって今は無い行・表の鍵の重なり・判定の空欄(「?」で始まるものを含む)があれば 1 で終わる。
symbols.tsv は 5 列目(値の操作)も空欄を落とし、同じメンバーのプロパティとアクセサで値の操作が食い違えば落とす。引数: items tables"""
import collections
import re
import sys

I, T = sys.argv[1:]
bad = 0


def blank(v):
    v = v.strip()
    return not v or v.startswith("?")


for n in ['files', 'symbols', 'fs-owners', 'path-decls', 'functions']:
    items = {}
    for l in open(f'{I}/{n}.tsv'):
        k, name, cand = l.rstrip('\n').split('\t', 2); items[k] = (name, cand)
    rows = [l.rstrip('\n').split('\t') for l in open(f'{T}/{n}.tsv') if l.strip()]
    keys = collections.Counter(r[0] for r in rows)
    dup = [k for k, c in keys.items() if c > 1]
    empty = [r[0] for r in rows if len(r) < 2 or blank(r[1]) or (n == 'symbols' and (len(r) < 5 or blank(r[4])))]
    new = [k for k in items if k not in keys]
    gone = [k for k in keys if k not in items]
    pair = []
    if n == 'symbols':
        # 同じメンバーのプロパティとアクセサ(Swift の …vp と …vg、Objective-C の (py)名前 と (im)名前)は同じ値の操作に揃える
        vo = {r[0]: r[4] for r in rows if len(r) > 4}
        for u, v in vo.items():
            other = None
            m = re.match(r'^(.*)vp(Z?)$', u)
            if m:
                other = f'{m.group(1)}vg{m.group(2)}'
            m = re.match(r'^(.*)\(py\)(\w+)$', u)
            if m:
                other = f'{m.group(1)}(im){m.group(2)}'
            if other in vo and vo[other] != v:
                pair.append(f'{u}\t{v}\t{other}\t{vo[other]}')
    for k in dup: print(f'{n}: 表の鍵が重なる\t{k}')
    for k in empty: print(f'{n}: 判定が空\t{k}')
    for k in new: print(f'{n}: 表に無い\t{k}\t{items[k][0]}\t候補: {items[k][1]}')
    for k in gone: print(f'{n}: 今は無い\t{k}')
    for p in pair: print(f'{n}: プロパティとアクセサの値の操作が違う\t{p}')
    c = len(dup) + len(empty) + len(new) + len(gone) + len(pair); bad += c
    print(f'== {n}: 項目 {len(items)} 表 {len(rows)} 差 {c}')
sys.exit(1 if bad else 0)
