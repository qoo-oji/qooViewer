#!/usr/bin/env python3
"""この差分で足した宣言に、前からある doc コメント(///)が付いていないかを確かめる(手元用。CI には載せない)。

2026-12-08、保存データの読み書きの共通化の段 5e のレビュー R5eL-3(利用者の決定): 新しい関数を既存の関数の doc コメントと本体の
間に差し込むと、既存の説明が新しい関数に付き、既存の関数は説明を失う。コンパイラもテストも気づかない。

使い方:
    scripts/dev/check-moved-doc-comments.py            # 作業ツリーと HEAD の差分
    scripts/dev/check-moved-doc-comments.py <rev>      # 作業ツリーと <rev> の差分

(1) 足した行(+)のうち宣言(func・init・var・let・case・struct・class・enum・protocol・extension・subscript・typealias)の
すぐ上の /// の塊を見る。属性(@…)の行は飛ばす。塊に前からある行があり、比べる版でその行のすぐ下にあった宣言と**名前が違う**なら
知らせる(終了コード 1)。名前が同じなら、宣言の書き換え(型・引数の変更)か、同じ名前の口を包んだもので、説明はその名前の口に付いたまま。
(3) 新しい宣言の上の説明が「前からの説明 + 書き足した説明」になっていないか(前からの行が比べる版でほかの宣言の説明として完結していたとき)。
(2) 比べる版で doc コメントを持っていた宣言が、今の版で(アクセス修飾子の付け外しを除いて同じ宣言のまま)説明を失っていないか。
2026-12-08、段 5e-C のレビュー R5eC-2: 新旧の関数が同じ名前(`items`)だと (1) は見分けられず、元の説明の下に新しい説明を書き足した形が
素通りした。(2) は、元の関数(`private` を付けただけ)から説明が離れたことで拾う。
"""
import re
import subprocess
import sys

DECL = re.compile(
    r'^\s*(?:(?:public|private|fileprivate|internal|open|nonisolated|static|final|override|mutating|'
    r'convenience|required|lazy|weak|@MainActor|@discardableResult|@objc)\s+)*'
    r'(?:func|init|var|let|case|struct|class|enum|protocol|extension|subscript|typealias|actor)\b')
ATTR = re.compile(r'^\s*@\w')
DOC = re.compile(r'^\s*///')


def added_lines(base):
    out = subprocess.run(['git', 'diff', '-U0', base, '--', '*.swift'], capture_output=True, text=True, check=True).stdout
    result = {}
    current = None
    for line in out.splitlines():
        if line.startswith('+++ '):
            path = line[4:]
            current = None if path == '/dev/null' else path[2:] if path.startswith('b/') else path
            if current is not None:
                result.setdefault(current, set())
        elif line.startswith('@@') and current is not None:
            m = re.search(r'\+(\d+)(?:,(\d+))?', line)
            start = int(m.group(1))
            count = int(m.group(2)) if m.group(2) is not None else 1
            result[current].update(range(start, start + count))
    return result


NAME = re.compile(r'\b(?:func|init|var|let|case|struct|class|enum|protocol|extension|subscript|typealias|actor)\b\s*([A-Za-z_][A-Za-z_0-9]*)?')


def decl_name(text):
    m = NAME.search(text)
    if not m:
        return None
    return m.group(1) or text.strip().split('(')[0].split()[-1]


def old_following_decls(old_lines, line_text):
    """比べる版で、この /// の行の下(続く /// と属性を飛ばした所)にあった宣言の名前の集合。同じ行が何度あっても全部見る。
    コメントの塊の中の行を直していても見つかるよう、行 1 つで探す(塊ごと探すと、塊の中を 1 行直しただけで見つからない)。"""
    names = set()
    for i, old in enumerate(old_lines):
        if old != line_text:
            continue
        j = i + 1
        while j < len(old_lines) and (DOC.match(old_lines[j]) or (ATTR.match(old_lines[j]) and not DECL.match(old_lines[j]))):
            j += 1
        if j < len(old_lines) and DECL.match(old_lines[j]):
            names.add(decl_name(old_lines[j]))
    return names


