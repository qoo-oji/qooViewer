import Foundation
import SwiftData

/// 本の実体があるかを確かめる材料と、その判定(「本ごとの保存データを削除」ウインドウとメタデータの編集ウインドウが使う)。
///
/// 元は LibraryCleanupViewModel の中にあった(2026-09-21、メタデータの編集ウインドウの「実体の無い本の削除」で同じ判定が
/// 要るので切り出した)。判定の順序と理由は `evaluate` のコメント。メインアクターの外で判定するので、材料は Sendable な値で持つ。
nonisolated struct BookExistenceProbe: Sendable {
    enum Result: Sendable, Equatable {
        case exists
        case missing
        /// アクセス権が無く判定できない(外付けボリュームが未接続の場合などもここに入る)。
        case unknown
    }

    let bookID: String
    /// この本を指すセキュリティスコープ付きブックマークの候補(項目ごとの記録 ―― 窓口 C ―― のもの。以前は 4 つのストアの行の写し)。
    let bookmarkCandidates: [Data]
    /// 環境設定「フォルダのアクセス権」で許可済みのフォルダ配下かどうか。
    let isPathCovered: Bool
    /// 記録したボリューム(記録のファイルノード識別子の UUID)。そのボリュームが繋がっていなければ「分からない」と答え、記録したパスに
    /// 触らない(2026-12-13 のレビューの M3。以前は渡しておらず、繋がっていない外付けの本も、同じパスに今ある別のボリュームを見た ――
    /// 別のディスクが同じ名前で付いていると、そこにある別の物を「ある」と答ええた)。ネットワークボリュームの本は UUID を照らさない
    /// (`ItemStatus.isVolumeConnected`)。
    var volumeUUID: String? = nil

    /// メインアクターで、記録(窓口 C)から材料を集める(何冊でも 1 回の問い合わせ)。
    @MainActor
    static func make(
        bookIDs: some Sequence<String>, records: ItemRecords, folderAccess: FolderAccessStore
    ) -> [BookExistenceProbe] {
        let bookIDs = Array(bookIDs)
        let anchors = records.anchorsNow(for: bookIDs)
        return bookIDs.map { bookID in
            BookExistenceProbe(
                bookID: bookID,
                bookmarkCandidates: [anchors[bookID]?.bookmarkData].compactMap { $0 },
                isPathCovered: folderAccess.isPathCovered(URL(fileURLWithPath: bookID, isDirectory: false)),
                volumeUUID: anchors[bookID]?.fileNodeIdentifier?.volumeUUID
            )
        }
    }

    /// 元のファイル/フォルダが今も存在するかどうかを判定する。**ブロッキングする**(ブックマークの解決は、未接続の
    /// 外付け/ネットワークボリュームを指していると秒単位で止まる)ので、メインアクターの外で呼ぶ。
    ///
    /// 判定の順序:
    /// 1. いずれかのストアが持つセキュリティスコープ付きブックマークからURLを解決できるなら、
    ///    それを開いて確認する(最も確実。環境設定「フォルダのアクセス権」でフォルダを許可していなくても判定できる)。
    /// 2. 解決できない場合でも、環境設定「フォルダのアクセス権」で許可済みのフォルダ配下のパスなら、
    ///    素のパスに対する存在確認の結果をそのまま信用してよい。
    /// 3. どちらでもない場合、存在確認が成功すれば存在する(見えている以上は確実)。
    ///    失敗した場合は「無い」のか「アクセス権が無くて見えない」のか区別できないため、
    ///    `.unknown` として扱う(誤って「消えた」と表示して削除を促さないため)。
    ///
    /// 場所の割り出しは窓口 C(`ItemStatus.judge`)。ここはその答えを上の順序の扱いへ写すだけ(ゴミ箱の中まで追った本も、以前どおり
    /// 「ある」に数える)。
    ///
    /// 何冊も続けて確かめるときは `volumes` を 1 つ作って渡す(マウント表とボリュームの UUID を 1 冊ごとに読み直さない)。ほかの確かめも同じ。
    func evaluate(volumes: ItemStatus.Volumes = .current()) -> Result {
        switch status(volumes) {
        case .present, .inTrash, .undetermined(_?): return .exists
        // ブックマークが無いと言った(指す先が無い・ブックマーク自体がそう答えた)。
        case .absent where hasBookmark: return .missing
        // 記録したパスだけで見たときは、見えないのが「無い」からか「アクセス権が無い」からかは、許可済みのフォルダの中でしか区別
        // できない(以前どおり)。
        case .absent, .noPermission, .undetermined(nil):
            return isPathCovered && !isOnAnUnmountedVolume(volumes) ? .missing : .unknown
        case .volumeNotConnected, .notResponding: return .unknown
        }
    }

    /// 窓口 C の判定(**ブロッキングする**)。手がかりは記録のブックマーク 1 つと、記録したパス。
    private func status(_ volumes: ItemStatus.Volumes) -> ItemStatus {
        ItemStatus.judge(.init(recordedPath: bookID, bookmark: bookmarkCandidates.first, volumeUUID: volumeUUID), volumes: volumes)
    }

    private var hasBookmark: Bool { !bookmarkCandidates.isEmpty }

    /// ブックマークが届いた先(ゴミ箱の外で在る)のスコープを開いたまま `body` を回す。
    private static func withinScope<T>(of url: URL, _ body: () -> T) -> T {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        return body()
    }

    /// 記録したパスが、いま繋がっていないボリュームの上か。そこでは許可済みのフォルダの中でも「無い」と言えない ――
    /// ブックマークは繋ぎに行かずに失敗する(BookmarkResolution)し、以前は繋ぎに行って失敗していた(NAS の電源が落ちて
    /// いると、許可済みの共有の本が「実体の無い本」に数えられた)。マウントの一覧だけを見て、パスには触らない。
    private func isOnAnUnmountedVolume(_ volumes: ItemStatus.Volumes) -> Bool {
        volumes.mounts.isOnAnUnmountedVolume(URL(fileURLWithPath: bookID, isDirectory: false))
    }

    /// **記録したパス(`bookID`)に今**、本があるか。メタデータの編集ウインドウが使う(本をパスで並べ、パスで登録するため)。
    ///
    /// `evaluate()` との違いは 2 つ:
    /// - ブックマークはアプリの外での移動・改名を追うので、解決した場所が `bookID` と違えば「無い」(古いパスには無い)。
    ///   `evaluate()` はここで「ある」と答え、改名した本の古いパスがメタデータの編集に並び続けた(2026-09-22、利用者の報告)。
    /// - フォルダは、それ自体で 1 冊のとき(画像フォルダ。`ShelfFolderResolver.isSingleBookFolder`)だけ「ある」。棚(本が
    ///   並んでいるだけのフォルダ)や中間フォルダは本ではないので「無い」にする(棚を 1 冊として開いていた頃の古い読書位置が残っている)。
    func evaluateAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> Result {
        locateAtRecordedPath(volumes: volumes).result
    }

    /// `evaluateAtRecordedPath` に加えて、ブックマークが別の場所(アプリの外での移動・改名の先)を指し、そこに本があれば
    /// そのパス(`movedTo`)。呼び出し側は保存データをそこへ付け替える(`BookRecordRelocator`)。
    func locateAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> (result: Result, movedTo: String?) {
        switch status(volumes) {
        case .present(let url):
            return Self.withinScope(of: url) {
                let result = Self.bookResult(at: url.path)
                guard Self.isSamePlace(recorded: bookID, resolved: url) else {
                    return (.missing, result == .exists ? url.path : nil)
                }
                return (result, nil)
            }
        case .inTrash:
            // ゴミ箱へ移った本は「無い」(BookLocationResolver と同じ決まり)。ブックマークはゴミ箱の中まで追うので、ここで
            // 弾かないと保存データがゴミ箱の中のパスへ付け替えられた(2026-09-22 の監査)。
            return (.missing, nil)
        case .absent where hasBookmark:
            // ブックマークが無いと言った(指す先が無い・ブックマーク自体がそう答えた)。
            return (.missing, nil)
        case .volumeNotConnected, .notResponding:
            // 記録したボリュームが繋がっていない・応答しない: 記録したパスには触らない(2026-12-13 のレビューの M3。以前はここでも
            // 記録したパスを読み、繋がっていないボリュームの本はその下で「分からない」へ落ちていた ―― 答えは同じで、触らないだけ)。
            return (.unknown, nil)
        case .absent, .noPermission, .undetermined:
            break
        }
        let result = Self.bookResult(at: bookID)
        if result != .missing { return (result, nil) }
        // 見えないのが「無い」からか「アクセス権が無い」からかは、許可済みのフォルダの中でしか区別できない(evaluate と同じ)。
        return (FileManager.default.fileExists(atPath: bookID) || (isPathCovered && !isOnAnUnmountedVolume(volumes)) ? .missing : .unknown, nil)
    }

    /// `locateAtRecordedPath().movedTo` だけを求める(起動後のアプリの外での移動の追従。ExternalMoveSweeper)。
    ///
    /// 答えは同じだが、ブックマークが**記録どおりの場所**を指す本(動いていない本 ―― ほとんど全部)では、そこに本があるかの
    /// 確かめ(`bookResult`。フォルダなら中を読み、子フォルダも読む)をしない(2026-09-25 の監査)。`movedTo` はその答えに
    /// 関わらず nil なのに、以前は起動のたびに知っている本の全冊ぶん、フォルダの本の中を読んでいた。
    func movedDestination(volumes: ItemStatus.Volumes = .current()) -> String? {
        // ゴミ箱の中へ移った本は付け替えない(locateAtRecordedPath と同じ)。在るかの判定は窓口 C。
        guard hasBookmark, case .present(let url) = status(volumes) else { return nil }
        guard !Self.isSamePlace(recorded: bookID, resolved: url) else { return nil }
        return Self.withinScope(of: url) { Self.bookResult(at: url.path) == .exists ? url.path : nil }
    }

    /// 記録したパスにあるのが**本ではないフォルダ**(棚・中間のフォルダ・空のフォルダ)だと確かめられたか。起動時の掃除
    /// (`NonBookFolderSweeper`)が、これが true の本の保存データを消す。**確かめられないとき(無い・読めない・ブックマークが
    /// 別の場所を指す)は false** ―― 消すのは、その場所にあって中を読めて、本ではないと分かったフォルダだけ。
    func isNonBookFolderAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> Bool {
        switch status(volumes) {
        case .present(let url):
            guard Self.isSamePlace(recorded: bookID, resolved: url) else { return false }
            return Self.withinScope(of: url) { Self.isNonBookFolder(at: url.path) }
        case .inTrash, .absent, .volumeNotConnected, .notResponding, .noPermission, .undetermined:
            // `.undetermined(url)`(ブックマークが使えない・指す先が無いのに、記録したパスに何かある)も false(2026-12-13 のレビューの L1)。
            // ブックマークがどこを指していたかは答えに無く、別の場所へ解けた本(`main` はそこで false)と見分けられない ―― 保存データ一式を
            // 消す根拠なので、確かめられない側へ倒す(FIX-18)。
            return false
        }
    }

    /// `path` が**本ではないと確かめられた**フォルダか(起動時の掃除が保存データ一式を消す根拠。`isNonBookFolderAtRecordedPath`)。
    ///
    /// 「本ではない」と言い切るのは、次のどちらかを**読み切って**確かめたときだけ(2026-09-23 の 3 回目の監査の中 2)。
    /// - 直下に画像が無く、書庫・PDF・EPUB が直下にある(本の並んだ棚。`ShelfFolderResolver.isSingleBookFolder` もこれを本としない)。
    /// - 直下に画像も本のファイルも無く、子フォルダがあり、**子フォルダをすべて読めて**、どれの直下にも画像が無い(中間のフォルダ)。
    ///
    /// それ以外(読めない・空・画像を外に出して `Icon\r` や説明の文書だけが残ったフォルダ・子フォルダが 1 つでも読めない・パッケージや
    /// 保護下の場所の子フォルダがある)は「分からない」として false。以前は `isSingleBookFolder` の false をそのまま使っていたが、
    /// あちらは列挙の失敗を「画像が無い」と答えるので、章のフォルダが 1 つ読めないだけ(同期の途中・クラウドのフォルダ・権限)で章ごとに
    /// 画像を分けた本(規則 2)を棚と取り違え、保存データ一式(コレクションの所属・ブックマーク・ロック)を消しえた。
    static func isNonBookFolder(at path: String) -> Bool {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path)
        else { return false }
        var subfolders: [URL] = []
        var holdsBookFiles = false
        for name in names where !name.hasPrefix(".") {
            if isImageFile(name) { return false }
            let child = folder.appendingPathComponent(name)
            var childIsDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &childIsDirectory) else { continue }
            if childIsDirectory.boolValue {
                subfolders.append(child)
            } else if isArchiveFile(name) || isPDFFile(name) || isEpubFile(name) {
                holdsBookFiles = true
            }
        }
        if holdsBookFiles { return true }
        guard !subfolders.isEmpty else { return false }
        for subfolder in subfolders {
            // パッケージ(.app など)と、読むと確認のダイアログが出る保護下の場所の子は、中を確かめられない。
            guard (try? subfolder.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true,
                  DirectoryProbe.mayReadChild(subfolder, of: folder),
                  let children = try? FileManager.default.contentsOfDirectory(atPath: subfolder.path)
            else { return false }
            if children.contains(where: { !$0.hasPrefix(".") && isImageFile($0) }) { return false }
        }
        return true
    }

    /// `path` にあるものが本か。無ければ `.missing`、本でないフォルダも `.missing`、中を読めないフォルダは `.unknown`。
    private static func bookResult(at path: String) -> Result {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return .missing }
        guard isDirectory.boolValue else { return .exists }
        if isNonBookFolder(at: path) { return .missing }
        return ShelfFolderResolver.isSingleBookFolder(URL(fileURLWithPath: path, isDirectory: true)) ? .exists : .unknown
    }

    /// ブックマークを解いた場所が、記録したパスと同じ場所か。記録したパスがシンボリックリンクを通っている(リンクの先のフォルダを
    /// 開いた本)ときは、解いた場所はリンクの先の実在のパスになるので、記録したパスのリンクも解いて比べる(2026-09-23 の 3 回目の
    /// 監査の低: 以前は「動いた」と数え、起動のたびに保存データを実在のパスへ付け替え、リンクから開くと戻す、を繰り返した)。
    /// **ファイルに触る**(リンクを解く)ので、ほかの確かめと同じくメインの外で呼ぶ。
    static func isSamePlace(recorded: String, resolved: URL) -> Bool {
        let resolvedKey = PlaceKey(resolved)
        if PlaceKey(path: recorded) == resolvedKey { return true }
        return PlaceKey(ItemFacts.resolvingLinks(URL(filePath: recorded)).reached) == resolvedKey
    }

    // パスの比べ方(`/private` の有無と Unicode の正規化。standardizedFileURL の `/private` は実在に左右される)は、共通部品の
    // `PlaceKey` が引き取った(2026-12-13)。ここにあった `comparablePath` は `/private` を**すべて**外していたが(正しくない同値。
    // `/private` の下に var・tmp・etc 以外で本が置かれる場所は無い)、データ側の頭は外していなかった。
}

