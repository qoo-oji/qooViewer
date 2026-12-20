import Foundation

/// 設計コンセプト3.1節(現在の表示を基準に自動でレイアウトする)・3.3節(伝播範囲選択)で
/// 共通して使う、パリティ再計算アルゴリズム。
///
/// 基本方針: 既存の横長画像ヒューリスティック(ViewerViewModel.isWideImage/
/// shouldPairWithNextPage)を、単発の判定ではなく「範囲全体に対してあらかじめ計算し、
/// 結果をPageLayoutOverrideとして明示的に固定する」形に一般化したもの。
///
/// アルゴリズムの性質上、あるページが隣のページと組むかどうかは、そのページ自身の画像が
/// 横長かどうかだけで決まる(shouldPairWithNextPageと同じ判定)。パリティ計算は常に
/// 「起点(anchor)に隣接するページから、起点より遠いページへ向かって」伝播する
/// (ユーザー期待の挙動: 起点から前方・後方へそれぞれペアを広げていく)。そのため
/// 「起点より前のページ全体」を再計算する場合は、本の先頭から前方へシミュレーションする
/// のではなく、起点の直前のページから本の先頭へ向かって逆順にシミュレーションし
/// (pairUp参照)、端数が出る場合は起点から最も離れた位置(=本の先頭側)に
/// 単独ページとして押し出す。「起点より後のページ全体」は、逆に起点の直後のページから
/// 本の末尾へ向かって前方にシミュレーションする。
nonisolated enum LayoutAutoCalculator {
    /// 現在表示されている組み合わせ(自動レイアウトの起点、3.1節)。
    /// 単ページ表示中、または見開き表示中でも実際には相手が見つからず1枚だけ表示されている
    /// 場合は1件、見開きで2ページとも表示されている場合は2件(読み順)。
    struct Anchor {
        var pageKeys: [String]
    }

    /// 再計算を行う。
    ///
    /// - orderedPageKeys: 本全体の、除外ページ(2.2節「除外」)を取り除いた後の、実際に読書
    ///   フローで使われる順序(2.3節のページ順補正を適用済みであること)。除外ページは
    ///   この配列に含めないこと(パリティ計算から除外するため。含めてしまうと巻き込まれて
    ///   単一/見開きの状態を書き込まれてしまう)。
    /// - anchor: 起点。wholeBookの場合、この起点自体の状態も明示的に結果に含める
    ///   (「今表示している組み合わせをそのまま基準にする」という3.1節の意図を反映する)。
    ///   beforeThisPage/afterThisPageの場合、起点自体は対象外(「このページより前/後」なので)。
    /// - scope: 伝播範囲。thisPageOnlyはこの関数を使わず呼び出し側で1ページ分を直接書き込む
    ///   運用のため、ここに渡された場合は空の結果を返す。
    /// - isWideImage: pageKeyに対応する画像が、見開き表示中でも単ページ扱いにすべき横長画像かどうか。
    ///   画像の読み込みは呼び出し側の責務とする(この関数自体は同期的な計算のみを行う)。
    /// - isRightToLeft: この本の読み方向(右開き=true、左開き=false)。ページの組を「見開き左/
    ///   見開き右」のどちらに割り当てるかを決める(下のspreadStatesのコメント参照)。
    ///
    /// - Returns: 書き込むべき[pageKey: PageLayoutState]。除外ページの状態を変更することは無い
    ///   (除外の設定・解除は別の操作(3.2節「除外(非表示)に設定する」)で行う)。
    static func recalculate(
        orderedPageKeys: [String],
        anchor: Anchor,
        scope: LayoutPropagationScope,
        isWideImage: (String) -> Bool,
        isRightToLeft: Bool
    ) -> [String: PageLayoutState] {
        guard let firstAnchorKey = anchor.pageKeys.first,
              let anchorStartIndex = orderedPageKeys.firstIndex(of: firstAnchorKey) else {
            return [:]
        }
        let anchorEndIndex = anchorStartIndex + anchor.pageKeys.count // exclusive

        // どちらの向きも、起点に隣接するページから起点より遠いページへ向かってペアを広げていく(ファイル冒頭のコメント参照)。
        let states = spreadStates(isRightToLeft: isRightToLeft)
        func before() -> [String: PageLayoutState] {
            pairUp(orderedPageKeys[..<anchorStartIndex].reversed(), nearer: states.later, farther: states.earlier, isWideImage)
        }
        func after() -> [String: PageLayoutState] {
            pairUp(Array(orderedPageKeys.dropFirst(anchorEndIndex)), nearer: states.earlier, farther: states.later, isWideImage)
        }

        switch scope {
        case .thisPageOnly:
            return [:]
        case .beforeThisPage:
            return before()
        case .afterThisPage:
            return after()
        case .wholeBook:
            var result = anchor.pinStates(explicitState: .single, isRightToLeft: isRightToLeft)
            result.merge(before()) { _, new in new }
            result.merge(after()) { _, new in new }
            return result
        }
    }

    /// 1ページ(`pageKey`)の状態を`state`にする操作(3.2節・3.3節)で書き込む状態。ビューアと「ブックマーク・レイアウトの編集」が使う。
    ///
    /// - orderedPageKeys: recalculateと同じ(除外ページを含めない。`state`が除外なら`pageKey`自身も)。
    /// - 「このページだけ」は、ユーザーが直接操作したページ自身の行だけを書き換える。以前は見開き左/右の相方ページへも
    ///   書き込んでいたが、「ページ2を見開き左に設定すると、指示していないページ3まで見開き右に変わる」というユーザー報告により、
    ///   相方ページへは触れない仕様に変更した。見開き左/右は、相方ページに明示的な設定が無くても表示時に自動でペアと判定される
    ///   (ViewerViewModel.shouldPairWithNextPage/layoutHint参照: 隣接する2ページのどちらか一方でも明示指定があれば、もう一方が
    ///   center/left(またはcenter/right)相当でない限りペア表示になる)ため、相方ページの行を書き換える必要は無い。
    /// - 起点の状態(`Anchor.pinStates`)は計算結果を**上書きする**。経緯(ユーザー報告): 本の先頭ページを「見開き左」に設定しても、
    ///   実際には「単一ページ」に置き換わってしまう不具合があった。先頭ページは相方(1つ前のページ)が存在しないためAnchorが
    ///   1件だけになり、recalculateは「本全体」の起点を単ページとして固定する(ユーザーが直接指定したstateそのものは知らない)ため。
    ///   ユーザーが直接指定したstateが常に勝つようにする。
    static func states(
        setting pageKey: String, to state: PageLayoutState, in orderedPageKeys: [String], scope: LayoutPropagationScope,
        isWideImage: (String) -> Bool, isRightToLeft: Bool
    ) -> [String: PageLayoutState] {
        guard scope != .thisPageOnly else { return [pageKey: state] }
        let anchor = Anchor(setting: pageKey, to: state, in: orderedPageKeys, isRightToLeft: isRightToLeft)
        return recalculate(
            orderedPageKeys: orderedPageKeys, anchor: anchor, scope: scope, isWideImage: isWideImage, isRightToLeft: isRightToLeft
        ).merging(anchor.pinStates(explicitState: state, isRightToLeft: isRightToLeft)) { _, pinned in pinned }
    }

    /// 見開きの2ページの状態(読み順で先に読むページ・後に読むページ)。
    ///
    /// 経緯: 以前は読み方向に関わらず常に先→見開き左、後→見開き右と固定で割り当てていた。実際の画面表示
    /// (ViewerView.orderedCurrentImages)は読み方向に応じてファイル順を反転させて並べるため、右開き(RTL)の本では
    /// 「最初に読むページ」が画面の右側に表示され、画面の右に表示されているページの設定が「見開き左」になるという食い違いが
    /// 生じていた(ユーザー報告)。「見開き右/見開き左」のラベルが常に実際の画面上の右/左と一致するようにする。
    fileprivate static func spreadStates(isRightToLeft: Bool) -> (earlier: PageLayoutState, later: PageLayoutState) {
        isRightToLeft ? (.spreadRight, .spreadLeft) : (.spreadLeft, .spreadRight)
    }

    /// 起点に近い順に並べた`keys`を、ヒューリスティックで端から2枚ずつ組む。
    ///
    /// - その画像が横長(isWideImage)なら単一ページとして確定し、1つだけ進む。
    /// - そうでなく、次のページがあり、それも横長でなければ、その2ページをペア(起点に近い側`nearer`・遠い側`farther`)として
    ///   確定し、2つ進む。
    /// - そうでなければ(相手が見つからない、または相手が横長画像である)単一ページとして確定し、1つだけ進む(3.1節「端数が出た
    ///   場合のフォールバック」。相手が横長の場合、その相手自身は次の番で改めて評価され、単独で単一ページとして確定する)。
    ///
    /// 横長画像は常に単独ページとして扱う(見開きの相手にしない)という制約は、ペア候補となる「次のページ」が横長の場合にも及ぶ。
    /// 以前は自分自身の横長判定しか行っておらず、縦長ページの直後に横長ページが来ると、その横長ページを見開き右として無理やり
    /// ペアにしてしまう不具合があった(ユーザー報告の決定表: 「1ページ後(A+1)が横長の場合、(A)は単一ページ・レイアウトなし・
    /// 除外の3つしか選べない」=横長ページを相手にした見開きは常に不成立であるべき)。
    ///
    /// 「起点より前」は起点の直前のページから本の先頭へ向かう並びで渡すので、端数の単独ページは起点から最も離れた位置に出る。
    /// 以前は本の先頭から前方へ辻褄を合わせていたため、端数が起点のすぐ隣に生まれてしまっていた(例: 起点を9ページ目に設定して
    /// 自動レイアウトを実行すると、8ページ目ではなくその手前の7ページ目が意図せず単独ページになる。ユーザー報告)。
    private static func pairUp(
        _ keys: [String], nearer: PageLayoutState, farther: PageLayoutState, _ isWideImage: (String) -> Bool
    ) -> [String: PageLayoutState] {
        var result: [String: PageLayoutState] = [:]
        var cursor = 0
        while cursor < keys.count {
            let key = keys[cursor]
            if cursor + 1 < keys.count, !isWideImage(key), !isWideImage(keys[cursor + 1]) {
                result[key] = nearer
                result[keys[cursor + 1]] = farther
                cursor += 2
            } else {
                result[key] = .single
                cursor += 1
            }
        }
        return result
    }
}

