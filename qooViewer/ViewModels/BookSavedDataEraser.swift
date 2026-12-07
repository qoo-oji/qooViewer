import Foundation
import SwiftData

/// 本の記録したパスに在るフォルダが**本ではない**と確かめる材料(起動時の掃除 `NonBookFolderSweeper` が使う)。
///
/// 元は「本の実体があるか」の判定(本ごとの保存データを削除・メタデータの編集・メタデータ生成・起動後の見回りが使っていた)も
/// 持っていたが、2026-12-06(同定の共通化の段 3d)にすべて同定の記録の判定(`FileRecordStore.judgeForUse` /
/// `startAutomaticJudgement`)へ移し、ここには本かどうかの確かめだけが残った(同定の手続きではないので残す ―― 計画 §5)。
/// 「記録したパスに在るか」も段 9a から共通の判定(`FileJudgement.judge`)に任せる ―― 以前は 4 つの表の行のブックマークを集めて
/// 自分で解き、記録したパスと同じ場所かを自前の比べ方(`/private` を外す・リンクを解く `isSamePlace`)で見ていた。
/// メインアクターの外で確かめるので、材料は Sendable な値で持つ。
///
/// **範囲外(意図してこのまま)**: 段 9a までの `bookResult` は、記録したパスに在るフォルダが本でなくなっていれば「見つからない」と答え、
/// 掃除・メタデータの編集のウインドウに並べていた。共通の判定は在る物を「在る」と答えるので、今は次の起動の掃除(`NonBookFolderSweeper`)が
/// 消すまで「在る」と出る。本でなくなる(画像をすべて抜く)のはまれで、違うのは見せ方だけ(保存データを消すのは前からの起動時の掃除)なので、
/// 判定に本かどうかの確かめは戻さない(2026-12-07、PR #5 の振り分けの 11 回目。網羅表 B3 の F4 に既存の決まりとして足した)。
nonisolated struct BookExistenceProbe: Sendable {
    let bookID: String
    /// 同定の記録の判定の材料(記録の無い本は nil ―― パスだけで確かめる)。
    let record: FileJudgement.Probe?

    /// メインアクターで、同定の記録から材料を写す(値の写しを読むだけ。行の属性は読まない)。
    @MainActor
    static func make(bookID: String, records: FileRecordStore?) -> BookExistenceProbe {
        BookExistenceProbe(bookID: bookID, record: records?.probe(forPath: bookID))
    }

    /// 記録したパスにあるのが**本ではないフォルダ**(棚・中間のフォルダ・空のフォルダ)だと確かめられたか。起動時の掃除
    /// (`NonBookFolderSweeper`)が、これが true の本の保存データを消す。**確かめられないとき(無い・読めない・動いた・ゴミ箱の中・
    /// 未接続)は false** ―― 消すのは、その場所にあって中を読めて、本ではないと分かったフォルダだけ。**ブロッキングする**(FileIO の上で)。
    ///
    /// 記録が在ると答えた(綴り違いなら実体のパス)ときだけ中を読む。許可の外のフォルダは、記録のブックマークがその場所へ解ければ
    /// スコープを開けて読む(`StoredBookLocator.scopedURL`)。確かめられない(許可が無くパスを見られない)も同じく、ブックマークの
    /// スコープの中で読めたときだけ。
    func isNonBookFolderAtRecordedPath(context: FileJudgement.Context) -> Bool {
        guard let record else { return Self.isNonBookFolder(at: bookID) }
        let path: String
        switch FileJudgement.judge(record, context: context) {
        case .present, .unverifiable: path = record.path
        case .respelled(let canonical): path = canonical
        case .moved, .inTrash, .offline, .missing: return false
        }
        let url = StoredBookLocator.scopedURL(at: path, isDirectory: true, bookmark: record.bookmark)
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        return Self.isNonBookFolder(at: path)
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
