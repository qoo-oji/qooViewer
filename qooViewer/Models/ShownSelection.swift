/// 一覧に出ている行だけをまとめて選ぶ・選択解除する、と「出ている行がすべて選ばれているか」(ツールバーの「すべて選択」)。
/// 書き出し・表紙の書き出し・本ごとの保存データの削除・履歴の削除が同じ規則をそれぞれ写していたものをまとめた
/// (2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B25)。
///
/// **表示されていない行の選択には触れない。** 選択は絞り込みをまたいで積み上げられる作りなので、ここで丸ごと空にすると、別の
/// 絞り込みで付けたチェックまで巻き添えで消える。
nonisolated extension Set {
    /// `shown` がすべて選ばれているか(出ている行が無ければ false)。書くと、`shown` だけを選ぶ・外す。
    subscript(containsEvery shown: [Element]) -> Bool {
        get { !shown.isEmpty && shown.allSatisfy(contains) }
        set { if newValue { formUnion(shown) } else { subtract(shown) } }
    }
}

// `$selection[contains: id]`・`$target.isPresent` のように、Binding をそのまま絞るための口。
// `Binding(get:set:)` の手書き(読む所・書く所の 2 つを写す)を置かないため。
nonisolated extension Set {
    /// `member` が選ばれているか。書くと、その 1 件だけを選ぶ・外す。
    subscript(contains member: Element) -> Bool {
        get { contains(member) }
        set { if newValue { insert(member) } else { remove(member) } }
    }
}

nonisolated extension Optional {
    /// 値があるか(シート・アラートの `isPresented`)。false を書くと値を捨て、true は何もしない。
    var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}

nonisolated extension Optional where Wrapped: Equatable {
    /// 「いま `id` か」。true を書けば `id` に、false を書けば(`id` のときだけ)nil にする。
    subscript(is id: Wrapped) -> Bool {
        get { self == id }
        set {
            if newValue { self = id } else if self == id { self = nil }
        }
    }
}
