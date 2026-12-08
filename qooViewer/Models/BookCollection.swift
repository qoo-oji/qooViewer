import Foundation
import SwiftData

/// ライブラリ(BookLibrary)の中に並ぶ「コレクション」。本(CollectionItem)を束ねた1つの棚で、
/// ウェルカム画面ではカバー画像3×2のタイルとして描かれる(改善要望5)。
///
/// `@Attribute(.unique)`を付けない理由はBookLibraryと同じ。同じライブラリ内での名前の重複は
/// CollectionStore.hasCollectionNamed(_:in:excluding:)がアプリ側で防ぐ(別のライブラリなら
/// 同名でよい)。
@Model
final class BookCollection: BookCollectionFields {
    var id: UUID
    var name: String
    var createdAt: Date
    /// 最後に中身が変わった日時。本の追加・削除・コレクションのリネームで更新する
    /// (並び替え基準「更新順」用。当時のお気に入りのフォルダと違い、
    /// リネームでも更新する ―― コレクションは名前そのものが棚の見出しであるため)。
    var updatedAt: Date

    /// 所属ライブラリ。ライブラリは必ず1つ以上存在する(CollectionStore.ensureDefaultLibrary)
    /// ため実質非nilだが、SwiftDataの逆リレーションはOptionalで持つ必要がある。
    var library: BookLibrary?

    /// 属するグループの id(段 5e ―― 行の関係 `library` から読む。値の型 `BookCollectionValue` は欄として持つ ―― 約束 `BookCollectionFields`)。
    var libraryID: UUID? { library?.id }

    /// このコレクションに入っている本。コレクションを削除したら中身も連鎖して削除する。
    /// **カバー画像のファイル(CollectionCoverStore)は連鎖しない**ので、削除する側が
    /// 消える前にitemのidを集めてcoverStore.remove(_:)を呼ぶこと(CollectionStore.delete参照)。
    @Relationship(deleteRule: .cascade, inverse: \CollectionItem.collection)
    var items: [CollectionItem] = []

    /// **自動登録フォルダ**(ユーザー要望 2026-09-09)。このフォルダの直下に並んだ本を、
    /// ウェルカム画面を見にきたタイミングで自動的にこのコレクションへ足す
    /// (走査はCollectionAutoFolderScanner)。nil = 自動登録なし。
    ///
    /// ■ なぜセキュリティスコープ付きブックマークではなく**パスの文字列**なのか
    /// このアプリでフォルダを列挙する権限は、すべてFolderAccessStoreが一手に持っている
    /// (許可済みフォルダのブックマークをUserDefaultsへ保存し、その配下すべてを起動中ずっと
    /// 開いたままにする。FolderAccessStore.accessedURLsByPathのコメント参照)。ここに別の
    /// ブックマークを持たせると、同じフォルダの権限を2箇所が別々に開閉することになり、
    /// 過去に漏れを出したのと同じ形になる。走査する側はFolderAccessStore.isPathCoveredで
    /// 「いま列挙してよいか」を訊き、覆われていなければ黙って見送る(設定の面が
    /// 「アクセスを許可」を出す)。
    ///
    /// フォルダを移動・リネームしたら、同定の記録の判定が見つけて共通の付け替えで付いていく(2026-12-06、計画の段 5。追えない
    /// ボリュームでは「見つかりません」になり、設定の面の「場所を指定…」で直す)。
    ///
    /// **属性の後追加なのでOptional**(SwiftDataの軽量マイグレーション。既存の行はnil =
    /// 自動登録なしで入る)。
    var autoFolderPath: String?

    /// 自動登録フォルダと**同期する**か(2026-12-05、利用者の決定)。既定は false = 今までどおり足すだけ(自動登録)。
    ///
    /// true にすると、コレクションの中身がそのフォルダの直下の本と一致し続ける(フォルダの外の本・見つからない本は、確認の一覧で
    /// 選んで外す。CollectionStore.syncReviewSweep)。足すだけと同期は違う動きなので、
    /// **コレクションごとに利用者が選ぶ**(同じ日に一度、自動登録を同期へ置き換えたが、選べる形に改めた)。既定を足すだけに
    /// してあるので、設定を変えない限り、今までのコレクションの動きは変わらない。
    ///
    /// **属性の後追加なので宣言時のデフォルト値が要る**(SwiftDataの軽量マイグレーション。既存の行はすべて false で入る)。
    var autoFolderSyncs: Bool = false

