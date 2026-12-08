import Foundation
import SwiftData
import AppKit
import Combine

/// 「ブックマークの編集」ウインドウの左ペインに表示する、1冊分のまとめ。
///
/// Equatableに準拠させているのは、BookmarkStore.rebuildGroups(publishOnlyWhenChanged:)で
/// 「本当に中身が変わったときだけ@Publishedへ代入する」判定に使うため。
struct BookmarkBookGroup: Identifiable, Equatable {
    let bookID: String
    /// この本に付いているブックマークの件数(左ペインの行に表示する)。
    let count: Int
    /// 並び替え基準「追加日時」に使う。この本に属するブックマークのうちもっとも古いcreatedAt
    /// (=この本に最初にブックマークを付けた日時)。BookmarkStore.bookSortOption参照。
    let earliestCreatedAt: Date
    /// 並び替え基準「更新日時」に使う。この本に属するブックマークのうちもっとも新しいupdatedAt
    /// (=この本のブックマークの中で、直近に追加・リネームがあった日時)。
    /// BookmarkStore.bookSortOption参照。
    let latestUpdatedAt: Date

    /// 表示用の本の名前。Bookmarkにはタイトルが保存されておらず、bookID(パス)しか
    /// 持たないため、パスの最後の部分から生成する(RecentFilesStore.Entry.displayNameと
    /// 同じ考え方。実体のファイル/フォルダが後からリネームされていた場合、この表示名は
    /// リネーム前のままになりうるが、「開く」機能を持たないブックマーク編集では
    /// これで十分と判断した)。
    ///
    /// 以前は計算プロパティとして参照のたびに生成していたが、この値は左ペインの並べ替え
    /// (sortedGroups)の比較関数の中から読まれるため、1回のソートでO(N log N)回ぶんの
    /// URL構築+パス操作が発生していた(sampleによる実測で判明)。行を作る時点で1回だけ
    /// 計算して保持する。
    let displayName: String

    var id: String { bookID }

    init(bookID: String, count: Int, earliestCreatedAt: Date, latestUpdatedAt: Date) {
        self.bookID = bookID
        self.count = count
        self.earliestCreatedAt = earliestCreatedAt
        self.latestUpdatedAt = latestUpdatedAt
        self.displayName = BookFileName.displayName(forBookID: bookID)
    }
}

/// ブックマーク(Bookmark.swift)の永続化・操作を、特定の本に限らず横断的に担当する。
///
/// 以前はブックマークの一覧・編集は「今開いている本」のものだけをViewerViewModel経由で
/// 扱っていたが、「ブックマークの編集」ウインドウを当時のお気に入りの編集ウインドウと同じ2ペイン構成
/// (左: 本の一覧、右: 選択中の本のブックマーク一覧)にする際、すべての本を横断して編集できる
/// 必要が生じたため、当時のお気に入りのストアと同じ考え方でこのストアを新設した。
///
/// 2026-12-08(保存データの読み書きの共通化の段 3)から、**ブックマークを書くのはこのストアだけ**(以前は開いている本の ViewerViewModel も同じ
/// ModelContext で直に書き、知らせ合っていた ―― 仕様の V1)。書いたらこのストアが `Notification.Name.bookmarksDidChange` を出し、開いている本の
/// ViewerViewModel はそれで読み直す(個別のクロージャではなく知らせの形なのは、開いているすべての本と同期を取るため。Bookmark.swift のコメント)。
/// このストアは自分の書き込みで写しを直すので、ほかの知らせで読み直す購読は持たない(ほかが出す所が無い)。窓口の外の保存で行が増減したとき
/// (アプリの中には無く、段 7 まではテストが行を直に置く)は `ModelContext.didSave` で写しを捨てる。
@MainActor
final class BookmarkStore: ObservableObject {
    /// MenuBarMenuGateへ登録する「メニューが閉じたら一覧を最新化する」処理の識別子。
    private static let menuGateKey = "BookmarkStore.reload"

    /// 本ごとにグループ化した一覧。bookSortOptionに従って並べる(既定は表示名の自然順=
    /// Finderと同じ)。
    @Published private(set) var groups: [BookmarkBookGroup] = []

    /// 選択中の本のブックマーク一覧を並べる基準。ItemSortOptionをそのまま流用する
    /// (名前・追加日時・更新日時の3種類、それぞれ昇順・降順。詳細はItemSortOption.swift
    /// のコメント参照。以前あった「ページ番号」ソートは、当時のお気に入りの編集画面と表記・挙動を
    /// 完全に揃えるため廃止した)。
    ///
    /// 左ペイン(本一覧)の並び替え基準はbookSortOptionとして別に持つ(要望: 左ペインも右ペインと
    /// 同じルールでソートしたいが、「本を選び替えるたびにブックマークの並びまで変わる」体験は
    /// 避けたいため、2つのペインで独立に切り替えられるようにした)。
    @Published var sortOption: ItemSortOption {
        didSet {
            guard sortOption != oldValue else { return }
            UserDefaults.standard.set(sortOption.rawValue, forKey: Self.sortOptionDefaultsKey)
            // groups自体の並びには関与しないためreload()は不要。bookmarks(forBookID:)は
            // 呼び出しの都度この値を見て並べ替えるだけなので、@Publishedによる再描画だけで
            // 画面には反映される。
        }
    }

    /// 左ペイン(本一覧)を並べる基準。sortOptionと同じItemSortOptionを使うが、値は独立に
    /// 保持・永続化する(上記sortOptionのコメント参照)。
    @Published var bookSortOption: ItemSortOption {
        didSet {
            guard bookSortOption != oldValue else { return }
            UserDefaults.standard.set(bookSortOption.rawValue, forKey: Self.bookSortOptionDefaultsKey)
            // 以前はここでgroups自体も並べ替え直していた(groupsは既にearliestCreatedAt/
            // latestUpdatedAtを持っているため再フェッチは不要、という理由)。しかしgroupsの
            // 並び順を利用している箇所は実際には無く(左ペインのBookmarkEditorView.mergedRowsは
            // bookIDをキーにした辞書へ詰め替えたうえでfilteredSortedRows側で並べ直す。
            // EPUB/PDF出力ウインドウとJSON書き出しはいずれもbookIDの集合としてしか使わない)、
            // ここでの並べ替えは表示に何ら影響しないまま、@Publishedの発火(=このストアを
            // 参照している画面の再評価)を1回余計に起こしていただけだった。
            // 並び替えのドロップダウンを操作するたびに、この余計な更新と左ペイン自身の
            // 並べ替えとで2回ぶんの更新が走る形になっていたため、こちらは取りやめる。
        }
    }

    private static let sortOptionDefaultsKey = "qooViewer.pref.bookmarkSortOption"
    private static let bookSortOptionDefaultsKey = "qooViewer.pref.bookmarkBookSortOption"

