/// 右クリックの相手(2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B10)。ホームのコレクションの一覧・
/// コレクションの中身・スマートライブラリが同じ規則をそれぞれ写していたものをまとめた。
///
/// **選んである項目を右クリックしたなら、選んだぶん全部。選択の外を右クリックしたなら、その1つだけ**(選択は変えない)。こうしておくと、
/// ゴミ箱で消せるものと右クリックで消せるものが食い違わない ―― 以前は右クリックの「削除」だけが常に1つきりで、3つ選んだ状態から
/// 右クリックしても1つしか消えなかった。
enum ContextMenuTargets {
    /// 右クリックした `clicked` の相手。
    static func targets<Item>(
        clicked: Item, selectionCount: Int, isSelected: (Item) -> Bool, selected: () -> [Item]
    ) -> [Item] {
        guard selectionCount > 1, isSelected(clicked) else { return [clicked] }
        return selected()
    }

    /// 項目 `id` が右クリックの相手か(枠を描く)。右クリックした項目(`highlighted`)が選択の中なら、選んだ項目の全部。
    static func isTarget(_ id: String, highlighted: String?, selectionCount: Int, isSelected: (String) -> Bool) -> Bool {
        guard let highlighted else { return false }
        if highlighted == id { return true }
        return selectionCount > 1 && isSelected(id) && isSelected(highlighted)
    }
}