MODIFIERS = re.compile(r'^\s*(?:(?:public|private|fileprivate|internal|open|@discardableResult)\s+)*')


def normalized_decl(text):
    """宣言の行から、アクセス修飾子と前後の空白を除いたもの(`private` を付けただけの同じ宣言を同じと見る)。"""
    return MODIFIERS.sub('', text).strip()


def has_doc_above(lines, index):
    """lines[index] の宣言のすぐ上(属性を飛ばした所)に /// があるか。"""
    i = index - 1
    while i >= 0 and ATTR.match(lines[i]) and not DECL.match(lines[i]):
        i -= 1
    return i >= 0 and DOC.match(lines[i]) is not None


LABELS = re.compile(r'\(([^)]*)\)')


def trailing_labels(text):
    """宣言の引数のうち、2 つ目からの引数の外向きの名前(`items(in collection: X, sort: Y)` なら ['sort'])。"""
    m = LABELS.search(text)
    if not m:
        return []
    labels = []
    for part in m.group(1).split(',')[1:]:
        part = part.strip()
        if not part:
            continue
        labels.append(part.split(':')[0].split()[0])
    return labels


def full_decl(lines, index):
    """宣言を、引数の閉じ括弧か本体の `{` の行までつないだもの(引数を次の行に書く宣言も数えられるように)。"""
    parts = []
    for line in lines[index:index + 8]:
        parts.append(line.strip())
        if ')' in line or '{' in line:
            break
    return ' '.join(parts)


def doc_block_end(lines, index):
    """lines[index] の宣言の上の doc の塊の最後の行(無ければ None)。"""
    i = index - 1
    while i >= 0 and ATTR.match(lines[i]) and not DECL.match(lines[i]):
        i -= 1
    return i if i >= 0 and DOC.match(lines[i]) else None


def following_decl(lines, index):
    """lines[index](/// の行)の下の宣言の行番号(続く /// と属性を飛ばす)。"""
    j = index + 1
    while j < len(lines) and (DOC.match(lines[j]) or (ATTR.match(lines[j]) and not DECL.match(lines[j]))):
        j += 1
    return j if j < len(lines) and DECL.match(lines[j]) else None


def lost_docs(path, old_lines, new_lines):
    """比べる版で doc を持っていた宣言のうち、今の版で同じ宣言(修飾子を除いて)が doc を持たなくなったもの。

    元の説明が、同じ名前で引数の数も同じ口(窓口の外向きの包み ―― `items(in:sort:)` → `items(inCollectionID:sort:)`、
    `add(_:to:)` → `add(_:toCollectionID:)`)の上へ移っただけなら知らせない。違う口の上へ移った(`items(inCollectionID:)` ―― 並べ替えない口)・
    どこにも無いなら知らせる。"""
    found = []
    old_count, new_index = {}, {}
    for text in old_lines:
        if DECL.match(text):
            old_count[normalized_decl(text)] = old_count.get(normalized_decl(text), 0) + 1
    for j, text in enumerate(new_lines):
        if DECL.match(text):
            new_index.setdefault(normalized_decl(text), []).append(j)
    for i, text in enumerate(old_lines):
        key = normalized_decl(text)
        if not DECL.match(text) or old_count.get(key) != 1 or len(new_index.get(key, [])) != 1:
            continue
        end = doc_block_end(old_lines, i)
        if end is None:
            continue
        j = new_index[key][0]
        if has_doc_above(new_lines, j):
            continue
        # 元の説明が、今の版でどの宣言の上にあるか(説明の中の行を直していることがあるので、最後の行から順に、今の版にもある行で探す)。
        start = end
        while start > 0 and DOC.match(old_lines[start - 1]):
            start -= 1
        moved_to = None
        for old_line in reversed(old_lines[start:end + 1]):
            # 中身のある行で、今の版に 1 度だけある行(空の `///` やよくある行で、別の宣言を拾わないように)。
            if len(old_line.strip()) <= 8:
                continue
            hits = [n for n, line in enumerate(new_lines) if line == old_line]
            if len(hits) == 1:
                moved_to = following_decl(new_lines, hits[0])
                break
        if moved_to is not None and decl_name(new_lines[moved_to]) == decl_name(text) \
                and len(trailing_labels(full_decl(new_lines, moved_to))) == len(trailing_labels(full_decl(old_lines, i))):
            continue
        found.append(f'{path}:{j + 1}: 前からの宣言が doc コメントを失った(比べる版の {i + 1} 行には付いていた)')
    return found


