import Foundation
import SwiftData

/// 本の特定のページに付けるブックマーク。SwiftDataで永続化する。
/// bookID には MangaBook.id (フォルダ/アーカイブファイルのパス) を使う。
/// 以前はidに`@Attribute(.unique)`の一意制約を付けていたが、外した。PageLayoutOverride.
/// compositeKey/BookLayoutSettings.bookIDと同じ理由(詳細はそちらのコメント参照): 同じ
/// ModelContextに対して短時間に複数回、一意制約を持つ同じエンティティ型の行をinsert()+save()
/// すると、既存の無関係な行が消えることがあるというSwiftData側の不具合が疑われるため。
/// 実際に、ページを連続でブックマークする(ViewerViewModel.addBookmark)、JSONインポートで
/// 複数件のブックマークを1件ずつ取り込む(LibraryImportExportService.applyBookmarks →
/// BookmarkStore.addBookmark)など、同じModelContextへ短時間に複数回insert()+save()する経路が
/// 実在する。idはinit時に毎回`UUID()`で新規生成するだけで、アプリ側が既存行と照合して再利用する
/// ことは無いため、一意性を保証するためにSwiftData側の一意制約に頼る必要は元々無い。
@Model
final class Bookmark {
    var id: UUID
    var bookID: String
    /// このブックマークが指すページの位置(実際の読書順の配列のインデックス)。
    ///
    /// **権威は下のpageKeyの方**で、こちらは表示・並べ替え・ジャンプに使う導出値。本を開くたびに
    /// pageKeyから振り直される(BookmarkStore.resolveKeys参照)。並び順の設定やユーザーの
    /// 並べ替えで本の並びが変わっても、ブックマークが同じ画像を指し続けるようにするため。
    var pageIndex: Int
    /// このブックマークが指すページの鍵(PageRef.sortKey。ファイル名/アーカイブ内エントリパス)。
    ///
    /// nilは「1.36以前に作られた、番号しか持たない行」を意味する。**その番号は必ず
    /// 従来順(`.numeric`)の並びで記録されている**ため、鍵へ変換するときは必ずその並びを使う
    /// (今の並びで引くと、別のページの鍵を焼き込んでしまい復元できなくなる)。
    /// 変換はBookmarkStore.resolveKeysが一手に引き受ける。
    var pageKey: String?
    var name: String
    var createdAt: Date
    // 世代 9 で手がかりの列 `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID` を外した(2026-12-06) ―― 本の手がかりは
    // 同定の記録 `FileRecord` がパスごとに持つ。以前の版の値は `StoreHintMigration` が記録へ写してから消した。

    /// 最後に更新された日時。並び替え基準「更新順」に使う(ItemSortOption/BookmarkStore参照)。
    /// ブックマークにはフォルダ移動の概念が無く、後から変えられる唯一の値が
    /// 名前(リネーム)であるため、リネームしたときにのみ更新する(登録時点ではcreatedAtと同じ値。
    /// BookmarkStore.rename(_:to:)参照)。
    ///
    /// `= Date()`という宣言時のデフォルト値は、この属性を後から追加したことによる
    /// ライトウェイトマイグレーション(SwiftDataが自動で行うスキーマ移行)のために必須。
    /// これが無いと、この属性が存在しなかった以前のバージョンで保存済みのデータを開こうとした際に
    /// 「Validation error missing attribute values on mandatory destination attribute」という
    /// エラーで起動できなくなる(当時のお気に入りのモデルの updatedAt で実際に踏んだ不具合と同じ原因。
    /// QooViewerApp.modelContainerのコメント参照)。
    var updatedAt: Date = Date()

    /// EPUBの目次(nav.xhtml)、またはPDFのアウトライン(しおり)から自動的に取り込んだ
    /// ブックマークかどうか(ViewerViewModel.autoImportEpubTableOfContentsAsBookmarksIfNeeded/
    /// autoImportPDFOutlineAsBookmarksIfNeeded参照)。
    ///
    /// 名前はEPUB対応時の名残でisEpubDerivedのままだが、PDFのアウトライン由来のブックマークにも
    /// 同じ意味で使う(SwiftDataの永続化属性のため、意味を広げた後付けのリネームは既存ユーザーの
    /// 保存済みデータで「編集ウインドウから隠されていたはずのEPUB取り込みブックマークが
    /// 更新後に急に表示される」という見た目の後退を招く。詳細はCLAUDE.mdのSwiftData関連の
    /// 注意点、およびBookLayoutSettings.hasEpubLayoutLockの同種のコメント参照)。
    ///
    /// ユーザー報告: 自動的に取り込んだブックマークは画像ビューアのブックマーク一覧としては
    /// 見えてよいが、「ブックマーク・レイアウトの編集」ウインドウ(BookmarkStore.reload()/
    /// bookmarks(forBookID:)経由)には表示されるべきではない(このウインドウは、ユーザーが
    /// 明示的に作成したブックマークだけを一覧・編集する場という期待)。この属性で両者を区別し、
    /// BookmarkStore側のクエリだけこの属性がtrueの行を除外する(ViewerViewModel.
    /// reloadBookmarksは画像ビューア自身の一覧のため、従来通りtrue/false問わず全件を含める)。
    ///
    /// `= false`という宣言時のデフォルト値は、この属性を後から追加したことによる
    /// ライトウェイトマイグレーションのために必須(updatedAt/BookReadingState.
    /// scalingModeRawと同じ理由。既存の保存済みデータはすべてユーザー作成のブックマークで
    /// あり、falseとして扱って問題ない)。
    var isEpubDerived: Bool = false

