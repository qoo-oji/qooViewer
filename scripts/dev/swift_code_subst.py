#!/usr/bin/env python3
"""Swift のソースで、正規表現の置き換えを**コードの部分だけ**に当てる(文字列リテラルとコメントには触れない。手元用)。

2026-12-08、保存データの読み書きの共通化の段 5e-I のレビュー R5eI-6(利用者の決定「置き換えは文字列とコメントに触れない」): 型の名前を一括で
置き換えたスクリプトが、テストの名前の文字列の中まで書き換えた。一括の置き換えはこれを通す。

使い方(ほかのスクリプトから):
    sys.path.insert(0, 'scripts/dev'); from swift_code_subst import substitute_code
    new_text = substitute_code(text, [(r'\\bCollectionItem\\b(?!Value)', 'CollectionItemValue')])
行ごとに見る近似: `//` からの行末と、`"…"` の中を置き換えない(複数行の `\"\"\"` 文字列は、開いた行から閉じる行まで置き換えない)。
"""
import re


def _code_spans(line):
    """行の中で、コードの部分の (start, end) の並び(文字列とコメントを除く)。"""
    spans, i, start, in_string = [], 0, 0, False
    while i < len(line):
        c = line[i]
        if in_string:
            if c == '\\':
                i += 2
                continue
            if c == '"':
                in_string = False
                start = i + 1
        else:
            if c == '"':
                spans.append((start, i))
                in_string = True
            elif line.startswith('//', i):
                spans.append((start, i))
                return spans
        i += 1
    if not in_string:
        spans.append((start, len(line)))
    return spans


def substitute_code(text, rules):
    out, in_block = [], False
    for line in text.split('\n'):
        if '"""' in line:
            in_block = not in_block if line.count('"""') % 2 == 1 else in_block
            out.append(line)
            continue
        if in_block or line.lstrip().startswith('//'):
            out.append(line)
            continue
        pieces, last = [], 0
        for start, end in _code_spans(line):
            pieces.append(line[last:start])
            segment = line[start:end]
            for pattern, replacement in rules:
                segment = re.sub(pattern, replacement, segment)
            pieces.append(segment)
            last = end
        pieces.append(line[last:])
        out.append(''.join(pieces))
    return '\n'.join(out)
