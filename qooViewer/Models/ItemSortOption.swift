import SwiftUI

/// 「名前」「タイトル」「追加日時」「更新日時」などの基準で、それぞれ昇順・降順に並べ替えるための汎用的な列挙。
/// ライブラリ・コレクション(ホーム、サイドパネル)とブックマークの編集ウインドウで共通して使う
/// (2026-10-24 までの名前は FavoritesSortOption。最初に使ったお気に入り機能を削除したときに改名した。
/// 保存している値は rawValue なので、改名で変わらない)。
///
/// - ブックマークの編集ウインドウ(「すべての本を横断したブックマーク編集」への変更に伴い、
///   以前あった専用のBookmarkSortOption(ページ番号ソートを含む6種)を廃止し、こちらを
///   そのまま流用することにした。BookmarkSortOption.swiftはその後しばらく空ファイルとして
///   残っていたが、2026-09に削除済み)。
///
/// **「タイトル」だけは、どの画面にも出す基準ではない**(ユーザー要望 2026-09-10)。書誌の
/// タイトルを持つのは本だけで、コレクション・ブックマークには名前しか無いためである。
/// 出すのはコレクションの中(CollectionDetailView)だけで、それ以外の並べ替えメニューは
/// `Field.withoutTitle`を渡して候補から外す ―― 選んでも何も起きない選択肢を並べないため
/// (CollectionCoverCaptionStyleを別に立てたときと同じ判断)。
///
/// - 追加日時: CollectionItem / BookCollection の追加・作成日時、またはBookmark.createdAt(追加した日時)。
/// - 更新日時: 各モデルの updatedAt(Bookmark ならリネームされた日時)。詳細は各モデルのupdatedAtのコメント、
///   およびCollectionStore/BookmarkStoreの各メソッド参照。
nonisolated enum ItemSortOption: String, CaseIterable, Identifiable, Codable, Hashable {
    case nameAscending
    case nameDescending
    case titleAscending
    case titleDescending
    case dateAddedAscending
    case dateAddedDescending
    case dateUpdatedAscending
    case dateUpdatedDescending
    /// 本のファイル/フォルダの作成日・変更日(Finderの「作成日」「変更日」と同じ値)。
    /// **本を並べる画面だけに出す**(ユーザー要望 2026-09-13。「タイトル」と同じ扱い ――
    /// ファイルシステム上の日付を持つのは本だけ。ブックマーク・コレクションの
    /// 並べ替えでは名前として扱う)。
    case dateCreatedAscending
    case dateCreatedDescending
    case dateModifiedAscending
    case dateModifiedDescending

    var id: String { rawValue }

    /// 並べ替えの基準そのもの(昇順・降順を含まない3種類)。
    ///
    /// 6つのcaseは「基準3種類 × 昇順/降順」の組み合わせでしかないため、その2つの軸を別々の
    /// メニューとして選ばせる画面(ブックマーク・レイアウトの編集ウインドウの左ペイン。
    /// ユーザー要望)のために、分解して読み書きできるようにしてある。保存される値・並べ替えの実装は従来どおりItemSortOptionのまま
    /// (メニューバー等に残っている6項目を平らに並べる見せ方とも、同じ設定値を共有できる)。
    enum Field: String, CaseIterable, Identifiable, Hashable {
        case name
        /// 書誌メタデータのタイトル(登録済みならDBの値、未登録ならファイル名からの推測値。
        /// BookTitleResolver参照)。**本を並べる画面だけに出す**(型コメント参照)。
        case title
        case dateAdded
        case dateUpdated
        /// 本のファイル/フォルダの作成日(Finderの「作成日」)。本を並べる画面だけに出す。
        case dateCreated
        /// 本のファイル/フォルダの変更日(Finderの「変更日」)。本を並べる画面だけに出す。
        case dateModified

        var id: String { rawValue }

        /// タイトルを持たないもの(ブックマーク・コレクションそのもの)を並べる
        /// メニューに出す基準。`allCases`をそのまま渡すと「タイトル」まで並んでしまう。
        static let withoutTitle: [Field] = [.name, .dateAdded, .dateUpdated]

        var titleKey: LocalizedStringKey {
            switch self {
            case .name: return "Name"
            case .title: return "Title"
            case .dateAdded: return "Date Added"
            case .dateUpdated: return "Date Updated"
            case .dateCreated: return "Date Created"
            case .dateModified: return "Date Modified"
            }
        }

        var systemImage: String {
            switch self {
            case .name: return "textformat"
            case .title: return "text.book.closed"
            case .dateAdded: return "calendar"
            case .dateUpdated: return "clock.arrow.circlepath"
            case .dateCreated: return "calendar.badge.plus"
            case .dateModified: return "pencil.and.list.clipboard"
            }
        }
    }

    var field: Field {
        switch self {
        case .nameAscending, .nameDescending: return .name
        case .titleAscending, .titleDescending: return .title
        case .dateAddedAscending, .dateAddedDescending: return .dateAdded
        case .dateUpdatedAscending, .dateUpdatedDescending: return .dateUpdated
        case .dateCreatedAscending, .dateCreatedDescending: return .dateCreated
        case .dateModifiedAscending, .dateModifiedDescending: return .dateModified
        }
    }

    var isAscending: Bool {
        switch self {
        case .nameAscending, .titleAscending, .dateAddedAscending, .dateUpdatedAscending,
             .dateCreatedAscending, .dateModifiedAscending:
            return true
        case .nameDescending, .titleDescending, .dateAddedDescending, .dateUpdatedDescending,
             .dateCreatedDescending, .dateModifiedDescending:
            return false
        }
    }

    init(field: Field, ascending: Bool) {
        switch field {
        case .name: self = ascending ? .nameAscending : .nameDescending
        case .title: self = ascending ? .titleAscending : .titleDescending
        case .dateAdded: self = ascending ? .dateAddedAscending : .dateAddedDescending
        case .dateUpdated: self = ascending ? .dateUpdatedAscending : .dateUpdatedDescending
        case .dateCreated: self = ascending ? .dateCreatedAscending : .dateCreatedDescending
        case .dateModified: self = ascending ? .dateModifiedAscending : .dateModifiedDescending
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .nameAscending: return "Name (A–Z)"
        case .nameDescending: return "Name (Z–A)"
        case .titleAscending: return "Title (A–Z)"
        case .titleDescending: return "Title (Z–A)"
        case .dateAddedAscending: return "Date Added (Oldest First)"
        case .dateAddedDescending: return "Date Added (Newest First)"
        case .dateUpdatedAscending: return "Date Updated (Oldest First)"
        case .dateUpdatedDescending: return "Date Updated (Newest First)"
        case .dateCreatedAscending: return "Date Created (Oldest First)"
        case .dateCreatedDescending: return "Date Created (Newest First)"
        case .dateModifiedAscending: return "Date Modified (Oldest First)"
        case .dateModifiedDescending: return "Date Modified (Newest First)"
        }
    }

    /// ソートメニューに添えるアイコン。
    var systemImage: String {
        switch self {
        case .nameAscending, .nameDescending: return "textformat"
        case .titleAscending, .titleDescending: return "text.book.closed"
        case .dateAddedAscending, .dateAddedDescending: return "calendar"
        case .dateUpdatedAscending, .dateUpdatedDescending: return "clock.arrow.circlepath"
        case .dateCreatedAscending, .dateCreatedDescending: return "calendar.badge.plus"
        case .dateModifiedAscending, .dateModifiedDescending: return "pencil.and.list.clipboard"
        }
    }
}