/// 本に関する保存データを、種類を問わずすべて削除する(コレクション・ブックマーク・レイアウト・メタデータ・
/// 読書履歴)。「本ごとの保存データを削除」ウインドウとメタデータの編集ウインドウの右クリックが使う。
///
/// 読書履歴(BookReadingState)まで消すのは、これを残すと「メタデータの編集」ウインドウにも掃除のウインドウにも、
/// その本の行が出続けてしまうため(LibraryCleanupViewModel.deleteAllData のコメント)。
@MainActor
struct BookSavedDataEraser {
    let collectionStore: CollectionStore
    let bookmarkStore: BookmarkStore
    let layoutStore: LayoutStore
    let metadataStore: BookMetadataStore
    let modelContext: ModelContext
    /// 消す本のページ一覧を一緒に消すキャッシュ。既定はアプリのもの、テストの中では nil(共有のキャッシュに触らない)。
    /// 消えることを確かめるテストは一時フォルダのもの(BookDiskCaches(directory:))を渡す。
    var pageListCache: BookPageListCache? = Self.defaultPageListCache

    static var defaultPageListCache: BookPageListCache? {
        RuntimeEnvironment.isRunningTests ? nil : .shared
    }

    /// - Returns: ページ一覧のキャッシュを消している裏の仕事(キャッシュを持たないときは nil)。呼び出し側は待たなくてよい。
    @discardableResult
    func deleteAllData(forBookIDs bookIDs: [String]) -> Task<Void, Never>? {
        // コレクションの登録はまとめて外す(1 冊ずつだと 1 冊ごとに全登録を取り直した。CollectionStore.removeItems(forBookIDs:))。
        collectionStore.removeItems(forBookIDs: bookIDs)
        for bookID in bookIDs {
            bookmarkStore.deleteAllBookmarks(forBookID: bookID)
            // 行ごと(コレクション表紙なども)。この操作は「その本の保存データをすべて消す」(LayoutStore.deleteLayoutRow)。
            layoutStore.deleteLayoutRow(forBookID: bookID)
            metadataStore.delete(forBookID: bookID)
        }
        // 読書履歴だけは、本ごとではなく最後にまとめて消す(deleteReadingStates 参照)。
        deleteReadingStates(forBookIDs: Set(bookIDs))
        // ページ一覧のキャッシュ(本のパスとページ名を持つ)も消す(2026-09-22 の監査)。テストの中では共有のキャッシュに触らない
        // (`pageListCache` の既定)。
        guard let pageListCache else { return nil }
        return Task { await pageListCache.remove(forBookIDs: bookIDs) }
    }

