#!/usr/bin/env python3
"""この差分で足した宣言に、前からある doc コメント(///)が付いていないかを確かめる(手元用。CI には載せない)。

2026-12-08、保存データの読み書きの共通化の段 5e のレビュー R5eL-3(利用者の決定): 新しい関数を既存の関数の doc コメントと本体の
間に差し込むと、既存の説明が新しい関数に付き、既存の関数は説明を失う。コンパイラもテストも気づかない。

使い方:
    scripts/dev/check-moved-doc-comments.py            # 作業ツリーと HEAD の差分
    scripts/dev/check-moved-doc-comments.py <rev>      # 作業ツリーと <rev> の差分

足した行(+)のうち宣言(func・init・var・let・case・struct・class・enum・protocol・extension・subscript・typealias)の
すぐ上の /// の塊を見る。属性(@…)の行は飛ばす。塊に前からある行があり、比べる版でその行のすぐ下にあった宣言と**名前が違う**なら
知らせる(終了コード 1)。名前が同じなら、宣言の書き換え(型・引数の変更)か、同じ名前の口を包んだもので、説明はその名前の口に付いたまま。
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