    /// 保存先の部品(SwiftData ―― 全件の読み出しと、保存の失敗の記録。2026-12-07、保存データの読み書きの共通化の段 1)。
    /// 以前はここの保存がすべて `try?` で、失敗が黙って捨てられていた(仕様の V3)。
    private let storage: SwiftDataStorage
    private var modelContext: ModelContext { storage.context }
    /// 直近の保存が失敗したときの文(`SwiftDataStorage.lastSaveErrorMessage`。画面には出さない)。
    var lastSaveErrorMessage: String? { storage.lastSaveErrorMessage }
    /// 保存した回数(**テストのための口** ―― SwiftDataStorage.saveCount)。
    var saveCount: Int { storage.saveCount }

    /// Bookmarkの絞り込み無し全件フェッチ結果を、bookIDで引ける形にしたキャッシュ。
    /// bookmarks(forBookID:)等が呼ばれるたびにmodelContext.fetch()をやり直さずに済むようにする。
    /// nilは「キャッシュ未構築(次回読み取り時にフェッチが必要)」を表す。
    ///
    /// このストア自身の書き込み(add/rename/delete等)は、フェッチし直すのではなくこのキャッシュへ
    /// 直接差分を反映する。一方、開いている本のViewerViewModelが同じModelContext経由で直接
    /// 書き込んだ場合は、その変更をこのストアは知らないため、bookmarksDidChange通知を受けた
    /// reload()が実フェッチでキャッシュごと作り直す(reload()のコメント参照)。
    ///
    /// 経緯: 以前は`[Bookmark]`の平坦な配列で持ち、書き込みのたびにreload()で全件フェッチ+
    /// 全体の再グループ化をやり直していた。ブックマークを1件追加するだけでもBookmarkテーブル
    /// 全体のフェッチとSwiftDataオブジェクトの再生成が起きるため、ブックマークを持つ本が増える
    /// ほど1回の操作が重くなっていく。書き込んだぶんだけをキャッシュへ反映し、groupsは
    /// フェッチ無しでこのキャッシュから組み直す形に変えた(rebuildGroups()参照)。
    private var cachedBookmarksByBookID: [String: [Bookmark]]?
    /// 写しを全件から作った回数(**テストのための口**。ビューアの読み直しが全件を読まず写しを引くだけになったかを数える ―― 2026-12-08、段 3)。
    private(set) var cacheBuildCount = 0

    /// 窓口の外の保存で Bookmark の行が増えた・消えたら写しを捨てる(2026-12-08、段 3。アプリの中で窓口の外から行を足す・消す所は無いが、段 7 までは
    /// テストが行を直に置く ―― ReadingStateStore と同じ)。
    private var didSaveObserver: NSObjectProtocol?
    /// メニューが閉じた後にも念のため再読み込みする(RecentFilesStoreと同じ理由の保険。書き込みはすべてこのストアを通るので
    /// 写しは常に新しいはずだが、万一の取りこぼしの保険として残しておく)。

    /// 並べ方を保存先から読み直す(保存データの JSON から環境設定を取り込んだ後)。
    func reloadSortOptionsFromDefaults() {
        let sort = ItemSortOption(rawValue: UserDefaults.standard.string(forKey: Self.sortOptionDefaultsKey) ?? "")
            ?? .nameAscending
        if sort != sortOption { sortOption = sort }
        let bookSort = ItemSortOption(rawValue: UserDefaults.standard.string(forKey: Self.bookSortOptionDefaultsKey) ?? "")
            ?? .nameAscending
        if bookSort != bookSortOption { bookSortOption = bookSort }
    }

    /// 同定の記録(行に手がかりを書いたら、同じ値で記録を作る ―― FileRecordStore.adoptIfMissing)。AppStores が渡す。
    weak var fileRecords: FileRecordStore?

