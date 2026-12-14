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
/// 行は保存データの行の窓口 `Records` を通して読み書きする(2026-12-14、DB 操作の共通部品化の段 2。値の型は `BookmarkRow`)。
/// 開いている本のViewerViewModelも同じ窓口の行を見るため、一方の変更をもう一方にも
/// 伝える必要がある。これは個別のクロージャではなくNotification.Name.bookmarksDidChangeの
/// 送受信で行う(詳細はBookmark.swiftのコメント参照。こちらは開いているすべての本の
/// ViewerViewModelと同期を取る必要があるため、AppState経由の個別のクロージャではなく通知の
/// 形にしている。窓口の写しは 1 つなので行そのものは常に最新だが、このObservableObjectが
/// 公開する左ペインの一覧(groups)は知らせを受けて組み直す)。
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

    /// 同定の記録(`ItemRecords`)のためだけに持つ。ブックマークの行はここから読み書きしない(`records` を通す)。
    private let modelContext: ModelContext
    /// 保存データの行の窓口(アプリに 1 つ)。ブックマークの行の写しは窓口だけが持つ(2026-12-14 の段 2 で、このストアが持っていた
    /// `cachedBookmarksByBookID` の写しと差分の直し・取り直しは窓口へ移った ―― 書くたびに全件を取り直さない考え方は窓口の写しが引き継ぐ)。
    private let records: Records

    /// 他のウインドウ(開いている本、または別の「ブックマークの編集」ウインドウ)での変更を
    /// 都度反映するための監視トークン。
    private var changeObserver: NSObjectProtocol?
    /// メニューが開かれる直前にも念のため再読み込みする(RecentFilesStoreと
    /// 同じ理由の保険。通常はbookmarksDidChangeの送受信だけで同期が取れるはずだが、
    /// 万一取りこぼした場合の保険として残しておく)。

    /// 並べ方を保存先から読み直す(保存データの JSON から環境設定を取り込んだ後)。
    func reloadSortOptionsFromDefaults() {
        let sort = ItemSortOption(rawValue: UserDefaults.standard.string(forKey: Self.sortOptionDefaultsKey) ?? "")
            ?? .nameAscending
        if sort != sortOption { sortOption = sort }
        let bookSort = ItemSortOption(rawValue: UserDefaults.standard.string(forKey: Self.bookSortOptionDefaultsKey) ?? "")
            ?? .nameAscending
        if bookSort != bookSortOption { bookSortOption = bookSort }
    }

    /// 手がかり(窓口 C の記録)。2026-12-14 に `records` から改名(行の窓口 `Records` と同じ名前で別の物を指さないため)。
    var itemRecords: ItemRecords { ItemRecords(modelContext: modelContext) }

    init(records: Records, modelContext: ModelContext) {
        self.records = records
        self.modelContext = modelContext
        self.sortOption = ItemSortOption(
            rawValue: UserDefaults.standard.string(forKey: Self.sortOptionDefaultsKey) ?? ""
        ) ?? .nameAscending
        self.bookSortOption = ItemSortOption(
            rawValue: UserDefaults.standard.string(forKey: Self.bookSortOptionDefaultsKey) ?? ""
        ) ?? .nameAscending
        reload()

        // queue: .mainを指定しているため実行時には必ずMainActor上で呼ばれるが、クロージャ自体の
        // 型はMainActorに分離されていないため、コンパイラは静的にそれを保証できない
        // (「main actor-isolated instance method 'reload()' ... implicitly asynchronous」という
        // 警告になる)。Task { @MainActor in ... }で包み直すと今度はselfのキャプチャに関する
        // 別の警告/エラーになるため、MainActor.assumeIsolatedで「実行時には既にMainActor上に
        // いる」ことを伝える(ViewerViewModel.swiftの同種のコメント参照)。
        changeObserver = NotificationCenter.default.addObserver(
            forName: .bookmarksDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                // 自分自身が投げた通知は無視する。このストアの書き込みメソッドは、投げる前に
                // 既にgroupsを組み直し終えているため、ここで受け取って更に組み直すと、1回の書き込みに
                // つき2回組み直していることになる(通知はobject: selfで投げているのに、購読側は
                // object: nil=送信元を問わずすべて受け取っていたため)。他の送信元(開いている本の
                // ViewerViewModel)の書き込みは窓口の行に入っているので、組み直すだけでよい。
                guard (notification.object as AnyObject?) !== self else { return }
                self.reload()
            }
        }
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
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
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
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
            self.changeObserver = nil
        }
    }

    /// 左ペインの一覧(groups)を組み直す(他の書き手の知らせ・メニューが閉じた後)。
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
        // 行は窓口の写しにあり、どの書き手の書き込みも入っている(以前はこのストアの写しを実フェッチで作り直していた)。
        rebuildGroups(publishOnlyWhenChanged: publishOnlyWhenChanged)
    }

    /// その本の行(窓口の行の id と値。EPUB自動取り込み分も含む。順は読み込み・作った順)。
    private func entries(forBookID bookID: String) -> [(id: RecordID, row: BookmarkRow)] {
        records.rows(BookmarkRow.self, bookID: bookID)
    }

    /// bookID → その本の行(順不同、EPUB自動取り込み分も含む)。
    private func entriesByBookID() -> [String: [(id: RecordID, row: BookmarkRow)]] {
        Dictionary(grouping: records.all(BookmarkRow.self), by: \.row.bookID)
    }

    /// 機能が持つブックマークの id(`BookmarkRow.id`)から、今の行を引く。もう無いものは入らない。
    ///
    /// 本の鍵で絞らない: 名前の変更のシートなどが持つ値の本の鍵は、開いている間の本の移動で古くなりうる(以前もストアの全件から
    /// id で探していた)。全件を 1 度なめるだけで、利用者の操作 1 回に 1 度(1 万行でも軽い)。
    private func currentEntries(ids: Set<UUID>) -> [UUID: (id: RecordID, row: BookmarkRow)] {
        guard !ids.isEmpty else { return [:] }
        var found: [UUID: (id: RecordID, row: BookmarkRow)] = [:]
        for entry in records.all(BookmarkRow.self) where ids.contains(entry.row.id) {
            found[entry.row.id] = entry
        }
        return found
    }

    /// 左ペインの一覧(groups)を、窓口の行から組み直す。このストア自身の書き込みメソッドが書いた後に呼ぶ。
    private func rebuildGroups(publishOnlyWhenChanged: Bool = false) {
        let unsorted = entriesByBookID().compactMap { bookID, entries -> BookmarkBookGroup? in
            let visible = entries.map(\.row)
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

    /// 番号を振り直した・鍵を補っただけ(ビューアの `resolveKeys`)の `.bookmarksDidChange` に付ける userInfo の鍵(値は `true`)。
    /// この知らせは編集ウインドウの一覧のためのもので、ほかのビューアは読み飛ばす(ViewerViewModel の購読のコメント)。
    static let renumberedOnlyUserInfoKey = "renumberedOnly"

    /// その本の変更を知らせる(開いている本のViewerViewModel・ほかの一覧が読み直す)。
    private func postChange(bookID: String, extra: [String: String] = [:]) {
        var userInfo: [String: String] = ["bookID": bookID]
        userInfo.merge(extra) { current, _ in current }
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: userInfo)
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

    /// ユーザー要望: ブックマークが付いている本が、同一ボリューム内で移動・リネームされた場合
    /// でもブックマークを引き継げるようにしたい(ボリュームを跨いだ移動は諦める)。
    ///
    /// 現在のbookID(パス)のブックマークが1件でも見つかれば、移動していない(または既に
    /// 追従済み)とみなして何もしない。見つからない場合、この本のファイルノード識別子
    /// (登録済みのBookmark.inodeNumber/volumeDeviceNumber)と一致するブックマークを探し、
    /// 見つかればそれらすべてのbookIDを現在のパスへ書き換える。AppState.open(url:)から、
    /// 本を開くたびに呼ばれる想定。
    /// - Returns: 付け替えた元の `bookID`(複数あれば 1 つ)。付け替えなかったら nil。AppState が読書位置を同じ先へ付け替えるのに使う。
    @discardableResult
    /// - Parameter candidates: この本と同じファイルノードを指す記録の鍵(LayoutStore の同名の引数のコメント)。
    func reconcileBookIDIfMoved(book: MangaBook, candidates oldBookIDs: [String]) -> String? {
        guard entries(forBookID: book.id).isEmpty else { return nil }
        // 同じiノードを指すブックマークが、過去の複数のパスに分かれて残っていることもありうる。今はその全部を今のパスへ集める
        // (段 2b で窓口の付け替えの規則に揃える ―― 計画の I15)。
        let candidates = oldBookIDs.filter { $0 != book.id }.flatMap { entries(forBookID: $0) }
        guard !candidates.isEmpty else { return nil }
        // 通知に載せる「元のパス」。候補が複数ある場合にどれを載せるかは元々一意に決まらないので、名前の順で最初に決め打ちする。
        let oldBookID = Set(candidates.map(\.row.bookID)).sorted().first ?? candidates[0].row.bookID
        for candidate in candidates {
            records.update(BookmarkRow.self, id: candidate.id, deferred: true) { row in
                // フォルダの本はページの鍵も付け替える(PageKeyRelocation の型コメント)。
                if let key = row.pageKey.flatMap({ PageKeyRelocation.relocated($0, fromBookID: row.bookID, toBookID: book.id) }) {
                    row.pageKey = key
                }
                row.bookID = book.id
            }
        }
        records.flush()
        rebuildGroups()
        postChange(bookID: book.id, extra: ["oldBookID": oldBookID])
        return oldBookID
    }

    /// 付け替え漏れのページの鍵を直す(`PageKeyRelocation.repairs`。LayoutStore.repairStalePageKeys と対)。
    func repairStalePageKeys(forBookID bookID: String, currentPageKeys: [String]) {
        let rows = entries(forBookID: bookID)
        let repairs = PageKeyRelocation.repairs(
            forStaleKeys: rows.compactMap(\.row.pageKey), bookID: bookID, currentPageKeys: currentPageKeys
        )
        guard !repairs.isEmpty else { return }
        var changed = false
        for entry in rows {
            guard let key = entry.row.pageKey.flatMap({ repairs[$0] }) else { continue }
            records.update(BookmarkRow.self, id: entry.id, deferred: true) { $0.pageKey = key }
            changed = true
        }
        records.flush()
        // 行の増減も bookID の変化も無く、番号は本を開くときの resolveKeys が振り直す。以前は通知を出さなかったが(行は `@Model` で、
        // 開いている一覧は観察で変化を受けていた)、行が値になったので、一覧が古い値を持ち続けないよう知らせる(2026-12-14、段 2)。
        guard changed else { return }
        rebuildGroups()
        postChange(bookID: bookID)
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> { Set(records.all(BookmarkRow.self).map(\.row.bookID)) }

    /// アプリ自身が移した・名前を変えた本のブックマークを新しいパスへ付け替える(BookRelocationPlan の型コメント)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。窓口の
        // `rekeyBooks` も同じ規則で動かす組を決めるので、ここでは知らせに載せる組を求めるだけ(ページの鍵の書き換えも窓口が行う)。
        let moves = plan.moves(present: knownBookIDs)
        guard !moves.isEmpty else { return 0 }
        records.rekeyBooks(moves, in: [BookmarkRow.self])
        let relocated = moves.count
        rebuildGroups()
        NotificationCenter.default.post(
            name: .bookmarksDidChange, object: self,
            userInfo: [BookRelocationPlan.relocatedBookIDsUserInfoKey: BookRelocationPlan.relocatedBookIDs(moves)]
        )
        return relocated
    }

    /// ブックマークを「鍵で持つ」形へ揃え、番号を今の並びへ振り直す。
    /// **本を開いてページ一覧が確定した時点で、ブックマークを読むより先に呼ぶこと**
    /// (呼び出し元はViewerViewModelのinit/reloadBookmarks。あちらはBookmarkStoreを持たず、
    /// 同じ窓口から自分の本の行を読んで渡してくる)。**この計算を2か所に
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
    ///   (ViewerViewModel.reloadBookmarksの値の差し替え参照)。trueなら、変わった行を窓口へ
    ///   `deferred` で書く(呼び出し元が続けて `records.flush()` し、知らせる)。窓口に無い行(シークレットウインドウで
    ///   取り込んだ分)は書かない。
    /// - Returns: (ブックマークのID → 今の並びでの番号, DBに変更を加えたか)
    static func resolveKeys(
        for targets: [BookmarkRow], legacyOrderedKeys: [String], currentOrderedKeys: [String],
        persists: Bool, records: Records
    ) -> (resolved: [UUID: Int], didChange: Bool) {
        guard !targets.isEmpty else { return ([:], false) }
        var indexByKey: [String: Int] = [:]
        indexByKey.reserveCapacity(currentOrderedKeys.count)
        for (index, key) in currentOrderedKeys.enumerated() where indexByKey[key] == nil {
            indexByKey[key] = index
        }

        var resolved: [UUID: Int] = [:]
        var changedRows: [BookmarkRow] = []
        for bookmark in targets {
            var updated = bookmark
            let key: String?
            if let existing = bookmark.pageKey {
                key = existing
            } else if legacyOrderedKeys.indices.contains(bookmark.pageIndex) {
                key = legacyOrderedKeys[bookmark.pageIndex]
                updated.pageKey = key
            } else {
                key = nil
            }
            if let key, let newIndex = indexByKey[key] {
                resolved[bookmark.id] = newIndex
                updated.pageIndex = newIndex
            } else {
                resolved[bookmark.id] = bookmark.pageIndex
            }
            if persists, updated != bookmark { changedRows.append(updated) }
        }
        guard !changedRows.isEmpty else { return (resolved, false) }
        // 書く行を窓口の行から引く(渡された値の本ごとに 1 度)。窓口に無い行は飛ばす。
        var didChange = false
        for (bookID, rows) in Dictionary(grouping: changedRows, by: \.bookID) {
            let idsByBookmark = Dictionary(
                records.rows(BookmarkRow.self, bookID: bookID).map { ($0.row.id, $0.id) }, uniquingKeysWith: { first, _ in first }
            )
            for row in rows {
                guard let recordID = idsByBookmark[row.id] else { continue }
                records.update(BookmarkRow.self, id: recordID, deferred: true) { current in
                    current.pageKey = row.pageKey
                    current.pageIndex = row.pageIndex
                }
                didChange = true
            }
        }
        return (resolved, didChange)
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
        let targets = entries(forBookID: bookID).map(\.row)
        guard !targets.isEmpty else { return false }
        let legacy = targets.contains { $0.pageKey == nil } ? legacyOrderedKeys() : []
        let (_, didChange) = Self.resolveKeys(
            for: targets, legacyOrderedKeys: legacy, currentOrderedKeys: currentOrderedKeys, persists: true, records: records
        )
        guard didChange else { return false }
        records.flush()
        // 件数も updatedAt も変えない機械的な位置補正(「更新順」の並びを乱さない)。並びの基準になる番号が変わったので組み直す。
        rebuildGroups()
        postChange(bookID: bookID)
        return true
    }

    /// 指定したbookIDのブックマークを、現在のsortOptionに従って並べ替えて返す。
    /// (次/前のブックマークへジャンプする操作(ViewerViewModel.jumpToNextBookmark等)は
    /// 常にページ番号順で判定する必要があるため、そちらは影響を受けないViewerViewModel.bookmarks
    /// を直接使い続けている。ここで返す並びはあくまでこの編集画面の表示専用)。
    /// 行は窓口の本ごとの索引から引く(段 2。以前は #Predicate の不具合 ―― LayoutStore.pageOverrides(forBookID:) のコメント ――
    /// を避けて、全件から Swift 側で選んでいた)。
    func bookmarks(forBookID bookID: String) -> [BookmarkRow] {
        let fetched = entries(forBookID: bookID).map(\.row)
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
    ///   異なり、この関数は本を開いていない状態でも呼ばれる(BookmarkListView「+」ボタン、
    ///   一括リネームウインドウの表紙自動追加)ため、呼び出し元でURLを解決できた場合にだけ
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
        let isSamePage: (BookmarkRow) -> Bool = { existing in
            if let pageKey, let existingKey = existing.pageKey { return existingKey == pageKey }
            return existing.pageIndex == pageIndex
        }
        guard !entries(forBookID: bookID).contains(where: { isSamePage($0.row) }) else { return false }
        // 識別子は行ではなく記録へ(窓口 C)。記録は保存せず、続く行の追加の保存に乗る。
        ItemRecords(modelContext: modelContext).register(
            bookID, anchors: BookRowAnchors(fileNodeIdentifier: fileNodeIdentifier), owner: .bookmark
        )
        records.insert(BookmarkRow(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: name))
        rebuildGroups()
        postChange(bookID: bookID)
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
        fileNodeIdentifier: FileNodeIdentifier? = nil
    ) -> Int {
        guard !entries.isEmpty else { return 0 }
        var existingPageIndices = Set(bookmarks(forBookID: bookID).map(\.pageIndex))
        var insertedCount = 0
        for entry in entries {
            guard !existingPageIndices.contains(entry.pageIndex) else { continue }
            // 保存は最後の flush で 1 回(本 1 冊につき 1 回 ―― 上のコメント)。
            records.insert(
                BookmarkRow(bookID: bookID, pageIndex: entry.pageIndex, pageKey: entry.pageKey, name: entry.name), deferred: true
            )
            existingPageIndices.insert(entry.pageIndex)
            insertedCount += 1
        }
        guard insertedCount > 0 else { return 0 }
        // 識別子は行ではなく記録へ(窓口 C)。
        ItemRecords(modelContext: modelContext).register(
            bookID, anchors: BookRowAnchors(fileNodeIdentifier: fileNodeIdentifier), owner: .bookmark
        )
        records.flush()
        rebuildGroups()
        postChange(bookID: bookID)
        return insertedCount
    }

    /// ブックマークをリネームする。本が今開いているかどうかに関わらず直接SwiftDataを操作し、
    /// bookmarksDidChangeを投げてViewerViewModel側(その本が今開いていれば)にも反映させる。
    /// 名前の変更を、**保存する時点で id から引き直して**行う(2026-10-04 の監査 BE-10 = SP-14)。
    ///
    /// 名前の変更のシート・アラートは開いた時点のブックマークを持ったまま待つ。その間に別のウインドウで消されると、消えた行へ書いて
    /// 名前の変更が黙って失われ(実測。落ちはしなかった)、⌘Z で戻した後なら戻ったのは別のインスタンスなので新しい名前が届かなかった。
    /// id は削除の取り消しでも同じ値で作り直される(DataUndoStack)ので、引き直せば戻った行へ届く。
    /// - Returns: 名前を変えたか。false(もう無い)なら、呼び出し側が閉じて知らせる。
    @discardableResult
    func rename(bookmarkID: UUID, to newName: String) -> Bool {
        guard let current = currentEntries(ids: [bookmarkID])[bookmarkID] else { return false }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        records.update(BookmarkRow.self, id: current.id) { row in
            row.name = trimmed
            row.updatedAt = Date()
        }
        // 行の増減は無いが、groupsのlatestUpdatedAt(並び替えに使う)が変わるため組み直す。
        rebuildGroups()
        postChange(bookID: current.row.bookID)
        return true
    }

    /// 名前を変えようとしたブックマークがもう無かったときの知らせ(`rename(bookmarkID:to:)` が false)。
    static func renamedBookmarkGoneMessage(locale: Locale) -> String {
        String(localized: "The bookmark was deleted before the new name was saved.", language: locale)
    }

    /// 値で受けても、書くのは id から引き直した今の行(rename(bookmarkID:to:) と同じ)。
    func rename(_ bookmark: BookmarkRow, to newName: String) {
        rename(bookmarkID: bookmark.id, to: newName)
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
    /// つき1回にまとめる(空文字列だけのnewNameは無視する。rename(_:to:)と同じ挙動)。
    /// 戻り値: 実際にリネームできた件数。
    @discardableResult
    func renameBookmarks(bookID: String, renames: [(bookmark: BookmarkRow, newName: String)]) -> Int {
        guard !renames.isEmpty else { return 0 }
        let now = Date()
        // 書くのは id から引き直した今の行(シートが持つ値は古いことがある。もう無いものは飛ばす)。
        let current = currentEntries(ids: Set(renames.map(\.bookmark.id)))
        var changedCount = 0
        for (bookmark, newName) in renames {
            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let entry = current[bookmark.id] else { continue }
            records.update(BookmarkRow.self, id: entry.id, deferred: true) { row in
                row.name = trimmed
                row.updatedAt = now
            }
            changedCount += 1
        }
        guard changedCount > 0 else { return 0 }
        records.flush()
        rebuildGroups()
        postChange(bookID: bookID)
        return changedCount
    }

    /// ブックマークを削除する。rename(_:to:)と同じく、本が今開いているかどうかに関わらず
    /// 直接行を消す(id から引き直した今の行。もう無ければ何もしない)。
    func delete(_ bookmark: BookmarkRow) {
        deleteRecording([bookmark])
    }

    // MARK: - 取り消せる削除(2026-09-27、監査 34。DataUndoStack)

    /// ブックマークを消し、消す前の値を返す(取り消しで書き戻すため)。控えは渡された値ではなく、id から引き直した今の行
    /// (別のウインドウで名前が変わっていれば、変わった後の値を控える)。もう無いものは飛ばす。本ごとに保存と通知を 1 回にまとめる。
    @discardableResult
    func deleteRecording(_ bookmarks: [BookmarkRow]) -> [BookmarkRow] {
        let current = currentEntries(ids: Set(bookmarks.map(\.id)))
        // 渡された順で控える(重なった id は 1 つ)。
        var seen = Set<UUID>()
        let targets = bookmarks.compactMap { seen.insert($0.id).inserted ? current[$0.id] : nil }
        return deleteEntries(targets)
    }

    /// 1 冊分のブックマークをすべて消し、消す前の値を返す(`deleteAllBookmarks(forBookID:)` の取り消せる版)。
    @discardableResult
    func deleteAllBookmarksRecording(forBookID bookID: String) -> [BookmarkRow] {
        deleteEntries(entries(forBookID: bookID))
    }

    @discardableResult
    private func deleteEntries(_ targets: [(id: RecordID, row: BookmarkRow)]) -> [BookmarkRow] {
        guard !targets.isEmpty else { return [] }
        records.delete(targets.map(\.id))
        rebuildGroups()
        for bookID in Set(targets.map(\.row.bookID)) {
            postChange(bookID: bookID)
        }
        return targets.map(\.row)
    }

    /// 控えた値でブックマークを書き戻す。**同じページに今あるもの(消した後に足された・本を開いて目次から取り込み直された)は
    /// 足さない**(`addBookmark` の重複防止と同じ。ページの鍵があれば鍵で、無ければ番号で比べる)。書き戻した id を返す。
    /// 書き戻した行は控えと同じ id・日付を持つ(id を鍵に引く所 ―― `resolveKeys` やサイドパネルの一覧 ―― も元どおりに働く)。
    @discardableResult
    func restore(_ snapshots: [BookmarkRow]) -> [UUID] {
        guard !snapshots.isEmpty else { return [] }
        // 今ある行は書き戻しを始める前の姿で比べる(書き戻した行どうしは下の番号の比べ方だけ ―― 以前と同じ)。
        var existingByBookID: [String: [BookmarkRow]] = [:]
        for bookID in Set(snapshots.map(\.bookID)) {
            existingByBookID[bookID] = entries(forBookID: bookID).map(\.row)
        }
        var restoredByBookID: [String: [BookmarkRow]] = [:]
        for snapshot in snapshots {
            let existing = existingByBookID[snapshot.bookID] ?? []
            let taken = existing.contains { bookmark in
                bookmark.id == snapshot.id
                    || (snapshot.pageKey != nil && bookmark.pageKey == snapshot.pageKey)
                    || (snapshot.pageKey == nil && bookmark.pageIndex == snapshot.pageIndex)
            } || (restoredByBookID[snapshot.bookID] ?? []).contains { $0.pageIndex == snapshot.pageIndex }
            guard !taken else { continue }
            records.insert(snapshot, deferred: true)
            restoredByBookID[snapshot.bookID, default: []].append(snapshot)
        }
        guard !restoredByBookID.isEmpty else { return [] }
        records.flush()
        rebuildGroups()
        for bookID in restoredByBookID.keys {
            postChange(bookID: bookID)
        }
        return restoredByBookID.values.flatMap { $0.map(\.id) }
    }

    /// id で引いてもう一度消す(やり直し)。もう無いものは飛ばす。
    func delete(ids: Set<UUID>, bookIDs: Set<String>) {
        let targets = bookIDs.flatMap { entries(forBookID: $0) }.filter { ids.contains($0.row.id) }
        deleteEntries(targets)
    }

    /// 指定した1冊分のブックマークをすべて削除する。「ブックマーク・レイアウトの編集」
    /// ウインドウの4.4節「ブックマークを全削除」から呼ぶ。
    ///
    /// すべての本のブックマークを消す `deleteAllBookmarks()` は、呼び出し元が無かったので 2026-12-14 に消した(環境設定の
    /// 「リセット」はストアのファイルそのものを消す ―― ResetDataSettingsView)。
    func deleteAllBookmarks(forBookID bookID: String) {
        deleteEntries(entries(forBookID: bookID))
    }
}
