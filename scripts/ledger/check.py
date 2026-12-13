"""閉じの検査: 今の項目(items/)と判定の表(tables/)を鍵で突き合わせる。
表に無い項目(候補つき)・表にあって今は無い行・表の鍵の重なり・判定の空欄があれば 1 で終わる。引数: items tables"""
import sys,collections
I,T=sys.argv[1:]
bad=0
for n in ['files','symbols','fs-owners','path-decls']:
    items={}
    for l in open(f'{I}/{n}.tsv'):
        k,name,cand=l.rstrip('\n').split('\t',2); items[k]=(name,cand)
    rows=[l.rstrip('\n').split('\t') for l in open(f'{T}/{n}.tsv') if l.strip()]
    keys=collections.Counter(r[0] for r in rows)
    dup=[k for k,c in keys.items() if c>1]
    empty=[r[0] for r in rows if len(r)<2 or not r[1].strip()]
    new=[k for k in items if k not in keys]
    gone=[k for k in keys if k not in items]
    for k in dup: print(f'{n}: 表の鍵が重なる\t{k}')
    for k in empty: print(f'{n}: 判定が空\t{k}')
    for k in new: print(f'{n}: 表に無い\t{k}\t{items[k][0]}\t候補: {items[k][1]}')
    for k in gone: print(f'{n}: 今は無い\t{k}')
    c=len(dup)+len(empty)+len(new)+len(gone); bad+=c
    print(f'== {n}: 項目 {len(items)} 表 {len(rows)} 差 {c}')
sys.exit(1 if bad else 0)