    /// 読書履歴の削除。BookReadingStateは専用のストアクラスを持たず(ViewerViewModelが直接
    /// ModelContextを操作している)、ここでも同じくModelContext経由で削除する。
    ///
    /// #Predicateによる絞り込みフェッチは使わず、全件フェッチしてSwift側で選別する
    /// (LayoutStore.bookLayoutSettings(forBookID:)のコメントと同じ理由: 絞り込みフェッチが
    /// 誤って0件を返す事象を踏んでいるため、このプロジェクトでは一貫して避けている)。
    ///
    /// 全件フェッチが必要という制約があるからこそ、本1冊ごとではなく**まとめて**受け取る
    /// (1冊ごとに呼ぶと、N冊消すと全件フェッチとsave()がN回ずつ走る)。
    private func deleteReadingStates(forBookIDs bookIDs: Set<String>) {
        guard !bookIDs.isEmpty else { return }
        let states = (try? modelContext.fetch(FetchDescriptor<BookReadingState>())) ?? []
        let matched = states.filter { bookIDs.contains($0.bookID) }
        guard !matched.isEmpty else { return }
        for state in matched {
            modelContext.delete(state)
        }
        try? modelContext.save()
        // 消した本を今開いているウインドウがあれば、そのViewerViewModelは削除済みの行を
        // 握ったまま(同じModelContextなので同じオブジェクト)。以後そこへ書かせない
        // (Notification.Name.bookReadingStatesDidDeleteのコメント参照。監査で指摘)。
        NotificationCenter.default.post(
            name: .bookReadingStatesDidDelete, object: nil,
            userInfo: [BookReadingStateDeletionNotification.bookIDsUserInfoKey: Set(matched.map(\.bookID))]
        )
    }
}
