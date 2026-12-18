/// 一覧に出ている行だけをまとめて選ぶ・選択解除する、と「出ている行がすべて選ばれているか」(ツールバーの「すべて選択」)。
/// 書き出し・表紙の書き出し・本ごとの保存データの削除・履歴の削除が同じ規則をそれぞれ写していたものをまとめた
/// (2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B25)。
///
/// **表示されていない行の選択には触れない。** 選択は絞り込みをまたいで積み上げられる作りなので、ここで丸ごと空にすると、別の
/// 絞り込みで付けたチェックまで巻き添えで消える。
extension Set {
    /// `shown` がすべて選ばれているか(出ている行が無ければ false)。
    func containsEvery(of shown: [Element]) -> Bool {
        !shown.isEmpty && shown.allSatisfy(contains)
    }

    /// `shown` だけを選ぶ(`isSelected`)・外す。
    mutating func setSelected(_ shown: [Element], _ isSelected: Bool) {
        if isSelected {
            formUnion(shown)
        } else {
            subtract(shown)
        }
    }
}
