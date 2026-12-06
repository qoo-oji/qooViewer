import Foundation
import SwiftData

/// **行の手がかりの列を、同定の記録へ写してから消す**(2026-12-06、同定の共通化の段 9b。計画 docs/plans/file-identity-plan-2026-12-06.md §11、
/// 作業表 docs/plans/file-identity-stage9-worktable-2026-12-06.md §6 ―― 利用者が手順と状態の表に合意)。
///
/// ■ なぜストアを開く前か
/// 世代 9 のモデルには手がかりの列(4 つの表の `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`、
/// `BookCollection.autoFolderVolume`、`BookLayoutSettings.externalCoverBookmarkData`)が無い。SwiftData は、列の無い定義でストアを
/// 開いた時点で(アプリのコードが動く前に)値を捨てるので、写すにはその前に**列のある定義**で開く必要がある。そこで、
/// `QooViewerApp.modelContainer` がいつもの定義で開く前に、ここで**中間の定義**(`Bridge`)で開いて写し、保存して手放す。
/// 次にいつもの定義で開いたときに列が消える。版を 2 つに分けずに済み、版を飛ばして更新した人も取りこぼさない。
///
/// ■ 状態の表(作業表 §6)
/// | ストア | すること |
/// |---|---|
/// | 無い・世代 9 以降 | 何もしない |
/// | それより前の世代(番人の表に無い 1.55 より前を含む)、または中間の定義(写して保存した後、いつもの定義で開く前に落ちた) | 中間の
/// 定義で開いて写す。何度走っても同じ結果 |
/// | 新しいアプリのストア(番人 `StoreSchemaGuard` が `.newerStore` と答える。「それでも開く」を選んでも) | 何もしない |
/// | 開けない・保存できない | 記録に残して何もしない(いつもの定義で開く ―― 手がかりは捨てられる。本を開き直せば記録ができる) |
///
/// ■ 中間の定義は凍結する
/// `Bridge` = 世代 8 のモデル 10 個の写し + `BookLayoutSettings.externalCoverPath`(世代 9 で足した列)。**今後モデルを変えても
/// 書き換えない** ―― 古い世代のストアは、まずこの定義へ軽量マイグレーションされ、写した後でいつもの定義へ移る。写し間違いは
/// `StoreHintMigrationTests` が捕まえる(`externalCoverPath` を除いた指紋が世代 8 の指紋と一致すること)。クラス名はエンティティ名
/// そのものなので、名前空間の中で同じ名前を使う(テストの `SchemaSnapshot_1_54` と同じ形)。既定値の式は版の指紋に入らないが、
/// 古いストアからの移行で使われるので、世代 8 と同じ値にしてある。
///
/// ■ コスト
/// 起動時にメインで同期に走る(SwiftData の移行と同じ場所)。一度きり。4 つの表を 1 回ずつ読み、記録を 1 冊 1 行足し、保存は 1 回
/// (`StoreHintMigrationTests` が 2 万行で所要の上限を見る)。ファイルには触らない(表紙の画像のパスはブックマークの中身から読む)。
enum StoreHintMigration {
    /// 手がかりの列を持つ最後の世代(`StoreSchemaGuard.generations` の 8)。これ以下の世代のストアが写す対象。
    static let lastGenerationWithRowHints = 8

    /// 中間の定義のモデル(並びは `QooViewerApp.modelTypes` と同じ)。
    static let bridgeTypes: [any PersistentModel.Type] = [
        Bridge.BookReadingState.self, Bridge.Bookmark.self,
        Bridge.BookLayoutSettings.self, Bridge.PageLayoutOverride.self, Bridge.PageRotationOverride.self, Bridge.BookMetadata.self,
        Bridge.BookLibrary.self, Bridge.BookCollection.self, Bridge.CollectionItem.self,
        Bridge.FileRecord.self,
    ]

    /// 中間の定義の指紋(`StoreSchemaGuard.fingerprint`)。
    static var bridgeFingerprint: String {
        StoreSchemaGuard.fingerprint(of: StoreSchemaGuard.currentHashes(for: bridgeTypes))
    }