nonisolated extension LayoutAutoCalculator.Anchor {
    /// `pageKey`を`state`にするときの起点。
    ///
    /// 「見開き右」「見開き左」は実際の画面上の右/左と常に一致させる(LayoutAutoCalculator.spreadStatesのコメント参照)ため、
    /// どちらのページと組むか(前のページ/次のページ)の判定も読み方向で入れ替える。
    /// - 右開き: 「見開き右」は最初に読むページ=次のページと組む(自身が見開きの起点)。「見開き左」は2番目に読むページ=直前の
    ///   ページと組む。
    /// - 左開き: 「見開き右」は直前のページと組む。「見開き左」は次のページと組む。
    fileprivate init(setting pageKey: String, to state: PageLayoutState, in orderedPageKeys: [String], isRightToLeft: Bool) {
        pageKeys = [pageKey]
        guard state == .spreadRight || state == .spreadLeft, let index = orderedPageKeys.firstIndex(of: pageKey) else { return }
        if state == LayoutAutoCalculator.spreadStates(isRightToLeft: isRightToLeft).earlier {
            if index + 1 < orderedPageKeys.count { pageKeys.append(orderedPageKeys[index + 1]) }
        } else if index > 0 {
            pageKeys.insert(orderedPageKeys[index - 1], at: 0)
        }
    }

    /// 起点に固定する状態。2 ページの組なら読み方向に応じた見開きの左右、1 ページなら利用者が直接指定した状態にする。
    ///
    /// 辞書リテラルにしない: 2 ページが同じキー(入れ子の `a.zip` と `a.zip/` フォルダが同居する書庫などで sortKey が重なった本)だと
    /// 実行時トラップ(duplicate keys)になり、「先頭を見開き」の自動配置では本を開いた瞬間に落ちた(2026-10-25 のハング・クラッシュの
    /// 監査 #2)。1 件ずつ入れる。
    fileprivate func pinStates(explicitState: PageLayoutState, isRightToLeft: Bool) -> [String: PageLayoutState] {
        guard pageKeys.count >= 2 else { return pageKeys.first.map { [$0: explicitState] } ?? [:] }
        let spread = LayoutAutoCalculator.spreadStates(isRightToLeft: isRightToLeft)
        var states = [pageKeys[0]: spread.earlier]
        states[pageKeys[1]] = spread.later
        return states
    }
}
