"""台帳の検査: 今の項目(items/)と判定の表(tables/)を鍵で突き合わせる(docs/16「検査」)。

落とす(1 で終わる)のは判定の要る差だけ(2026-12-17、依頼者の判断 ―― 写すだけの差で落とすのをやめた):
  - 同定の処置・記録の書き手の表の閉じと決めた値(identity.py、docs/16「同定の処置と記録の書き手」)
  - 永続化を包む外部シンボル(名前に UserDefaults・AppStorage・autosave などを含む)の層が PREF・DB でない(表の行と、表に無い記号の候補)
  - 外部シンボルで、表に無く層の候補が出ないもの(値の操作が同定の処置の項目の元になるので、人が決める)・表の行の層か値の操作が空・
    同じメンバーのプロパティとアクセサで値の操作が食い違う
  - どの表でも鍵の重なり
それ以外(ファイル・持ち主・宣言・関数の表に無い項目と今は無い行、判定が空・「?」の行)は数と一覧を出すだけ。表に無い項目は
候補で台帳を作る(effective.py)。
引数: items tables"""
import collections
import re
import sys

I, T = sys.argv[1:]
bad = 0


def blank(v):
    v = v.strip()
    return not v or v.startswith("?")


PERSIST = re.compile(r'userdefaults|appstorage|scenestorage|modelcontext|modelcontainer|persistentmodel|cfpreferences|autosave', re.I)

for n in ['files', 'symbols', 'fs-owners', 'path-decls', 'functions']:
    items = {}
    for l in open(f'{I}/{n}.tsv'):
        k, name, cand = l.rstrip('\n').split('\t', 2); items[k] = (name, cand)
    rows = [l.rstrip('\n').split('\t') for l in open(f'{T}/{n}.tsv') if l.strip()]
    keys = collections.Counter(r[0] for r in rows)
    dup = [k for k, c in keys.items() if c > 1]
    new = [k for k in items if k not in keys]
    gone = [k for k in keys if k not in items]
    if n == 'symbols':
        empty = [r[0] for r in rows if len(r) < 5 or blank(r[1]) or blank(r[4])]
        unjudged = [k for k in new if blank(items[k][1].split('\t')[0])]
        # 同じメンバーのプロパティとアクセサ(Swift の …vp と …vg、Objective-C の (py)名前 と (im)名前)は同じ値の操作に揃える
        vo = {r[0]: r[4] for r in rows if len(r) > 4}
        pair = []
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
        # 永続化を包む記号(docs/16「暗黙の永続化」、2026-12-14 の G2〜G4・G6): 表の行は判定の層、表に無い記号は候補の層で見る
        persist = [f'{r[0]}\t{r[1]}\t{r[3]}' for r in rows if len(r) > 3 and PERSIST.search(r[3]) and r[1] not in ('PREF', 'DB')]
        persist_new = [k for k in new if PERSIST.search(items[k][0]) and items[k][1].split('\t')[0] not in ('PREF', 'DB')]
        persist += [f'{k}\t{items[k][1].split(chr(9))[0]}\t{items[k][0]}(候補)' for k in persist_new]
    else:
        empty = [r[0] for r in rows if len(r) < 2 or blank(r[1])]
        unjudged = pair = persist = persist_new = []
    fails = [f'{n}: 表の鍵が重なる\t{k}' for k in dup]
    fails += [f'{n}: 層の候補が出ない(行を足す)\t{k}\t{items[k][0]}' for k in unjudged]
    if n == 'symbols':
        fails += [f'{n}: 判定が空\t{k}' for k in empty]
    fails += [f'{n}: プロパティとアクセサの値の操作が違う\t{p}' for p in pair]
    fails += [f'{n}: 永続化を包む記号の層が PREF・DB でない(層を PREF か DB にする)\t{p}' for p in persist]
    notes = [f'{n}: (差)表に無い\t{k}\t{items[k][0]}\t候補: {items[k][1]}' for k in new
             if k not in unjudged and k not in persist_new]
    notes += [f'{n}: (差)今は無い\t{k}' for k in gone]
    if n != 'symbols':
        notes += [f'{n}: (差)判定が空\t{k}' for k in empty]
    for line in fails + notes: print(line)
    bad += len(fails)
    print(f'== {n}: 項目 {len(items)} 表 {len(rows)} 表に無い {len(new)} 今は無い {len(gone)} 落とす {len(fails)}')

# 同定の処置(docs/16「同定の処置と記録の書き手」): 閉じに加え、除外の区分は決めた一覧だけ、「窓口」は窓口のフォルダの中だけ
from identity import EXCLUSIONS, OPERATIONS, OWNERS, PHASES, WINDOW  # noqa: E402