/// `ItemSortOption.sortedItems` に渡す、1 項目ぶんの並べ替えの値(比べるたびに引き直さないよう、1 項目 1 回だけ取り出す)。
nonisolated struct ItemSortKeys {
    var name: String
    /// 追加日時(本ならコレクションに入れた日時、ブックマークなら作った日時)。
    var added: Date
    /// 更新日時(更新日時を持たないものは追加日時を渡す)。
    var updated: Date
    /// 名前も日時も同じ項目の順を決める最後の決め手(行の識別子)。
    var id: String
}

nonisolated extension ItemSortOption {
    /// 並べ替えの本体(2026-12-18 に 5 か所の写しをここへまとめた。コレクションの本のタイトル・作成日・変更日にだけ「決め手を最後まで
    /// 用意する」直しがあり、名前・追加日時・更新日時と、コレクション・ブックマークの並べ替えには無かった)。
    ///
    /// **`sorted(by:)` は安定ではない**ので、同じ値の項目は名前、名前も同じなら識別子で決める ―― 決め手が尽きると、同じ並びを描き直す
    /// たびに順番が入れ替わりうる。
    /// - 名前・タイトル: 同じなら名前(向きは並べ替えの向き)、それも同じなら識別子。
    /// - 日時: 同じなら名前の昇順、それも同じなら識別子(日付の分からない本どうしも同じ)。
    ///
    /// タイトル・作成日・変更日は本だけの基準(型コメント)。`bookTitle`・`fileDates` を渡さない所(コレクション・ブックマーク)では、
    /// 保存してある値が何かの拍子に回ってきても並びが崩れないよう、名前として扱う。
    ///
    /// - Parameters:
    ///   - bookTitle: 書誌のタイトル。並べ替えが「タイトル」のときだけ 1 項目 1 回呼ぶ(求めるのが重いので ―― BookTitleResolver の型コメント)。
    ///   - fileDates: 本のファイル・フォルダの日付。nil を返した本(実体が見つからない・まだ読めていない)は、昇順・降順のどちらでも
    ///     末尾へまとめる(先頭に来ると、淡く描かれた本が並んで目的の本が押し出される。ユーザー要望 2026-09-13)。
    func sortedItems<T>(
        _ items: [T], keys: (T) -> ItemSortKeys,
        bookTitle: ((T) -> String)? = nil, fileDates: ((T) -> BookFileDates?)? = nil
    ) -> [T] {
        let wantsTitles = field == .title, wantsDates = field == .dateCreated || field == .dateModified
        return order(
            keys: items.map(keys), titles: wantsTitles ? bookTitle.map { items.map($0) } : nil,
            dates: wantsDates ? fileDates.map { items.map($0) } : nil
        ).map { items[$0] }
    }

    /// 並べた順の番号。項目の型を受け取らない(受け取ると、並べる項目の型と基準の組の数だけ並べ替えの複製ができる ――
    /// 2026-12-20 の実測で 28KB)。
    private func order(keys: [ItemSortKeys], titles: [String]?, dates: [BookFileDates?]?) -> [Int] {
        let ascending = isAscending
        let wanted: ComparisonResult = ascending ? .orderedAscending : .orderedDescending
        func byName(_ l: Int, _ r: Int, _ order: ComparisonResult) -> Bool {
            let compared = keys[l].name.localizedStandardCompare(keys[r].name)
            return compared == .orderedSame ? keys[l].id < keys[r].id : compared == order
        }
        let values: [Date?]
        switch field {
        case .title where titles != nil:
            let titles = titles!
            return keys.indices.sorted { l, r in
                let compared = titles[l].localizedStandardCompare(titles[r])
                return compared == .orderedSame ? byName(l, r, wanted) : compared == wanted
            }
        case .dateCreated where dates != nil: values = dates!.map { $0?.created }
        case .dateModified where dates != nil: values = dates!.map { $0?.modified }
        case .dateAdded: values = keys.map(\.added)
        case .dateUpdated: values = keys.map(\.updated)
        case .name, .title, .dateCreated, .dateModified: return keys.indices.sorted { byName($0, $1, wanted) }
        }
        return keys.indices.sorted { l, r in
            switch (values[l], values[r]) {
            case let (left?, right?) where left != right: ascending ? left < right : left > right
            case (.some, nil): true
            case (nil, .some): false
            default: byName(l, r, .orderedAscending)
            }
        }
    }
}