    init(modelContext: ModelContext) {
        self.storage = SwiftDataStorage(context: modelContext, ownerName: "BookmarkStore")
        self.sortOption = ItemSortOption(
            rawValue: UserDefaults.standard.string(forKey: Self.sortOptionDefaultsKey) ?? ""
        ) ?? .nameAscending
        self.bookSortOption = ItemSortOption(
            rawValue: UserDefaults.standard.string(forKey: Self.bookSortOptionDefaultsKey) ?? ""
        ) ?? .nameAscending
        reload()

        // 以前はここで `.bookmarksDidChange` を購読し、ほかが出した知らせ(開いている本のビューアが直に書いたとき)で全件を取り直していた。
        // 2026-12-08(保存データの読み書きの共通化の段 3 ―― 仕様の V1・表 E)から、ブックマークを書いて知らせを出すのはこのストアだけになり、
        // ほかが出す所が無くなったので外した(テストでは並んで走るほかのライブラリのストアの知らせで、関係の無い取り直しが起きていた)。
        // メニューバーのメニューの内容(ブックマーク一覧)を最新に保つための再読み込み。
        // **開いた瞬間ではなく、閉じたあとに行う**。開いている最中に@Publishedを発火させると、
        // SwiftUIがトラッキング中のメインメニューを作り直し(NSMenu setItemArray:)、macOS 26では
        // 新しいメニュー実装(NSContextMenuImpl)が行高キャッシュの範囲外アクセスで
        // NSRangeExceptionを投げて落ちる(サムネイルグリッドを出したままメニューを開くと落ちる
        // 不具合と同じ系統)。
        //
        // NSMenu.didEndTrackingNotificationを自前で購読するのではなく、MenuBarMenuGateへ
        // 登録する。同じ通知をゲート自身も購読しているためオブザーバの呼び出し順が定まらず、
        // 自前で購読するとゲートより先に走った場合・後に走った場合で挙動が変わってしまう
        // (詳細はMenuBarMenuGate.onMenuBarMenuDidClose(_:_:)のコメント参照)。
        // publishOnlyWhenChangedにより、中身が変わったときだけ発火する点は従来どおり。
        MenuBarMenuGate.shared.onMenuBarMenuDidClose(Self.menuGateKey) { [weak self] in
            self?.reload(publishOnlyWhenChanged: true)
        }
        didSaveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: modelContext, queue: nil
        ) { [weak self] notification in
            let entity = Schema.entityName(for: Bookmark.self)
            let keys = [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers]
            let touched = keys.contains { key in
                ((notification.userInfo?[key.rawValue] as? [PersistentIdentifier]) ?? []).contains { $0.entityName == entity }
            }
            guard touched else { return }
            // 保存はメインの `ModelContext` で行うので、知らせもメインで届く(queue: nil は投げた所で受ける)。自分の保存は写しを先に直してあるので捨てない。
            MainActor.assumeIsolated {
                guard let self, !self.storage.isSaving else { return }
                self.discardCacheAfterOutsideChange()
            }
        }
    }

    deinit {
        if let didSaveObserver {
            NotificationCenter.default.removeObserver(didSaveObserver)
        }
    }

    /// このストアが張った購読を外す。**テストのための口**で、アプリのストアはアプリと同じ
    /// 寿命なので呼ばない(上のdeinitも実際には走らない)。
    ///
    /// テストは自前のストアを次々に作っては捨てる。外さないと、**捨てられている最中の**
    /// ストアが他のテストの投げた`.bookmarksDidChange`で目を覚まし、解放されかけた保存先へ
    /// フェッチしに行ってテストホストごと落ちる(2026-09-06 に実測。deinitの解除だけでは
    /// 間に合わない ―― 解放がメインスレッド以外で始まると、通知の処理と重なる)。
    func releaseResources() {
        if let didSaveObserver {
            NotificationCenter.default.removeObserver(didSaveObserver)
            self.didSaveObserver = nil
        }
    }

    /// 写しを捨てる(次に読むときに全件から作り直す)。窓口の外の保存で行が増減したときだけ(この窓口の書き込みは写しを先に直す)。
    private func discardCacheAfterOutsideChange() {
        cachedBookmarksByBookID = nil
    }

    // MARK: - 開いている本(ビューア)の読み書き(2026-12-08、段 3 ―― 以前はビューアが共有の `ModelContext` で直に読み書きしていた。表 D の D-1・D-3・D-5〜D-7)

    /// この本の行(順不同、目次から取り込んだ分も含む)。写しから引く(以前のビューアは開くたび・知らせのたびに全件を読んだ)。
    /// 値の型(段 5b ―― 窓口の外へ行を出さない)。
    func rows(forBookID bookID: String) -> [BookmarkValue] {
        rowObjects(forBookID: bookID).map(\.value)
    }

    /// この本の行そのもの(窓口の中だけ)。
    private func rowObjects(forBookID bookID: String) -> [Bookmark] {
        bookmarksByBookID()[bookID] ?? []
    }

    /// この本の行の鍵を解いて番号を今の並びへ振り直し、変わったら保存する(ビューアが本を開いたとき・レイアウトを読み直したとき)。**知らせは出さない**
    /// (以前のビューアと同じ ―― 仕様 §5.3 の S2 の O13「出す契機は今のまま」)。並びの基準の番号が変わったら一覧を組み直す(中身が変わったときだけ知らせる)。
    /// - Parameter extraTargets: この本の行と一緒に解く、どこにも入れない行(シークレットウインドウの `ephemeralBookmarks`)。`persists` が false なら何も書かない。
    /// - Returns: ブックマークの ID → 今の並びでの番号(`resolveKeys` の対応表)。
    @discardableResult
    func resolveKeys(
        forBookID bookID: String, extraTargets: [BookmarkValue] = [], legacyOrderedKeys: () -> [String], currentOrderedKeys: [String],
        persists: Bool
    ) -> [UUID: Int] {
        let rows = rowObjects(forBookID: bookID)
        let targets = rows.map(\.value) + extraTargets
        guard !targets.isEmpty else { return [:] }
        let legacy = targets.contains { $0.pageKey == nil } ? legacyOrderedKeys() : []
        let outcome = Self.resolveKeys(
            for: targets, legacyOrderedKeys: legacy, currentOrderedKeys: currentOrderedKeys, persists: persists
        )
        // 書き換えるのはこの本の行だけ(どこにも入れない行 ―― `extraTargets` ―― は呼び出し側が対応表で作り直す)。
        if outcome.didChange, applyRewritten(outcome.rewritten, to: rows) {
            storage.save("resolveKeys()")
            rebuildGroups(publishOnlyWhenChanged: true)
        }
        return outcome.resolved
    }

    /// 鍵の解き直しで変わった値を行へ書く(番号と、鍵の無い古い行の鍵)。書いたら true。
    private func applyRewritten(_ rewritten: [BookmarkValue], to rows: [Bookmark]) -> Bool {
        let byID = Dictionary(rewritten.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for row in rows {
            guard let value = byID[row.id] else { continue }
            if row.pageKey == nil, let key = value.pageKey {
                row.pageKey = key
                changed = true
            }
            if row.pageIndex != value.pageIndex {
                row.pageIndex = value.pageIndex
                changed = true
            }
        }
        return changed
    }

    /// 目次・アウトラインから取り込んだブックマーク(`isEpubDerived` の行)を、**範囲内の項目をすべて**足す(ビューアが初めて本を開いたとき ――
    /// 呼ぶのはその本にブックマークが 1 件も無いときだけ)。同じページを指す項目が複数あっても(PDF の親子のアウトラインなど)それぞれ足す ――
    /// 以前のビューアと同じ(2026-12-08、段 3 のレビュー R3-1。`addBookmarks` は同じページの重複を除くので使わない)。保存 1 回、足したら知らせる。
    /// - Returns: 足した件数。
    @discardableResult
    func addTableOfContentsBookmarks(bookID: String, entries: [(pageIndex: Int, pageKey: String?, name: String)]) -> Int {
        guard !entries.isEmpty else { return 0 }
        let inserted = entries.map { entry in
            Bookmark(bookID: bookID, pageIndex: entry.pageIndex, pageKey: entry.pageKey, name: entry.name, isEpubDerived: true)
        }
        for bookmark in inserted { modelContext.insert(bookmark) }
        storage.save("addTableOfContentsBookmarks()")
        cacheInsertedBookmarks(inserted, forBookID: bookID)
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        return inserted.count
    }

    /// 中身が差し替わったと判断した本の、指しているページが今の中身に無いブックマークを消す(ビューアが本を開いたとき)。鍵の無い古い行も消す
    /// (以前のビューアと同じ)。消したらその場で保存し(以前は後のまとめに任せていた)、`.bookmarksDidChange` は**次のコマで**出す(以前と同じ契機 ――
    /// 仕様 §5.3 の S2 の O13。ビューアの初期化の途中に呼ばれるので、出す頃にはそのビューアの購読もできていて、もう一度読み直す。段 3 のレビュー R3-6)。
    /// - Returns: 消したか。
    @discardableResult
    func deleteBookmarks(forBookID bookID: String, missingFrom currentKeys: Set<String>) -> Bool {
        let removed = rowObjects(forBookID: bookID).filter { bookmark in
            guard let key = bookmark.pageKey else { return true }
            return !currentKeys.contains(key)
        }
        guard !removed.isEmpty else { return false }
        for bookmark in removed { modelContext.delete(bookmark) }
        storage.save("deleteBookmarks(forBookID:missingFrom:)")
        cacheRemovedBookmarks(removed, forBookID: bookID)
        rebuildGroups()
        Task { @MainActor [weak self] in
            NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        }
        return true
    }

    /// すべてのブックマークをbookIDごとにグループ化し直す。
    ///
    /// 以前は、EPUBの目次/PDFのアウトラインから自動的に取り込んだブックマーク
    /// (Bookmark.isEpubDerived == true)をこのストアの一覧から除外していた(「ブックマーク・
    /// レイアウトの編集」ウインドウにはユーザーが明示的に作成したものだけを出すべき、という
    /// 当時のご要望による)。ユーザー要望による方針転換で、EPUB/PDFの情報は初回オープン時に
    /// DBへ取り込み、以降はDB上の情報に従う(=取り込み後はユーザー作成のものと同等に扱う)
    /// 扱いへ変更したため、この除外は廃止した。
    /// isEpubDerived属性そのものは、自動取り込みが1冊につき1回で済んでいるかの判別材料として
    /// 残してある(Bookmark.swiftのコメント参照)。
    func reload(publishOnlyWhenChanged: Bool = false) {
        // 写しを全件から作り直す経路(起動時・メニューを閉じた後の保険・保存データの読み込みの後)。2026-12-08(段 3)までは、開いている本の
        // ViewerViewModel が同じ ModelContext で直に書いた変更を取り込むためにも使っていた(今はすべての書き込みがこのストアを通る)。
        // このストア自身の書き込みは、フェッチ不要のrebuildGroups()の側を使う。
        cachedBookmarksByBookID = nil
        _ = bookmarksByBookID()
        rebuildGroups(publishOnlyWhenChanged: publishOnlyWhenChanged)
    }

    /// bookID → その本のBookmark(順不同、EPUB自動取り込み分も含む)。
    private func bookmarksByBookID() -> [String: [Bookmark]] {
        if let cachedBookmarksByBookID { return cachedBookmarksByBookID }
        cacheBuildCount += 1
        let fetched = storage.all(Bookmark.self)
        let grouped = Dictionary(grouping: fetched, by: \.bookID)
        cachedBookmarksByBookID = grouped
        return grouped
    }

    /// 左ペインの一覧(groups)を、SwiftDataへ問い合わせずキャッシュだけから組み直す。
    /// このストア自身の書き込みメソッドが、キャッシュへ差分を反映した後に呼ぶ。
    private func rebuildGroups(publishOnlyWhenChanged: Bool = false) {
        let unsorted = bookmarksByBookID().compactMap { bookID, bookmarks -> BookmarkBookGroup? in
            let visible = bookmarks
            guard !visible.isEmpty else { return nil }
            // 「追加日時」はこの本に最初にブックマークを付けた日時(=最小のcreatedAt)、
            // 「更新日時」はこの本のブックマークの中で直近に変更があった日時(=最大のupdatedAt)
            // として扱う(BookmarkBookGroupのコメント参照)。visibleが1件以上あることは上で
            // 確認済みのためmin()/max()がnilになることはないが、念のためDate()にフォールバック
            // しておく。
            return BookmarkBookGroup(
                bookID: bookID,
                count: visible.count,
                earliestCreatedAt: visible.map(\.createdAt).min() ?? Date(),
                latestUpdatedAt: visible.map(\.updatedAt).max() ?? Date()
            )
        }
        let newGroups = Self.sortedGroups(unsorted, by: bookSortOption)
        // バグ修正(ユーザー報告): @Publishedは値が同じでも代入のたびにobjectWillChangeを
        // 発火する。メニューバーの追跡開始のたびに発火させると、メニューが表示されている最中に
        // SwiftUIがメニューバーを組み立て直すことになり、AppKitのメニュー更新・検証パスと
        // 競合して未完成のメニューが表示される一因になっていた(詳細はRecentFilesStore.init()の
        // activationObserverまわりのコメント、およびMenuBarMenuGateの型コメント参照)。既定をfalseにしてあるのは、ブックマークの
        // 追加・削除・リネーム直後のUI更新にもこの経路が使われているため。
        if !publishOnlyWhenChanged || newGroups != groups {
            groups = newGroups
        }
    }

    /// 絞り込み無しの全Bookmark(順不同)。特定のbookIDに閉じない横断的な検索(ファイルノード
    /// 識別子での照合など)にだけ使う。bookIDが分かっている場合はbookmarksByBookID()を使うこと。
    private func allBookmarks() -> [Bookmark] {
        bookmarksByBookID().values.flatMap { $0 }
    }

    /// 新規insertしたBookmarkをキャッシュへ反映する(キャッシュ未構築なら何もしない。次回の
    /// 読み取り時にフェッチで拾われるため)。
    private func cacheInsertedBookmarks(_ inserted: [Bookmark], forBookID bookID: String) {
        guard cachedBookmarksByBookID != nil, !inserted.isEmpty else { return }
        cachedBookmarksByBookID?[bookID, default: []].append(contentsOf: inserted)
    }

    /// deleteしたBookmarkをキャッシュから取り除く。
    private func cacheRemovedBookmarks(_ removed: [Bookmark], forBookID bookID: String) {
        guard cachedBookmarksByBookID != nil, !removed.isEmpty else { return }
        let removedIdentities = Set(removed.map { ObjectIdentifier($0) })
        let remaining = (cachedBookmarksByBookID?[bookID] ?? []).filter {
            !removedIdentities.contains(ObjectIdentifier($0))
        }
        cachedBookmarksByBookID?[bookID] = remaining.isEmpty ? nil : remaining
    }

    /// 左ペインの本一覧を、指定したbookSortOptionに従って並べ替える。bookmarks(forBookID:)の
    /// switch文と同じ基準・同じ考え方だが、対象がBookmark個々ではなくBookmarkBookGroup
    /// (本単位に集約した日時)である点が異なる。
    private static func sortedGroups(
        _ groups: [BookmarkBookGroup], by option: ItemSortOption
    ) -> [BookmarkBookGroup] {
        switch option {
        // 「タイトル」(書誌のタイトル)はコレクションの中でしか選べない基準で、ここには
        // 出さない(ブックマークが持つのは自分に付けた名前だけ。ItemSortOptionの型コメント
        // 参照)。保存してある値が何かの拍子に回ってきても並びが崩れないよう、名前として扱う。
        case .nameAscending, .titleAscending, .dateCreatedAscending, .dateModifiedAscending:
            return groups.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .nameDescending, .titleDescending, .dateCreatedDescending, .dateModifiedDescending:
            return groups.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedDescending }
        case .dateAddedAscending:
            return groups.sorted { $0.earliestCreatedAt < $1.earliestCreatedAt }
        case .dateAddedDescending:
            return groups.sorted { $0.earliestCreatedAt > $1.earliestCreatedAt }
        case .dateUpdatedAscending:
            return groups.sorted { $0.latestUpdatedAt < $1.latestUpdatedAt }
        case .dateUpdatedDescending:
            return groups.sorted { $0.latestUpdatedAt > $1.latestUpdatedAt }
        }
    }

    /// 付け替え漏れのページの鍵を直す(`PageKeyRelocation.repairs`。LayoutStore.repairStalePageKeys と対)。
    func repairStalePageKeys(forBookID bookID: String, currentPageKeys: [String]) {
        let rows = bookmarksByBookID()[bookID] ?? []
        let repairs = PageKeyRelocation.repairs(
            forStaleKeys: rows.compactMap(\.pageKey), bookID: bookID, currentPageKeys: currentPageKeys
        )
        guard !repairs.isEmpty else { return }
        for row in rows {
            if let key = row.pageKey.flatMap({ repairs[$0] }) { row.pageKey = key }
        }
        // 行の増減も bookID の変化も無く、番号は本を開くときの resolveKeys が振り直すので、通知は出さない(backfill と同じ)。
        storage.save("repairStalePageKeys()")
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> { Set(bookmarksByBookID().keys) }

    /// アプリ自身が移した・名前を変えた本のブックマークを新しいパスへ付け替える(BookRelocationPlan の型コメント)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        let byBookID = bookmarksByBookID()
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。
        let moves = plan.moves(present: Set(byBookID.filter { !$0.value.isEmpty }.keys))
        var relocated = 0
        for (old, new) in moves {
            guard let rows = byBookID[old], !rows.isEmpty else { continue }
            for row in rows {
                row.bookID = new
                // フォルダの本はページの鍵も付け替える(PageKeyRelocation の型コメント)。
                if let key = row.pageKey.flatMap({ PageKeyRelocation.relocated($0, fromBookID: old, toBookID: new) }) { row.pageKey = key }
                // 手がかり(識別子・ブックマーク)は書き直さない(段 8b。記録の付け替えがブックマークを取り直す)。
            }
            relocated += 1
        }
        guard relocated > 0 else { return 0 }
        storage.save("applyBookRelocation()")
        // 鍵(bookID)を書き換えたので、仕分け済みのキャッシュは捨てて読み直す。
        cachedBookmarksByBookID = nil
        rebuildGroups()
        NotificationCenter.default.post(
            name: .bookmarksDidChange, object: self,
            userInfo: [BookRelocationPlan.relocatedBookIDsUserInfoKey: BookRelocationPlan.relocatedBookIDs(moves)]
        )
        return relocated
    }

    /// 本を開けたときに、その本の識別子を同定の記録へ入れる(まだ無いときだけ)。段 8b から行には書かない(以前は識別子を持たない
    /// 古い行に補完していた)。ブックマークの無い本は何もしない。
    func backfillFileNodeIdentifier(forBookID bookID: String, identifier: FileNodeIdentifier) {
        guard !(bookmarksByBookID()[bookID] ?? []).isEmpty, let fileRecords,
              fileRecords.adoptIfMissing(path: bookID, bookmark: nil, identifier: identifier) else { return }
        fileRecords.save()
    }

    /// ブックマークを「鍵で持つ」形へ揃え、番号を今の並びへ振り直す。
    /// **本を開いてページ一覧が確定した時点で、ブックマークを読むより先に呼ぶこと**
    /// (呼び出し元はViewerViewModelのinit/reloadBookmarks。あちらはBookmarkStoreを持たず、
    /// 同じModelContextからBookmarkを自分でfetchして渡してくる)。**この計算を2か所に
    /// 書かないこと** ―― ブックマークが指すページそのものを決める処理で、片方だけずれると
    /// 気付きにくい形で壊れる(EffectivePageOrderの二重実装で同じ問題があった)。
    ///
    /// - 鍵を持たない行(1.36以前に作られたもの)は、`legacyOrderedKeys`(必ず従来順)から鍵を求めて
    ///   埋める。ここで今の並びを使うと、別のページの鍵を焼き込んで元の対応が復元できなくなる
    /// - 鍵が求まった行は、`currentOrderedKeys`(今の実効順)での位置へ番号を振り直す。これにより
    ///   並び順の設定やユーザーの並べ替えが変わっても、同じ画像を指し続ける
    /// - 鍵に対応するページが今の本に無い場合(ファイルが消えた・除外された等)は番号を変えない
    ///
    /// - Parameter persists: falseならDBの行を書き換えない(シークレットウインドウ・その場限りの
    ///   本)。その場合も戻り値の対応表は正しく、呼び出し元が表示・ジャンプへ反映する
    ///   (ViewerViewModel.reloadBookmarksのコピー差し替え参照)。
    /// - Returns: (ブックマークのID → 今の並びでの番号, DBに変更を加えたか)
    /// - Returns: `resolved` は id → 今の並びでの番号、`rewritten` は `persists` のときに行へ書くべき値(鍵の無い古い行の鍵と、振り直した番号。
    ///   `persists` が false なら渡した値のまま)、`didChange` は `rewritten` が渡した値と違うか。計算だけで、行には触れない(段 5b ―― 以前は
    ///   `Bookmark` の行を受け取ってその場で書き換えていた。書くのは窓口の `applyRewritten`)。
    nonisolated static func resolveKeys(
        for targets: [BookmarkValue], legacyOrderedKeys: [String], currentOrderedKeys: [String],
        persists: Bool
    ) -> (resolved: [UUID: Int], didChange: Bool, rewritten: [BookmarkValue]) {
        guard !targets.isEmpty else { return ([:], false, []) }
        var indexByKey: [String: Int] = [:]
        indexByKey.reserveCapacity(currentOrderedKeys.count)
        for (index, key) in currentOrderedKeys.enumerated() where indexByKey[key] == nil {
            indexByKey[key] = index
        }

        var resolved: [UUID: Int] = [:]
        var didChange = false
        var rewritten: [BookmarkValue] = []
        rewritten.reserveCapacity(targets.count)
        for bookmark in targets {
            var writtenKey = bookmark.pageKey
            var writtenIndex = bookmark.pageIndex
            let key: String?
            if let existing = bookmark.pageKey {
                key = existing
            } else if legacyOrderedKeys.indices.contains(bookmark.pageIndex) {
                key = legacyOrderedKeys[bookmark.pageIndex]
                if persists {
                    writtenKey = key
                    didChange = true
                }
            } else {
                key = nil
            }
            if let key, let newIndex = indexByKey[key] {
                resolved[bookmark.id] = newIndex
                if bookmark.pageIndex != newIndex, persists {
                    writtenIndex = newIndex
                    didChange = true
                }
            } else {
                resolved[bookmark.id] = bookmark.pageIndex
            }
            rewritten.append(BookmarkValue(
                id: bookmark.id, bookID: bookmark.bookID, pageIndex: writtenIndex, pageKey: writtenKey, name: bookmark.name,
                createdAt: bookmark.createdAt, updatedAt: bookmark.updatedAt, isEpubDerived: bookmark.isEpubDerived
            ))
        }
        return (resolved, didChange, rewritten)
    }

    /// 本を開いていない経路(「ブックマーク・レイアウトの編集」ウインドウ)から、この本のブックマークの番号を今の並びへ振り直して
    /// 保存し、変わったら知らせる(2026-10-04、状態と画面の監査 BE-1・V-4)。計算は `resolveKeys(persists: true)` そのもの
    /// (ビューアが本を開いたとき・レイアウトを読み直したときと同じ)。
    ///
    /// - Parameter legacyOrderedKeys: 鍵を持たない行(1.36 以前)があるときだけ呼ぶ、従来順の鍵(作るのに並べ直しが要るので遅らせる)。
    /// - Returns: 行を書き換えたか。
    @discardableResult
    func renumberBookmarks(
        forBookID bookID: String, currentOrderedKeys: [String], legacyOrderedKeys: () -> [String]
    ) -> Bool {
        let rows = rowObjects(forBookID: bookID)
        guard !rows.isEmpty else { return false }
        let legacy = rows.contains { $0.pageKey == nil } ? legacyOrderedKeys() : []
        let outcome = Self.resolveKeys(
            for: rows.map(\.value), legacyOrderedKeys: legacy, currentOrderedKeys: currentOrderedKeys, persists: true
        )
        guard outcome.didChange, applyRewritten(outcome.rewritten, to: rows) else { return false }
        storage.save("renumberBookmarks()")
        // 件数も updatedAt も変えない機械的な位置補正(「更新順」の並びを乱さない)。並びの基準になる番号が変わったので組み直す。
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        return true
    }

    /// 指定したbookIDのブックマークを、現在のsortOptionに従って並べ替えて返す。
    /// (次/前のブックマークへジャンプする操作(ViewerViewModel.jumpToNextBookmark等)は
    /// 常にページ番号順で判定する必要があるため、そちらは影響を受けないViewerViewModel.bookmarks
    /// を直接使い続けている。ここで返す並びはあくまでこの編集画面の表示専用)。
    /// #Predicateで直接bookIDを絞り込むのではなく、reload()と同じく絞り込み無しで全件取得して
    /// からSwift側でfilterしている。SwiftDataの#Predicateクロージャ内でキャプチャしたローカル
    /// 変数名が、比較対象のモデル側プロパティ名($0.bookID)と同名(bookID)だと、絞り込みフェッチが
    /// 正しく機能しないことがある不具合が実機で確認された(LayoutStore.pageOverrides(forBookID:)の
    /// コメント参照)ため、同じ理由でここも合わせて統一しておく。
    func bookmarks(forBookID bookID: String) -> [BookmarkValue] {
        let fetched = rows(forBookID: bookID)
        switch sortOption {
        // 「タイトル」を名前として扱う理由はsortedGroups(_:by:)と同じ。
        case .nameAscending, .titleAscending, .dateCreatedAscending, .dateModifiedAscending:
            return fetched.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameDescending, .titleDescending, .dateCreatedDescending, .dateModifiedDescending:
            return fetched.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .dateAddedAscending:
            return fetched.sorted { $0.createdAt < $1.createdAt }
        case .dateAddedDescending:
            return fetched.sorted { $0.createdAt > $1.createdAt }
        case .dateUpdatedAscending:
            return fetched.sorted { $0.updatedAt < $1.updatedAt }
        case .dateUpdatedDescending:
            return fetched.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    /// ブックマーク・レイアウトの編集の行の「＋」(名前は「ページ N」)。**その場で足す**(2026-12-08、保存データの読み書きの共通化の段 4 ―― 点検表 F10)。
    /// 以前は画面が本の識別子を同定の記録へ足すために、本の場所を FileIO で期限なしに解いてから足していた。その待ちの間に同じ窓で「ブックマークを
    /// すべて削除」すると後から 1 件でき、本が動くと古い bookID に作り、古いパスの記録に今の識別子を足した(点検表 B18 の K3・K4)。段 8b から行は
    /// 識別子を持たず、識別子は本を開いたときに記録へ登録・補完される(BookSavedData.backfillIdentity)。
    @discardableResult
    /// 画面はボタンの値をそのまま渡す(ページの番号が分からない行 ―― `pageIndex` が nil ―― では何もしない。以前は画面の中で見ていた)。
    func addPageBookmark(bookID: String, pageIndex: Int?, pageKey: String, locale: Locale) -> Bool {
        guard let pageIndex else { return false }
        let pagePrefix = String(localized: "Page", language: locale)
        return addBookmark(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: "\(pagePrefix) \(pageIndex + 1)")
    }

    /// 指定したbookID・ページ番号に、直接ブックマークを追加する。5節の一括リネームウインドウの
    /// 「表紙の固定割り当て」で、先頭ページにブックマークが無い場合に使う。ViewerViewModel.
    /// addBookmarkと異なり、その本を今開いているウインドウ/タブが無くても動作する
    /// (bookmarkDataは付与しない。この機能で新規作成するブックマークはbookIDの素のパスへの
    /// フォールバックで十分実用に足りるため。詳細はBookmark.bookmarkDataのコメント参照)。
    /// 同じページに既にブックマークがある場合は何もしない(ViewerViewModel.addBookmarkと同じ
    /// 重複防止)。
    /// 戻り値: 実際に新規追加したらtrue、既存の重複により何もしなかったらfalse
    /// (呼び出し側が「追加できたかどうか」を、before/after件数比較で二重にフェッチし直さずに
    /// 済むようにするため。LibraryImportExportService.applyBookmarks参照)。
    ///
    /// - Parameter fileNodeIdentifier: 呼び出し側がこの本のURLを解決済みであれば渡す
    ///   (FileNodeIdentifier.current(for:)で計算したもの)。ViewerViewModel.addBookmark(atIndex:)と
    ///   異なり、この関数は本を開いていない状態でも呼ばれる(一括リネームウインドウの表紙自動追加。編集ウインドウの「+」は
    ///   2026-12-08 から識別子を渡さない ―― addPageBookmark)ため、呼び出し元でURLを解決できた場合にだけ
    ///   渡してもらう(解決できなければnilのままでよく、従来通りinode無しで作成される。
    ///   FileNodeIdentifierのコメント参照: 致命的な問題にはならない)。
    /// - Parameter pageKey: そのページの鍵(PageRef.sortKey)。**分かるなら必ず渡すこと。**
    ///   渡さないと「1.36以前に作られた番号だけの行」と区別が付かず、次に本を開いたときに
    ///   従来順の番号として解釈される(Bookmark.pageKeyのコメント参照)。本を開いていない
    ///   経路(ブックマーク一覧の「+」など)からはnilになりうるが、その場合も次に本を開いた
    ///   時点でresolveKeysが埋める。
    @discardableResult
    func addBookmark(
        bookID: String, pageIndex: Int, pageKey: String? = nil, name: String,
        fileNodeIdentifier: FileNodeIdentifier? = nil
    ) -> Bool {
        // 同じページかは**鍵で**見る(2026-10-04、監査 BE-1)。番号は並びの変化で古くなりうる(除外したページのブックマークは番号を
        // 据え置く ―― resolveKeys)ので、番号だけで比べると、別のページの古い番号と重なって黙って足せなかった。鍵を持たない古い行
        // (と、鍵を渡されなかったとき)だけは番号で比べる。
        let isSamePage: (Bookmark) -> Bool = { existing in
            if let pageKey, let existingKey = existing.pageKey { return existingKey == pageKey }
            return existing.pageIndex == pageIndex
        }
        guard !(bookmarksByBookID()[bookID] ?? []).contains(where: isSamePage) else { return false }
        // 行には手がかりを書かず、同定の記録にだけ入れる(段 8b)。
        let bookmark = Bookmark(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: name)
        modelContext.insert(bookmark)
        fileRecords?.adoptIfMissing(path: bookID, bookmark: nil, identifier: fileNodeIdentifier)
        storage.save("addBookmark()")
        cacheInsertedBookmarks([bookmark], forBookID: bookID)
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        return true
    }

    /// JSONインポート専用: 指定した本に複数のブックマークをまとめて追加する
    /// (LibraryImportExportService.applyBookmarks参照)。
    ///
    /// 経緯(ユーザー報告): JSONインポートが非常に遅い。Xcodeのコンソールを見ると、ブックマークを
    /// 1件読み込むたびにSwiftData(内部はSQLite)への書き込みが起きているように見える、との指摘。
    /// 実際、addBookmark(bookID:pageIndex:name:)をブックマークの件数ぶんループで個別に呼ぶと、
    /// そのたびに(1) modelContext.save()(SQLiteへの同期コミット)、(2) reload()
    /// (Bookmarkテーブルの絞り込み無し全件フェッチ+並べ替え)、(3) NotificationCenter.post
    /// (bookmarksDidChangeを購読している開いている本のViewerViewModelの再読み込み)が発生する。
    /// 本1冊で数百件のブックマークを持つことも珍しくなく、これがJSONインポートを遅くしていた
    /// 主要因の1つだった。
    ///
    /// 対応: 対象の本1冊ぶんの既存ブックマーク(ページ番号の集合)を最初に1回だけ取得し、
    /// 以降はメモリ上で重複判定・insertだけを行った上で、最後に保存・再フェッチ・通知を
    /// この本につき1回にまとめる(addBookmarkと同じ「同じページに既存のブックマークがあれば
    /// 何もしない」重複防止は維持する。渡されたentries内で同じpageIndexが複数あった場合も、
    /// 先頭のものだけが採用される=addBookmarkを順番に呼んだ場合と同じ結果になる)。
    ///
    /// - Parameter fileNodeIdentifier: このbookIDについて解決済みのファイルノード識別子
    /// (addBookmarkのfileNodeIdentifierパラメータ参照)。JSONインポート(LibraryImportExportService.
    /// applyBookmarks)では、この呼び出しの直前に本を実際に読み込んでURLを解決済みのため、
    /// そこで得たbook.sourceURLから計算した最新の識別子を渡す(JSON側の古いinodeをそのまま
    /// 信用せず、実際に解決できたファイルから再取得する。qooViewer改善要望.mdの「ファイルパス
    /// ならば実在する場合、inodeをDB上のinodeはそのファイルパスから再取得してinodeで設定する」
    /// 要件に対応)。
    @discardableResult
    func addBookmarks(
        bookID: String, entries: [(pageIndex: Int, pageKey: String?, name: String)],
        fileNodeIdentifier: FileNodeIdentifier? = nil, isEpubDerived: Bool = false
    ) -> Int {
        guard !entries.isEmpty else { return 0 }
        var existingPageIndices = Set(bookmarks(forBookID: bookID).map(\.pageIndex))
        var inserted: [Bookmark] = []
        for entry in entries {
            guard !existingPageIndices.contains(entry.pageIndex) else { continue }
            // 行には手がかりを書かない(段 8b。記録へは下で)。
            // isEpubDerived: 目次・アウトラインから取り込んだ行(ビューアの自動取り込み ―― 段 3 から。Bookmark.isEpubDerived のコメント)。
            let bookmark = Bookmark(bookID: bookID, pageIndex: entry.pageIndex, pageKey: entry.pageKey, name: entry.name,
                                    isEpubDerived: isEpubDerived)
            modelContext.insert(bookmark)
            existingPageIndices.insert(entry.pageIndex)
            inserted.append(bookmark)
        }
        guard !inserted.isEmpty else { return 0 }
        fileRecords?.adoptIfMissing(path: bookID, bookmark: nil, identifier: fileNodeIdentifier)
        storage.save("addBookmarks()")
        cacheInsertedBookmarks(inserted, forBookID: bookID)
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        return inserted.count
    }

    /// ブックマークをリネームする。本が今開いているかどうかに関わらず直接SwiftDataを操作し、
    /// bookmarksDidChangeを投げてViewerViewModel側(その本が今開いていれば)にも反映させる。
    /// 名前の変更を、**保存する時点で id から引き直して**行う(2026-10-04 の監査 BE-10 = SP-14)。
    ///
    /// 名前の変更のシート・アラートは開いた時点の `Bookmark` を持ったまま待つ。その間に別のウインドウで消されると、消えた行へ書いて
    /// 名前の変更が黙って失われ(実測。落ちはしなかった)、⌘Z で戻した後なら戻ったのは別のインスタンスなので新しい名前が届かなかった。
    /// id は削除の取り消しでも同じ値で作り直される(DataUndoStack)ので、引き直せば戻った行へ届く。
    /// - Returns: 名前を変えたか。false(もう無い)なら、呼び出し側が閉じて知らせる。
    @discardableResult
    func rename(bookmarkID: UUID, to newName: String) -> Bool {
        guard let current = allBookmarks().first(where: { $0.id == bookmarkID && !$0.isDeleted }) else { return false }
        renameRow(current, to: newName)
        return true
    }

    /// 名前を変えようとしたブックマークがもう無かったときの知らせ(`rename(bookmarkID:to:)` が false)。
    static func renamedBookmarkGoneMessage(locale: Locale) -> String {
        String(localized: "The bookmark was deleted before the new name was saved.", language: locale)
    }

    private func renameRow(_ bookmark: Bookmark, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let bookID = bookmark.bookID
        bookmark.name = trimmed
        bookmark.updatedAt = Date()
        storage.save("rename()")
        // 行の増減は無いためキャッシュはそのままでよいが、groupsのlatestUpdatedAt(並び替えに
        // 使う)が変わるため組み直す。
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
    }

    /// JSONインポート・ページ並べ替えと同じ理由で見つかった、もう1つの「1件ごとにSQLiteへ
    /// コミット」の箇所への対応。BulkRenameBookmarksWindow.applyRenaming参照。
    ///
    /// 経緯(ユーザー報告): 他にも同様の箇所がないか確認してほしい、との依頼を受けて調査した
    /// ところ、「ブックマークの一括リネーム」ウインドウの実行処理(4.4節/5節)が、対象の本の
    /// 全ブックマークをrename(_:to:)でループしながら1件ずつ呼んでいた。renameは呼び出しの
    /// たびにsave()+reload()+通知を行うため、ブックマークを数百件持つ本で「一括リネーム」を
    /// 実行すると、それだけの回数SQLiteへコミットしていたことになる。
    ///
    /// 対応: 対象の本1冊分のリネームをまとめて受け取り、保存・再フェッチ・通知をこの本1冊に
    /// つき1回にまとめる(空文字列だけのnewNameは無視する。rename(bookmarkID:to:)と同じ挙動)。
    /// 戻り値: 実際にリネームできた件数。
    @discardableResult
    func renameBookmarks(bookID: String, renames: [(bookmarkID: UUID, newName: String)]) -> Int {
        guard !renames.isEmpty else { return 0 }
        // id で引き直す(段 5b ―― 以前は行そのものを受け取っていた)。もう無い行は飛ばす。
        let rowsByID = Dictionary(rowObjects(forBookID: bookID).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        var changedCount = 0
        for (bookmarkID, newName) in renames {
            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let bookmark = rowsByID[bookmarkID], !bookmark.isDeleted else { continue }
            bookmark.name = trimmed
            bookmark.updatedAt = now
            changedCount += 1
        }
        guard changedCount > 0 else { return 0 }
        storage.save("renameBookmarks()")
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        return changedCount
    }

    /// ブックマークを削除する(id で引く ―― 段 5b。もう無ければ何もしない)。本が今開いているかどうかに関わらず消す。
    /// 本の ID を添える(その本の行だけを引く ―― 全件をなめない。段 5b のレビュー R5b-2)。
    func delete(bookmarkID: UUID, bookID: String) {
        guard let bookmark = rowObjects(forBookID: bookID).first(where: { $0.id == bookmarkID && !$0.isDeleted }) else { return }
        let bookID = bookmark.bookID
        modelContext.delete(bookmark)
        storage.save("delete()")
        cacheRemovedBookmarks([bookmark], forBookID: bookID)
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
    }

    // MARK: - 取り消せる削除(2026-09-27、監査 34。DataUndoStack)

    /// ブックマークを消し、消す前の値を返す(取り消しで書き戻すため。**消した行はその後読まない** ―― SwiftData の消した行を
    /// 読むと落ちうる)。本ごとに保存と通知を 1 回にまとめる。
    @discardableResult
    /// 値(`bookID` と `id`)で頼む。その本ごとの行だけを引く(全件をなめない ―― 段 5b のレビュー R5b-2。以前は行そのものを受け取っていた)。
    func deleteRecording(_ values: [BookmarkValue]) -> [BookmarkValue] {
        guard !values.isEmpty else { return [] }
        var wantedByBookID: [String: Set<UUID>] = [:]
        for value in values { wantedByBookID[value.bookID, default: []].insert(value.id) }
        let targets = wantedByBookID.flatMap { bookID, ids in
            rowObjects(forBookID: bookID).filter { ids.contains($0.id) && !$0.isDeleted }
        }
        return deleteRecording(targets)
    }

    /// `deleteRecording(_: [BookmarkValue])` の本体(窓口の中だけ)。
    @discardableResult
    private func deleteRecording(_ bookmarks: [Bookmark]) -> [BookmarkValue] {
        guard !bookmarks.isEmpty else { return [] }
        let snapshots = bookmarks.map(\.value)
        var byBookID: [String: [Bookmark]] = [:]
        for bookmark in bookmarks { byBookID[bookmark.bookID, default: []].append(bookmark) }
        for bookmark in bookmarks { modelContext.delete(bookmark) }
        storage.save("deleteRecording()")
        for (bookID, removed) in byBookID { cacheRemovedBookmarks(removed, forBookID: bookID) }
        rebuildGroups()
        for bookID in byBookID.keys {
            NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        }
        return snapshots
    }

    /// 1 冊分のブックマークをすべて消し、消す前の値を返す(`deleteAllBookmarks(forBookID:)` の取り消せる版)。
    @discardableResult
    func deleteAllBookmarksRecording(forBookID bookID: String) -> [BookmarkValue] {
        deleteRecording(bookmarksByBookID()[bookID] ?? [])
    }

    /// 控えた値でブックマークを書き戻す。**同じページに今あるもの(消した後に足された・本を開いて目次から取り込み直された)は
    /// 足さない**(`addBookmark` の重複防止と同じ。ページの鍵があれば鍵で、無ければ番号で比べる)。書き戻した id を返す。
    @discardableResult
    func restore(_ snapshots: [BookmarkValue]) -> [UUID] {
        guard !snapshots.isEmpty else { return [] }
        let current = bookmarksByBookID()
        var restoredByBookID: [String: [Bookmark]] = [:]
        for snapshot in snapshots {
            let existing = current[snapshot.bookID] ?? []
            let taken = existing.contains { bookmark in
                bookmark.id == snapshot.id
                    || (snapshot.pageKey != nil && bookmark.pageKey == snapshot.pageKey)
                    || (snapshot.pageKey == nil && bookmark.pageIndex == snapshot.pageIndex)
            } || (restoredByBookID[snapshot.bookID] ?? []).contains { $0.pageIndex == snapshot.pageIndex }
            guard !taken else { continue }
            let bookmark = Bookmark(value: snapshot)
            modelContext.insert(bookmark)
            restoredByBookID[snapshot.bookID, default: []].append(bookmark)
        }
        guard !restoredByBookID.isEmpty else { return [] }
        storage.save("restore()")
        for (bookID, inserted) in restoredByBookID { cacheInsertedBookmarks(inserted, forBookID: bookID) }
        rebuildGroups()
        for bookID in restoredByBookID.keys {
            NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
        }
        return restoredByBookID.values.flatMap { $0.map(\.id) }
    }

    /// id で引いてもう一度消す(やり直し)。もう無いものは飛ばす。
    func delete(ids: Set<UUID>, bookIDs: Set<String>) {
        let all = bookmarksByBookID()
        let targets = bookIDs.flatMap { all[$0] ?? [] }.filter { ids.contains($0.id) }
        deleteRecording(targets)
    }

    /// 指定した1冊分のブックマークをすべて削除する。「ブックマーク・レイアウトの編集」
    /// ウインドウの4.4節「ブックマークを全削除」から呼ぶ(1冊分のみを対象にする点が
    /// deleteAllBookmarks()と異なる)。
    func deleteAllBookmarks(forBookID bookID: String) {
        let matched = bookmarksByBookID()[bookID] ?? []
        guard !matched.isEmpty else { return }
        for bookmark in matched {
            modelContext.delete(bookmark)
        }
        storage.save("deleteAllBookmarks(forBookID:)")
        cacheRemovedBookmarks(matched, forBookID: bookID)
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
    }

    /// すべてのブックマークを削除する。環境設定「リセット」タブの「すべての
    /// ブックマーク・読書履歴を削除」から呼ばれる、緊急時向けの強力な操作
    /// (ResetDataSettingsView参照)。
    ///
    /// userInfoに"bookID"を含めずに通知することで、「特定の本の変更」ではなく「全件リセット」で
    /// あることを示す。ViewerViewModel側は、userInfoに"bookID"が無い通知を「自分の本に
    /// 関わらず読み直す」信号として扱う(詳細はViewerViewModelのbookmarksChangeObserver参照)。
    func deleteAllBookmarks() {
        // 一括削除が投げても保存はいつも呼ぶ(段 1 の前と同じ流れ ―― 2026-12-08 のレビュー R1-3。部品の `saveAfter` は投げたら保存しないので使わない)。
        try? modelContext.delete(model: Bookmark.self)
        storage.save("deleteAllBookmarks()")
        // delete(model:)はSwiftDataにまとめて消させるため、どの行が消えたかを個別に追えない。
        // キャッシュは「空」として作り直す(LayoutStore.deleteAllLayoutDataと同じ考え方)。
        cachedBookmarksByBookID = [:]
        rebuildGroups()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: nil)
    }
}
