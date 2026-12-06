import Foundation
import SwiftData

/// ウェルカム画面の上部の帯に並ぶ「ライブラリ」。コレクション(BookCollection)を束ねるだけの
/// 器で、本を直接持つことはない(改善要望5)。
///
/// 当時のお気に入りのフォルダと違い、階層は作れない(ライブラリ → コレクション → 本、の
/// 2段で固定)。ユーザーが「マンガ」「同人誌」「資料」のように大きく分けるためのもので、
/// それ以上の入れ子は棚の一覧としてかえって扱いにくい、という判断による
/// (検討メモ library-collections-study.md §2.1)。
///
/// `@Attribute(.unique)`は付けない。Bookmark/BookLayoutSettingsと同じ理由で、
/// 同じModelContextへ短時間に連続してinsert()+save()すると既存の無関係な行が消えて見える
/// 不具合を踏んでいる(詳細はBookmark.swiftのコメント参照)。idはinit時に毎回`UUID()`で
/// 新規生成するだけなので、SwiftData側の一意制約に頼る必要は元々無い。
/// 名前の重複はCollectionStore.hasLibraryNamed(_:excluding:)がアプリ側で防ぐ。
@Model
final class BookLibrary {
    var id: UUID
    /// ユーザーが付けた名前。**既定のライブラリでは読まない**(`displayName(language:)`参照)。
    var name: String
    /// 帯に並ぶ順(作成順)。手動での並べ替えは用意していないが、
    /// 値自体は持っておく(将来ドラッグで並べ替えられるようにする場合に備えて)。
    var sortOrder: Int
    var createdAt: Date

    /// **まだ名前を付けていない**、アプリが自分で作った既定のライブラリか(ユーザー報告:
    /// 帯が「Library」と英語のまま)。
    ///
    /// 名前をDBの文字列として持つと、**作った時点の文字列がそのまま残る** ―― 日本語訳を
    /// 入れる前のビルドで一度起動していると英語のままになり、表示言語を切り替えても直らない。
    /// そこで、アプリが仮に付けた見出しは「名前を持たない」ことにして、表示のたびに
    /// 表示言語で組み立てる(`displayName(language:)`)。ユーザーが名前を付けた時点で
    /// falseになり、以後その文字列だけを使う(CollectionStore.rename)。
    ///
    /// **属性の後追加なので宣言時のデフォルト値が要る**(SwiftDataの軽量マイグレーション)。
    /// 既定値はfalse ―― 既存の行はすべて「名前がある」として入る(印が無かった頃の行を、既定名のままなら既定のグループとして
    /// 拾い直す処理があったが、どの保存データにも印が付いたので 2026-12-06 に外した)。
    var usesDefaultName: Bool = false

    /// 表示・書き出し・重複判定に使う名前。既定のライブラリだけ、DBの文字列ではなく
    /// 表示言語の訳を返す(型コメント参照)。
    ///
    /// - Parameter language: 表示言語のLocale。ビューは`@Environment(\.locale)`、
    ///   それ以外は`AppLanguage.currentLocale`(Localization の決まりごと。CLAUDE.md)。
    func displayName(language: Locale) -> String {
        usesDefaultName ? Self.defaultName(language: language) : name
    }

    /// 既定のライブラリの見出し。
    static func defaultName(language: Locale) -> String {
        String(localized: "Collection Group", language: language)
    }

    /// 表示言語ごとの既定名すべて。
    static var allDefaultNames: Set<String> {
        Set(AppLanguage.allCases.map { defaultName(language: $0.locale) })
    }

    /// 2026-12-05 までの既定名(UI 名が「ライブラリ」だった頃。同じ日に「コレクショングループ」へ改めた)。
    ///
    /// 古い版が書き出した保存データ JSON には、既定のグループがこの文字列の名前で入っている。読み込みが合流させる名前
    /// (`importMergeNames`)に入れてあるので、読み込みは既定のグループへ混ぜる。**この名前の行を既定のグループとして扱うことは
    /// しない**(利用者が自分で付けた名前かもしれない)。
    static let legacyDefaultNames: Set<String> = ["Library", "ライブラリ"]