    // 世代 9 で `autoFolderVolume`(同期フォルダが載っているボリューム)を外した(2026-12-06) ―― 段 5 から、同期フォルダの在る・無い・
    // 未接続は同定の記録の共通の判定が決めている。

    // 同期しているか(`isSynced`)と自動登録フォルダ(`autoFolderURL`)は、行と値が共有する約束の拡張(下の `BookCollectionFields`)に移した
    // (2026-12-08、保存データの読み書きの共通化の段 5e-C。行はフォルダを窓口の中で `autoFolderPath` に書く)。

    init(name: String, library: BookLibrary?) {
        self.id = UUID()
        self.name = name
        self.library = library
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }
}

/// コレクションの保存する欄(行 `BookCollection` と値 `BookCollectionValue` が同じ約束に適合する ―― 2026-12-08、保存データの読み書きの共通化の
/// 段 5e-C。計算の属性を 2 か所に書かない。値の型は窓口が外へ渡す形で、行は窓口の中だけ)。隔離は既定(メイン)のまま(5c〜5e-L と同じ)。
protocol BookCollectionFields {
    var id: UUID { get }
    var name: String { get }
    var createdAt: Date { get }
    var updatedAt: Date { get }
    /// 属するグループの id(行は関係 `library` から読む)。
    var libraryID: UUID? { get }
    var autoFolderPath: String? { get }
    var autoFolderSyncs: Bool { get }
}

extension BookCollectionFields {
    /// フォルダと同期しているか(自動登録フォルダがあり、同期が ON)。同期しているコレクションの中身はそのフォルダの直下の本と
    /// 一致し続けるので、**手での本の追加・削除は受けない** ―― 入口はこれを見て淡色にするか、理由を知らせて断る
    /// (`CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal`)。
    var isSynced: Bool { autoFolderSyncs && autoFolderPath?.isEmpty == false }

    /// 自動登録フォルダ(nil = 自動登録なし)。
    var autoFolderURL: URL? { autoFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
}

/// コレクションの値(窓口が外へ渡す形 ―― 段 5e-C)。保存する欄をすべて写す(中の本は持たない ―― 窓口の口で引く)。
/// **写し**なので、書いた後は窓口から取り直す(仕様 R14)。
struct BookCollectionValue: BookCollectionFields, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let createdAt: Date
    let updatedAt: Date
    let libraryID: UUID?
    let autoFolderPath: String?
    let autoFolderSyncs: Bool
}

extension BookCollection {
    /// 行の値(窓口が外へ渡す形 ―― 段 5e-C)。
    var value: BookCollectionValue {
        BookCollectionValue(
            id: id, name: name, createdAt: createdAt, updatedAt: updatedAt, libraryID: libraryID,
            autoFolderPath: autoFolderPath, autoFolderSyncs: autoFolderSyncs
        )
    }
}

/// ライブラリ・コレクション・その中の本の変更を、変更した側以外のウインドウへも伝えるための
/// 通知名(Notification.Name.bookmarksDidChange / .layoutDataDidChangeと同じ考え方)。
///
/// userInfoの`"bookID"`(String)には、**本に関わる変更**(追加・削除・カバーの抽出結果)の
/// ときだけ、その本のbookIDを入れる。ライブラリ/コレクション自体の作成・リネーム・削除では
/// userInfoを付けない。
extension Notification.Name {
    static let collectionsDidChange = Notification.Name("qooViewer.collectionsDidChange")
    /// userInfo のこの鍵が true なら、カバーの抽出の結果(`.ready` / `.failed`)を書いただけの変更(2026-09-25)。
    /// 抽出役(CollectionCoverExtractor)は、この知らせでは待ち行列を組み直さない ―― 結果が新しい「抽出待ち」を生むことは無いのに、
    /// 以前は 1 冊終わるたびに全登録の走査(全冊の控え取り・抽出待ちの絞り込み)をやり直していた(冊数の 2 乗)。
    static let collectionsDidChangeIsCoverResultKey = "isCoverResult"
}