def main():
    base = sys.argv[1] if len(sys.argv) > 1 else 'HEAD'
    problems = []
    for path, added in added_lines(base).items():
        try:
            lines = open(path, encoding='utf-8').read().split('\n')
        except FileNotFoundError:
            continue
        old = subprocess.run(['git', 'show', f'{base}:{path}'], capture_output=True, text=True)
        old_lines = old.stdout.split('\n') if old.returncode == 0 else []
        problems.extend(lost_docs(path, old_lines, lines))
        old_decls = {normalized_decl(t) for t in old_lines if DECL.match(t)}
        for number in sorted(added):
            text = lines[number - 1] if number - 1 < len(lines) else ''
            if not DECL.match(text):
                continue
            i = number - 2
            while i >= 0 and ATTR.match(lines[i]) and not DECL.match(lines[i]):
                i -= 1
            block = []
            while i >= 0 and DOC.match(lines[i]):
                block.append(i + 1)
                i -= 1
            # 塊のうち前からある行(新しく書いた /// の上に前からの /// が続く形も ―― 差し込んだ関数に自分の説明を書いても、その上の
            # 前からの説明は新しい関数に付いてしまう)。
            kept = sorted(n for n in block if n not in added)
            # (3) 前からの説明の下に新しい説明を書き足した形(新しい宣言の上の塊が「前からの行の続き + この差分の行の続き」で、前からの行は比べる版で
            # ほかの宣言の説明として完結していた)。同じ名前・同じ引数の数の口でも知らせる ―― 2026-12-08、段 5f のレビュー R5f-6(段 5e-C の R5eC-2 も
            # この形): 元の説明と新しい説明が 1 つの説明として新しい口に付き、元の口は説明を失う。
            ordered = sorted(block)
            # 型の宣言(class・struct・enum・protocol・extension)は対象にしない ―― 適合を足して宣言の行が変わり、説明の行を 1 つ直しただけの形と
            # 見分けられない。この形の誤りは関数・プロパティで起きた。
            is_type_decl = re.search(r'\b(class|struct|enum|protocol|extension|actor)\b', text) is not None
            if kept and not is_type_decl and normalized_decl(text) not in old_decls:
                first_added = next((k for k, n in enumerate(ordered) if n in added), None)
                if first_added is not None and first_added > 0 and all(n in added for n in ordered[first_added:]) \
                        and all(n not in added for n in ordered[:first_added]):
                    upper = ordered[first_added - 1]
                    if old_following_decls(old_lines, lines[upper - 1]):
                        problems.append(f'{path}:{number}: 前からの説明({ordered[0]}〜{upper} 行)の下に新しい説明を書き足して、新しい宣言に付けている')
                        continue
            if kept:
                # 前からある行のうち宣言にいちばん近い行で探す。
                if decl_name(text) in old_following_decls(old_lines, lines[kept[-1] - 1]):
                    continue
                problems.append(f'{path}:{number}: 足した宣言に前からある doc コメント({kept[0]}〜{kept[-1]} 行)が付いている')
    for p in problems:
        print(p)
    if problems:
        print(f'{len(problems)} 件。新しい宣言は既存の doc コメントの手前か、既存の宣言の閉じ括弧の後に入れる。')
        return 1
    print('ok: 足した宣言に前からある doc コメントは付いていない')
    return 0


if __name__ == '__main__':
    sys.exit(main())