    /// 名前の重複判定(CollectionStore.hasLibraryNamed)で塞ぐ名前。
    ///
    /// 既定のライブラリは**すべての言語の既定名を塞ぐ**。日本語表示で「ライブラリ」を別に
    /// 作れてしまうと、表示言語を英語へ切り替えた瞬間に同じ名前が2つ帯に並ぶため。
    ///
    /// 既定のグループは、**行に保存してある名前を塞がない**(8 回目のコードレビュー): 既定のグループの行には、作ったときの
    /// 既定名(2026-12-05 までは「ライブラリ」)が保存されたままで、表示には使っていない。それを塞ぐと、画面のどこにも無い
    /// 「ライブラリ」という名前でグループを作れない。
    var occupiedNames: Set<String> {
        usesDefaultName ? Self.allDefaultNames : [name.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    /// 保存データの読み込みが、同じグループとして合流させる名前(LibraryImportExportService)。`occupiedNames` に、既定の
    /// グループでは**以前の既定名(「ライブラリ」/「Library」)も足したもの**(2026-12-05): 古い保存データ JSON の既定のグループは
    /// その名前で書き出されているので、手元の既定のグループへ混ぜる。**作成・改名の重複の判定(`occupiedNames`)には足さない**
    /// (7 回目のコードレビュー: 足していた間、画面に無い「ライブラリ」という名前が「既にあります」と断られた)。
    var importMergeNames: Set<String> {
        usesDefaultName
            ? occupiedNames.union(Self.legacyDefaultNames).union([name.trimmingCharacters(in: .whitespacesAndNewlines)])
            : occupiedNames
    }

    /// このライブラリのカバーを並べるときの縦横比(ユーザー要望 2026-09-09)。
    /// CoverAspectRatio.rawValue("portrait" = 2:3 / "square" = 1:1)を保存する。
    ///
    /// **ライブラリ単位**にしてある理由と、`.square`を足した動機はCoverAspectRatioの
    /// コメント参照。**属性の後追加なので宣言時のデフォルト値が要る**(SwiftDataの軽量
    /// マイグレーション)。既存の行はすべて従来どおりの2:3で入る。
    var coverAspectRatioRaw: String = CoverAspectRatio.portrait.rawValue

    /// 画像の比が上の枠と違うとき、既定でどこを残すか。CoverCropAnchor.rawValueを保存する。
    ///
    /// 本ごとの上書き(BookLayoutSettings.coverCropAnchorRaw)があればそちらが勝つ。
    /// こちらは非Optional ―― ライブラリは「従う先」がこれ以上無い一番外側なので、
    /// 「未設定」の状態を持たせず必ず具体的な値にしておく。既定は中央。
    var coverCropAnchorRaw: String = CoverCropAnchor.center.rawValue

    /// 画像の比が枠と違うとき、切って埋めるか余白を付けて収めるか(ユーザー要望 2026-09-24)。CoverFit.rawValueを保存する。
    /// 本ごとの指定は無い。**属性の後追加なので宣言時のデフォルト値が要る**(SwiftDataの軽量マイグレーション)。
    /// 既存の行はすべて従来どおりの「切り取る」で入る。
    var coverFitRaw: String = CoverFit.crop.rawValue

    /// **常に先頭に表示するコレクション**のid(ユーザー要望 2026-09-10)。nil = 指定なし
    /// (すべて並び順に従う。既定)。末尾用と2つで1組。
    ///
    /// 用途は「未分類の本をまとめておく棚」を端に固定しておくこと ―― 名前順でも更新順でも、
    /// そこだけは動かないでほしい、という要望による。指定できるのはそれぞれ1つずつ
    /// (ユーザー判断 2026-09-10。複数固定できる形は将来の判断へ回した)。
    ///
    /// ■ なぜリレーションシップではなくidか
    /// このidは**引くときに毎回`collections`の中から探し直す**(CollectionStore.
    /// pinnedCollection(_:in:))。こうしておくと、指したコレクションが削除された・別の
    /// ライブラリへ移された場合に、引けない = 「指定なし」として静かに戻るだけで済み、
    /// 参照が宙に浮いたまま残る形にならない(UUIDは作り直されないので、別のコレクションを
    /// 誤って指すこともない)。それでも、削除・移動のときには持ち主側もnilへ戻しておく
    /// (CollectionStore.clearPins(referencing:))―― 設定の面に消えたものが残らないように、
    /// また移し戻したときに固定が勝手に復活しないように。
    ///
    /// **属性の後追加なのでOptional**(SwiftDataの軽量マイグレーション。既存の行はnil =
    /// 指定なしで入る)。
    var pinnedFirstCollectionID: UUID?

    /// 常に末尾に表示するコレクションのid(nil = 指定なし)。先頭用と同じ扱い。
    /// 先頭と末尾に同じコレクションは入らない(CollectionStore.setPinnedCollection)。
    var pinnedLastCollectionID: UUID?

    /// **もう読み書きしていない属性。** コレクションの札の地の色をライブラリごとに持って
    /// いたときの名残で、スキーマのマイグレーションを起こさないためだけに残してある
    /// (BookLayoutSettings.hasEpubLayoutLockと同じ扱い)。
    ///
    /// 札の地の色はアプリ全体で1つの設定になり、環境設定「外観」→「パネル」→
    /// 「ウェルカム画面」→「ライブラリ」へ移した(ユーザー指示 2026-09-09。経緯は
    /// AppPreferences.collectionTileBackgroundColor参照)。
    var coverBackgroundColorRaw: String?

    /// このライブラリに属するコレクション。ライブラリを削除したら中のコレクションも
    /// 連鎖して削除する(その先のCollectionItemもBookCollection.items側のcascadeで消える)。
    @Relationship(deleteRule: .cascade, inverse: \BookCollection.library)
    var collections: [BookCollection] = []

    /// カバーの縦横比。保存済みの値が読めない(将来caseを消した等)ときは既定の2:3。
    var coverAspectRatio: CoverAspectRatio {
        get { CoverAspectRatio(rawValue: coverAspectRatioRaw) ?? .portrait }
        set { coverAspectRatioRaw = newValue.rawValue }
    }

    /// 画像の比が枠と違うときに残す位置(既定は中央)。旧「自動」時代の値の読み替えは
    /// CoverCropAnchor.stored(_:)が行う。
    var coverCropAnchor: CoverCropAnchor {
        get { CoverCropAnchor.stored(coverCropAnchorRaw) ?? .center }
        set { coverCropAnchorRaw = newValue.rawValue }
    }

    /// 切るか余白を付けるか(既定は切る)。保存済みの値が読めないときも切る。
    var coverFit: CoverFit {
        get { CoverFit(rawValue: coverFitRaw) ?? .crop }
        set { coverFitRaw = newValue.rawValue }
    }


    /// - Parameter usesDefaultName: アプリが自分で作った既定のライブラリならtrue
    ///   (CollectionStore.ensureDefaultLibraryだけが渡す)。`name`にはそのときの表示言語の
    ///   既定名を入れておく ―― 表示には使わないが、列を空にしないため、また古いビルドや
    ///   書き出しJSONから読んだときに名前が消えて見えないようにするため。
    init(name: String, sortOrder: Int = 0, usesDefaultName: Bool = false) {
        self.id = UUID()
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = Date()
        self.usesDefaultName = usesDefaultName
    }
}

// Identifiableへの明示的な適合は付けていない(SwiftUI側では`ForEach(..., id: \.id)`のように明示的にidを指定して使う)。