    init(bookID: String, pageIndex: Int, pageKey: String? = nil, name: String, isEpubDerived: Bool = false) {
        self.id = UUID()
        self.bookID = bookID
        self.pageIndex = pageIndex
        self.pageKey = pageKey
        self.name = name
        self.isEpubDerived = isEpubDerived
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }
}

/// ブックマークの追加・削除・リネームが、この変更を直接行った側(ViewerViewModelまたは
/// BookmarkStore)以外にも通知されるようにするための共通の通知名。
///
/// ブックマークは「今開いている本の中の一覧」(ViewerViewModel.bookmarks)と「すべての本を
/// 横断した一覧」(BookmarkStore、「ブックマークの編集」ウインドウ)の2箇所から同時に同じ
/// SwiftDataのBookmarkを参照しうる(例: ある本を開いたまま、独立ウインドウの「ブックマークの
/// 編集」でその本のブックマークを削除する)。どちらも内部にキャッシュした配列
/// (ViewerViewModel.bookmarks/BookmarkStoreが公開する一覧)を都度re-fetchして持っているため、
/// 一方が変更した内容がもう一方に自動的には伝わらない。この通知を変更後に毎回投げ、
/// 双方がobserveして自分のキャッシュを読み直すことで、開いているウインドウがいくつあっても
/// 表示が食い違わないようにする。
///
/// userInfoの"bookID"(String)には、変更があった本のbookIDを入れる
/// (ViewerViewModel側が「自分の本に関係する変更か」を判定するために使う。BookmarkStore側は
/// 横断的に全件を扱うため、bookIDに関わらず常に読み直す)。
extension Notification.Name {
    static let bookmarksDidChange = Notification.Name("qooViewer.bookmarksDidChange")
}

/// ブックマークの値(2026-12-08、保存データの読み書きの共通化の段 5b ―― 仕様 M1d)。窓口(`BookmarkStore`)が返す・受け取るのはこの値と id だけで、
/// `@Model` の `Bookmark` は窓口の外へ出さない。値は写しなので、新しい値は `.bookmarksDidChange` を受けて窓口から取り直す(仕様 R14)。
///
/// 以前の取り消しの控え `Bookmark.Snapshot`(2026-09-27、監査 34。`BookmarkStore.deleteRecording`)をそのまま値の型にした。id・日付まで写すので、
/// 書き戻した行は元の行と見分けが付かない(id を鍵に引く所 ―― `resolveKeys` やサイドパネルの一覧 ―― も元どおりに働く)。本の手がかり(セキュリティ
/// スコープ付きのブックマーク・識別子)は行に無い(同定の記録がパスごとに持つ。世代 9)。
///
/// **比べるのは全部の欄**(`Equatable`)。ビューアの一覧(`ViewerViewModel.bookmarks`)の変化で、サイドパネル・メニューの一覧が描き直される
/// (`ViewerView` の `.onChange` → `AppState.updateCurrentBookmarks`)ので、id だけで比べると改名に付いてこなくなる。以前は SwiftData の行を
/// 画面が直に持ち、改名は行の観測で描き直されていた。
nonisolated struct BookmarkValue: Equatable, Hashable, Identifiable, Sendable {
    let id: UUID
    let bookID: String
    let pageIndex: Int
    let pageKey: String?
    let name: String
    let createdAt: Date
    let updatedAt: Date
    let isEpubDerived: Bool

    init(id: UUID = UUID(), bookID: String, pageIndex: Int, pageKey: String? = nil, name: String,
         createdAt: Date = Date(), updatedAt: Date? = nil, isEpubDerived: Bool = false) {
        self.id = id
        self.bookID = bookID
        self.pageIndex = pageIndex
        self.pageKey = pageKey
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.isEpubDerived = isEpubDerived
    }

    /// 本が付け替えられた後の控え(bookID と、フォルダの本ならページの鍵も。`PageKeyRelocation`)。2026-10-04 の監査 BE-13:
    /// 消した時点の値のまま書き戻すと、その間に改名・移動された本では古いパスに行ができた。
    func relocated(to newBookID: String) -> BookmarkValue {
        BookmarkValue(
            id: id, bookID: newBookID, pageIndex: pageIndex,
            pageKey: pageKey.map { PageKeyRelocation.relocated($0, fromBookID: bookID, toBookID: newBookID) ?? $0 },
            name: name, createdAt: createdAt, updatedAt: updatedAt, isEpubDerived: isEpubDerived
        )
    }

    /// 番号だけを替えた値(表示用の写し。シークレットウインドウ・その場限りの本で番号のずれた行と、目次から作ったどこにも入れない行 ―― 窓口へは書かない)。
    func withPageIndex(_ newIndex: Int) -> BookmarkValue {
        BookmarkValue(
            id: id, bookID: bookID, pageIndex: newIndex, pageKey: pageKey, name: name,
            createdAt: createdAt, updatedAt: updatedAt, isEpubDerived: isEpubDerived
        )
    }
}

extension Bookmark {
    /// 値から行を作る(取り消しの書き戻し。窓口の中だけ)。
    convenience init(value: BookmarkValue) {
        self.init(bookID: value.bookID, pageIndex: value.pageIndex, pageKey: value.pageKey, name: value.name,
                  isEpubDerived: value.isEpubDerived)
        id = value.id
        createdAt = value.createdAt
        updatedAt = value.updatedAt
    }

    /// 行の値(窓口が外へ渡す形)。
    var value: BookmarkValue {
        BookmarkValue(
            id: id, bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: name,
            createdAt: createdAt, updatedAt: updatedAt, isEpubDerived: isEpubDerived
        )
    }
}