    /// このストアから写すか(状態の表)。**番人が開いてよいと答え(`.proceed`)、世代 9 以降でない**ストアだけ。ストアが無い・読めない
    /// ときは nil で、写さない。
    ///
    /// 作業表 §6 の最初の案は「指紋が世代 1〜8 か中間の定義のときだけ」で、番人の表に無い 1.55 より前のストアは写さなかった。実装の
    /// 途中で、1.55 より前のストアこそ 2026-09-11 のカバーの分離の移行(`LayoutStore.migrateCoverSeparation`)が外部のカバーを
    /// 引き取る相手だと分かり(StorePersistenceTests の 1.54 からの更新)、番人が通すストアはすべて写すことにした。番人が通すストアは、
    /// どのみちこのアプリのいつもの定義へ軽量マイグレーションされるので、先に中間の定義で開いても、失われる物は増えない。
    static func shouldRun(storeHashes: [String: Data]?, currentHashes: [String: Data], recordedGeneration: Int?) -> Bool {
        guard let storeHashes, storeHashes != currentHashes else { return false }
        guard StoreSchemaGuard.verdict(storeHashes: storeHashes, currentHashes: currentHashes,
                                       recordedGeneration: recordedGeneration) == .proceed else { return false }
        let fingerprint = StoreSchemaGuard.fingerprint(of: storeHashes)
        return !StoreSchemaGuard.generations.contains { $0.key > lastGenerationWithRowHints && $0.value == fingerprint }
    }

    /// 写した結果(記録に残す・テストが読む)。
    struct Outcome: Equatable {
        /// 写す対象のストアだったか。
        var ran = false
        /// 作った同定の記録の数(本と表紙の画像)。
        var records = 0
        /// パスへ移した外部の表紙の画像の数。
        var covers = 0
        /// 開けなかった・保存できなかった(写さずに進んだ)。
        var failed = false
    }

