import Foundation
import SwiftData

/// ライブラリ(BookLibrary)の中に並ぶ「コレクション」。本(CollectionItem)を束ねた1つの棚で、
/// ウェルカム画面ではカバー画像3×2のタイルとして描かれる(改善要望5)。
///
/// `@Attribute(.unique)`を付けない理由はBookLibraryと同じ。同じライブラリ内での名前の重複は
/// CollectionStore.hasCollectionNamed(_:in:excluding:)がアプリ側で防ぐ(別のライブラリなら
/// 同名でよい)。
@Model
final class BookCollection {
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
    /// 代償として、フォルダを移動・リネームすると自動登録は静かに止まる。設定の面には
    /// 常にパスが出ているので、選び直せば直る。
    ///
    /// **属性の後追加なのでOptional**(SwiftDataの軽量マイグレーション。既存の行はnil =
    /// 自動登録なしで入る)。
    var autoFolderPath: String?

    /// 自動登録フォルダと**同期する**か(2026-12-05、利用者の決定)。既定は false = 今までどおり足すだけ(自動登録)。
    ///
    /// true にすると、コレクションの中身がそのフォルダの直下の本と一致し続ける(フォルダから無くなった本は外れ、フォルダが
    /// 無くなればコレクションも削除される。CollectionAutoFolderScanner の型コメント「同期」)。足すだけと同期は違う動きなので、
    /// **コレクションごとに利用者が選ぶ**(同じ日に一度、自動登録を同期へ置き換えたが、選べる形に改めた)。既定を足すだけに
    /// してあるので、設定を変えない限り、今までのコレクションの動きは変わらない。
    ///
    /// **属性の後追加なので宣言時のデフォルト値が要る**(SwiftDataの軽量マイグレーション。既存の行はすべて false で入る)。
    var autoFolderSyncs: Bool = false

    /// 同期を ON にしてから、**一覧を読めたことのある**自動登録フォルダのパスと、そのときのボリュームの同定
    /// (`MountTable.volumeIdentifier`)。nil = まだ一度も読めていない。
    ///
    /// 同期がコレクションを削除してよいのは、ここに覚えたフォルダが、同じボリュームの上で無くなったときだけ
    /// (CollectionAutoFolderScanner の型コメント「同期」): 実在しないフォルダのまま同期を ON にした・ボリュームが外れて空の
    /// マウント先が残っただけ、でコレクションを消さない。**フォルダの指定・同期の ON/OFF を変えたら消す**
    /// (`CollectionStore.setAutoFolder` / `setAutoFolderSyncs`。最初は UserDefaults に置いていたが、設定を変えても走査が
    /// 回らない経路で古い記録が残り、同じパスを指定し直したときに効いてしまった ―― 3 回目のコードレビュー。行に置けば、
    /// 設定を変える所とコレクションの削除で必ず消える)。保存データ JSON には入れない(その Mac での観測の記録)。
    ///
    /// **属性の後追加なのでOptional**(SwiftDataの軽量マイグレーション)。
    var autoFolderConfirmedPath: String?
    var autoFolderConfirmedVolume: String?

    /// フォルダと同期しているか(自動登録フォルダがあり、同期が ON)。同期しているコレクションの中身はそのフォルダの直下の本と
    /// 一致し続けるので、**手での本の追加・削除は受けない** ―― 入口はこれを見て淡色にするか、理由を知らせて断る
    /// (`CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal`)。
    var isSynced: Bool { autoFolderSyncs && autoFolderPath?.isEmpty == false }

    /// 自動登録フォルダ(nil = 自動登録なし)。
    var autoFolderURL: URL? {
        get { autoFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { autoFolderPath = newValue?.path }
    }

    init(name: String, library: BookLibrary?) {
        self.id = UUID()
        self.name = name
        self.library = library
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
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