n = 'identity-dispositions'
items = {k: name for k, name, _ in (l.rstrip('\n').split('\t', 2) for l in open(f'{I}/{n}.tsv'))}
rows = [l.rstrip('\n').split('\t') for l in open(f'{T}/{n}.tsv') if l.strip()]
keys = collections.Counter(r[0] for r in rows)
problems = [f'{n}: 表の鍵が重なる\t{k}' for k, c in keys.items() if c > 1]
problems += [f'{n}: 表に無い\t{k}\t{name}\t候補: {"窓口" if name.partition(" @ ")[2].startswith(WINDOW) else "除外:<区分>"}'
             for k, name in items.items() if k not in keys]
problems += [f'{n}: 今は無い\t{k}' for k in keys if k not in items]
for r in rows:
    v = r[1].strip() if len(r) > 1 else ''
    where = items.get(r[0], '').partition(' @ ')[2]
    if v == '窓口':
        if r[0] in items and not where.startswith(WINDOW):
            problems.append(f'{n}: 窓口のフォルダの外で「窓口」\t{r[0]}\t{items[r[0]]}(窓口へ置き換えるか、除外の区分を書く)')
    elif v.startswith('除外:'):
        if v[3:] not in EXCLUSIONS:
            problems.append(f'{n}: 除外の区分が一覧に無い\t{r[0]}\t{v}(区分: {"・".join(EXCLUSIONS)})')
    else:
        problems.append(f'{n}: 判定が「窓口」でも「除外:<区分>」でもない\t{r[0]}\t{v}')
for p in problems: print(p)
bad += len(problems)
print(f'== {n}: 項目 {len(items)} 表 {len(rows)} 差 {len(problems)}')

# 記録の書き手: 閉じに加え、札・操作・時期は決めた値だけ、札ごとに 書く・付け替える・片付ける がそろう。
# 付け替えない札は「札:<札>\t付け替えない:<理由>」の行で明示する(閉じの対象にしない宣言の行)
n = 'record-owners'
items = {k: name for k, name, _ in (l.rstrip('\n').split('\t', 2) for l in open(f'{I}/{n}.tsv'))}
rows = [l.rstrip('\n').split('\t') for l in open(f'{T}/{n}.tsv') if l.strip()]
decl = {r[0][2:]: r[1] for r in rows if r[0].startswith('札:') and len(r) > 1}
rows = [r for r in rows if not r[0].startswith('札:')]
keys = collections.Counter(r[0] for r in rows)
problems = [f'{n}: 表の鍵が重なる\t{k}' for k, c in keys.items() if c > 1]
problems += [f'{n}: 表に無い\t{k}\t{name}\t候補: 札・操作・時期を読んで書く' for k, name in items.items() if k not in keys]
problems += [f'{n}: 今は無い\t{k}' for k in keys if k not in items]
have = collections.defaultdict(set)
for r in rows:
    if len(r) < 4:
        problems.append(f'{n}: 札・操作・時期のどれかが空\t{r[0]}'); continue
    owners = [o.strip() for o in r[1].split(',') if o.strip()]
    ops = [o.strip() for o in r[2].split(',') if o.strip()]
    if not owners or any(o not in OWNERS and o != '全部' for o in owners):
        problems.append(f'{n}: 札が一覧に無い\t{r[0]}\t{r[1]}(札: {"・".join(OWNERS)}・全部)')
    if not ops or any(o not in OPERATIONS for o in ops):
        problems.append(f'{n}: 操作が一覧に無い\t{r[0]}\t{r[2]}(操作: {"・".join(OPERATIONS)})')
    if r[3].strip() not in PHASES:
        problems.append(f'{n}: 時期が一覧に無い\t{r[0]}\t{r[3]}(時期: {"・".join(PHASES)})')
    for o in (OWNERS if '全部' in owners else owners):
        have[o].update(ops)
for tag, v in decl.items():
    if tag not in OWNERS or not v.startswith('付け替えない:') or len(v) <= len('付け替えない:'):
        problems.append(f'{n}: 宣言の行の形が違う\t札:{tag}\t{v}(「札:<札>\t付け替えない:<理由>」)')
for tag in OWNERS:
    for need in ('書く', '付け替える', '片付ける'):
        if need == '付け替える' and tag in decl:
            continue
        if need not in have[tag]:
            problems.append(f'{n}: 札 {tag} に「{need}」の行が無い' + ('(付け替えないなら「札:' + tag + '\t付け替えない:<理由>」)' if need == '付け替える' else ''))
for p in problems: print(p)
bad += len(problems)
print(f'== {n}: 項目 {len(items)} 表 {len(rows)} 差 {len(problems)}')

sys.exit(1 if bad else 0)