    /// 起動時の入口(`QooViewerApp.modelContainer` が、いつもの定義で開く前に呼ぶ)。写す対象でなければ何もしない。
    ///
    /// - Parameters:
    ///   - currentTypes: いつもの定義(nil = `QooViewerApp.modelTypes`。番人の判定に使う。既定値の式に書くとアクターの外から
    ///     読む形になり、警告になる)。
    ///   - recordedGeneration: 番人の世代の記録(アプリは `UserDefaults.standard` から。テストは自分の値を渡す)。
    @discardableResult
    static func runIfNeeded(
        storeURL: URL, currentTypes: [any PersistentModel.Type]? = nil, recordedGeneration: Int?
    ) -> Outcome {
        guard shouldRun(storeHashes: StoreSchemaGuard.storeHashes(at: storeURL),
                        currentHashes: StoreSchemaGuard.currentHashes(for: currentTypes ?? QooViewerApp.modelTypes),
                        recordedGeneration: recordedGeneration) else { return Outcome() }
        var outcome = Outcome(ran: true)
        do {
            // コンテナはこの関数の中だけで持つ(戻るときに手放す ―― 次にいつもの定義で同じストアを開くため)。
            let schema = Schema(bridgeTypes)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: storeURL)])
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let copied = try copyHints(in: context)
            outcome.records = copied.records
            outcome.covers = copied.covers
            if context.hasChanges { try context.save() }
        } catch {
            outcome.failed = true
            NSLog("%@", "qooViewer: copying row hints into file records failed; opening the store without them: \(error)")
        }
        NSLog("%@", "qooViewer: row hints copied records=\(outcome.records) covers=\(outcome.covers) failed=\(outcome.failed)")
        return outcome
    }

    private struct Clue {
        var isDirectory: Bool
        var bookmark: Data?
        var node: (inode: Int64, uuid: String)?
    }

    /// 写しの本体(中間の定義の文脈の上。テストも直接呼ぶ)。保存はしない。
    ///
    /// - 本: パスごとに、ブックマークはコレクション → レイアウト → メタデータ → ブックマークの行の順で最初のもの、inode + UUID は
    ///   両方を持つ最初の行(段 1 の写し取りと同じ順)。**手がかりを 1 つも持たない本には記録を作らない**(仕様 §1)。
    /// - 外部の表紙の画像: ブックマークの中身からパスを読み(ファイルに触らない)、`externalCoverPath` へ書き、画像の記録も作る。
    /// - 同じパスの記録が既に在れば飛ばす(何度走っても同じ結果)。デバイス番号・`autoFolderVolume` は写さない(記録は使わない)。
    static func copyHints(in context: ModelContext) throws -> (records: Int, covers: Int) {
        let existing = Set(try context.fetch(FetchDescriptor<Bridge.FileRecord>()).map { MountTable.normalized($0.path) })
        var clues: [String: Clue] = [:]
        func add(_ path: String, isDirectory: Bool, bookmark: Data?, inode: Int64?, uuid: String?) {
            let path = MountTable.normalized(path)
            guard !path.isEmpty else { return }
            var clue = clues[path] ?? Clue(isDirectory: isDirectory)
            if clue.bookmark == nil, let bookmark, !bookmark.isEmpty { clue.bookmark = bookmark }
            if clue.node == nil, let inode, let uuid { clue.node = (inode, uuid) }
            clues[path] = clue
        }
        func addBook(_ bookID: String, bookmark: Data?, inode: Int64?, uuid: String?) {
            // ファイルに触らずに種類を決める: 書庫・PDF・EPUB の拡張子でなければフォルダの本(BookFileName の決まり)。
            add(bookID, isDirectory: BookFileName.bookExtension(forBookID: bookID).isEmpty, bookmark: bookmark, inode: inode, uuid: uuid)
        }
        for item in try context.fetch(FetchDescriptor<Bridge.CollectionItem>()) {
            addBook(item.bookID, bookmark: item.bookmarkData, inode: item.inodeNumber, uuid: item.volumeUUID)
        }
        var covers = 0
        for row in try context.fetch(FetchDescriptor<Bridge.BookLayoutSettings>()) {
            addBook(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
            if row.externalCoverPath == nil, let data = row.externalCoverBookmarkData, let path = pathRecorded(in: data) {
                row.externalCoverPath = path
                add(path, isDirectory: false, bookmark: data, inode: nil, uuid: nil)
                covers += 1
            }
        }
        for row in try context.fetch(FetchDescriptor<Bridge.BookMetadata>()) {
            addBook(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
        }
        for row in try context.fetch(FetchDescriptor<Bridge.Bookmark>()) {
            addBook(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
        }
        var records = 0
        let now = Date()
        for (path, clue) in clues.sorted(by: { $0.key < $1.key })
        where !existing.contains(path) && (clue.bookmark != nil || clue.node != nil) {
            context.insert(Bridge.FileRecord(
                path: path, bookmarkData: clue.bookmark, inodeNumber: clue.node?.inode, volumeUUID: clue.node?.uuid,
                isDirectory: clue.isDirectory, updatedAt: now))
            records += 1
        }
        return (records, covers)
    }

    /// ブックマークが覚えているパス(**ファイルに触らない** ―― ブックマークの中身を読むだけ。取り外したボリュームの物でも読める)。
    static func pathRecorded(in bookmark: Data) -> String? {
        guard let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path, !path.isEmpty else { return nil }
        return MountTable.normalized(path)
    }

    // MARK: - 中間の定義(凍結。書き換えない)

    /// 世代 8 のモデルの写し + `BookLayoutSettings.externalCoverPath`。保存される属性とリレーションだけ。
    enum Bridge {
        @Model final class BookReadingState {
            var bookID: String
            var lastPageIndex: Int
            var lastPageKey: String?
            var displayModeRaw: String
            var readingDirectionRaw: String
            var scalingModeRaw: String = ScalingMode.fitToScreen.rawValue
            var updatedAt: Date
            var recordedPageCount: Int?
            var recordedSourceModificationDate: Date?
            var recordedSourceFileSize: Int64?
            var isAtLastPage: Bool = false

            init(bookID: String) {
                self.bookID = bookID
                lastPageIndex = 0
                displayModeRaw = ""
                readingDirectionRaw = ""
                updatedAt = Date()
            }
        }

        @Model final class Bookmark {
            var id: UUID
            var bookID: String
            var pageIndex: Int
            var pageKey: String?
            var name: String
            var createdAt: Date
            var bookmarkData: Data?
            var updatedAt: Date = Date()
            var isEpubDerived: Bool = false
            var inodeNumber: Int64?
            var volumeDeviceNumber: Int64?
            var volumeUUID: String?

            init(bookID: String, pageIndex: Int, name: String, bookmarkData: Data? = nil) {
                id = UUID()
                self.bookID = bookID
                self.pageIndex = pageIndex
                self.name = name
                self.bookmarkData = bookmarkData
                createdAt = Date()
            }
        }

        @Model final class BookLayoutSettings {
            var bookID: String
            var readingDirectionOverrideRaw: String?
            var forcedDisplayModeRaw: String?
            var pageOrderOverrideJSON: String?
            var hasEpubLayoutLock: Bool = false
            var didImportSourceLayout: Bool = false
            var recordedPageCount: Int?
            var recordedSourceModificationDate: Date?
            var recordedSourceFileSize: Int64?
            var bookmarkData: Data?
            var coverPageKey: String?
            var coverPageDisplayName: String?
            var externalCoverBookmarkData: Data?
            var externalCoverFileName: String?
            /// 世代 9 で足した列(外部の表紙の画像のパス。同定の記録の鍵)。
            var externalCoverPath: String?
            var shelfCoverPageKey: String?
            var shelfCoverPageDisplayName: String?
            var shelfCoverImageFileName: String?
            var coverCropAnchorRaw: String?
            var contrastCorrectionEnabled: Bool = false
            var updatedAt: Date = Date()
            var inodeNumber: Int64?
            var volumeDeviceNumber: Int64?
            var volumeUUID: String?

            init(bookID: String) {
                self.bookID = bookID
            }
        }

        @Model final class PageLayoutOverride {
            var compositeKey: String
            var bookID: String
            var pageKey: String
            var stateRaw: String
            var updatedAt: Date = Date()

            init(bookID: String, pageKey: String, stateRaw: String) {
                compositeKey = bookID + "\u{0}" + pageKey
                self.bookID = bookID
                self.pageKey = pageKey
                self.stateRaw = stateRaw
            }
        }

        @Model final class PageRotationOverride {
            var bookID: String
            var pageKey: String
            var rotation: Int
            var updatedAt: Date = Date()

            init(bookID: String, pageKey: String, rotation: Int) {
                self.bookID = bookID
                self.pageKey = pageKey
                self.rotation = rotation
            }
        }

        @Model final class BookMetadata {
            var bookID: String
            var author: String = ""
            var title: String = ""
            var series: String = ""
            var seriesIndex: String = ""
            var additionalAuthorsRaw: String = ""
            var genre: String = ""
            var event: String = ""
            var source: String = ""
            var info: String = ""
            var volumeSort: Double?
            var fieldsVersion: Int = 0
            var extraValuesData: Data?
            var isLocked: Bool = true
            var editsData: Data?
            var ruleSet: String?
            var didImportSourceMetadata: Bool = false
            var bookmarkData: Data?
            var createdAt: Date = Date()
            var updatedAt: Date = Date()
            var inodeNumber: Int64?
            var volumeDeviceNumber: Int64?
            var volumeUUID: String?

            init(bookID: String) {
                self.bookID = bookID
            }
        }

        @Model final class BookLibrary {
            var id: UUID
            var name: String
            var sortOrder: Int
            var createdAt: Date
            var usesDefaultName: Bool = false
            var coverAspectRatioRaw: String = CoverAspectRatio.portrait.rawValue
            var coverCropAnchorRaw: String = CoverCropAnchor.center.rawValue
            var coverFitRaw: String = CoverFit.crop.rawValue
            var pinnedFirstCollectionID: UUID?
            var pinnedLastCollectionID: UUID?
            var coverBackgroundColorRaw: String?
            @Relationship(deleteRule: .cascade, inverse: \BookCollection.library)
            var collections: [BookCollection] = []

            init(name: String) {
                id = UUID()
                self.name = name
                sortOrder = 0
                createdAt = Date()
            }
        }

        @Model final class BookCollection {
            var id: UUID
            var name: String
            var createdAt: Date
            var updatedAt: Date
            var library: BookLibrary?
            @Relationship(deleteRule: .cascade, inverse: \CollectionItem.collection)
            var items: [CollectionItem] = []
            var autoFolderPath: String?
            var autoFolderSyncs: Bool = false
            var autoFolderVolume: String?

            init(name: String, library: BookLibrary?) {
                id = UUID()
                self.name = name
                createdAt = Date()
                updatedAt = Date()
                self.library = library
            }
        }

        @Model final class CollectionItem {
            var id: UUID
            var bookID: String
            var bookmarkData: Data
            var title: String
            var addedAt: Date
            var sortOrder: Int
            var coverStatus: Int = 0
            var coverAspect: Double = 0
            var collection: BookCollection?
            var inodeNumber: Int64?
            var volumeDeviceNumber: Int64?
            var volumeUUID: String?

            init(bookID: String, bookmarkData: Data, title: String, collection: BookCollection?) {
                id = UUID()
                self.bookID = bookID
                self.bookmarkData = bookmarkData
                self.title = title
                addedAt = Date()
                sortOrder = 0
                self.collection = collection
            }
        }

        @Model final class FileRecord {
            var path: String
            var bookmarkData: Data?
            var inodeNumber: Int64?
            var volumeUUID: String?
            var isDirectory: Bool
            var updatedAt: Date

            init(path: String, bookmarkData: Data?, inodeNumber: Int64?, volumeUUID: String?, isDirectory: Bool, updatedAt: Date) {
                self.path = path
                self.bookmarkData = bookmarkData
                self.inodeNumber = inodeNumber
                self.volumeUUID = volumeUUID
                self.isDirectory = isDirectory
                self.updatedAt = updatedAt
            }
        }
    }
}
