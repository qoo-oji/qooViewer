import Foundation
import SwiftData

/// 本の記録したパスに在るフォルダが**本ではない**と確かめる材料(起動時の掃除 `NonBookFolderSweeper` が使う)。
///
/// 元は「本の実体があるか」の判定(本ごとの保存データを削除・メタデータの編集・メタデータ生成・起動後の見回りが使っていた)も
/// 持っていたが、2026-12-06(同定の共通化の段 3d)にすべて同定の記録の判定(`FileRecordStore.judgeForUse` /
/// `startAutomaticJudgement`)へ移し、ここには本かどうかの確かめだけが残った(同定の手続きではないので残す ―― 計画 §5)。
/// メインアクターの外で確かめるので、材料は Sendable な値で持つ。
nonisolated struct BookExistenceProbe: Sendable {
    let bookID: String
    /// この本を指すセキュリティスコープ付きブックマークの候補(各ストアから集めた順)。
    let bookmarkCandidates: [Data]
    /// 環境設定「フォルダのアクセス権」で許可済みのフォルダ配下かどうか。
    let isPathCovered: Bool

    /// メインアクターで、ストアから材料を集める。
    @MainActor
    static func make(
        bookID: String, metadataStore: BookMetadataStore, layoutStore: LayoutStore, bookmarkStore: BookmarkStore,
        collectionStore: CollectionStore?, folderAccess: FolderAccessStore
    ) -> BookExistenceProbe {
        BookExistenceProbe(
            bookID: bookID,
            bookmarkCandidates: [
                metadataStore.metadata(forBookID: bookID)?.bookmarkData,
                layoutStore.bookLayoutSettings(forBookID: bookID)?.bookmarkData,
                bookmarkStore.anyBookmarkData(forBookID: bookID),
                // nil = コレクションの行を読まない(ライブラリ機能が OFF の間の、裏の仕事。MetadataGenerator)。
                collectionStore?.anyBookmarkData(forBookID: bookID),
            ].compactMap { $0 },
            isPathCovered: folderAccess.isPathCovered(URL(fileURLWithPath: bookID, isDirectory: false))
        )
    }

    /// 記録したパスにあるのが**本ではないフォルダ**(棚・中間のフォルダ・空のフォルダ)だと確かめられたか。起動時の掃除
    /// (`NonBookFolderSweeper`)が、これが true の本の保存データを消す。**確かめられないとき(無い・読めない・ブックマークが
    /// 別の場所を指す)は false** ―― 消すのは、その場所にあって中を読めて、本ではないと分かったフォルダだけ。
    func isNonBookFolderAtRecordedPath() -> Bool {
        for data in bookmarkCandidates {
            guard let url = BookmarkResolution.resolve(data) else { continue }
            guard Self.isSamePlace(recorded: bookID, resolved: url) else { return false }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            return Self.isNonBookFolder(at: url.path)
        }
        return Self.isNonBookFolder(at: bookID)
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

    /// ブックマークを解いた場所が、記録したパスと同じ場所か。記録したパスがシンボリックリンクを通っている(リンクの先のフォルダを
    /// 開いた本)ときは、解いた場所はリンクの先の実在のパスになるので、記録したパスのリンクも解いて比べる(2026-09-23 の 3 回目の
    /// 監査の低: 以前は「動いた」と数え、起動のたびに保存データを実在のパスへ付け替え、リンクから開くと戻す、を繰り返した)。
    /// **ファイルに触る**(リンクを解く)ので、ほかの確かめと同じくメインの外で呼ぶ。
    static func isSamePlace(recorded: String, resolved: URL) -> Bool {
        let resolvedPath = comparablePath(resolved.path)
        if comparablePath(recorded) == resolvedPath { return true }
        return comparablePath(URL(fileURLWithPath: recorded).resolvingSymlinksInPath().path) == resolvedPath
    }

    /// パスの比べ方を揃える(`/private` の有無と Unicode の正規化。standardizedFileURL の `/private` は実在に左右される)。
    /// 「ブックマークが記録と別の場所を指しているか」の判定に使う(ここと CollectionStore の実在確認)。
    static func comparablePath(_ path: String) -> String {
        var path = path.precomposedStringWithCanonicalMapping
        if path.hasPrefix("/private/") { path.removeFirst("/private".count) }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }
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
