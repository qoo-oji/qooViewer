import Combine
import Foundation

/// メタデータ生成(`MetadataGenerator`)の母体のうち、**機能が記録する本の一覧**(2026-09-22。docs/plans/metadata-generator-plan.md)。
///
/// メタデータは本の情報で、どの機能の持ち物でもない(利用者の指示 2026-09-22)。ライブラリとスマートライブラリは、それぞれが
/// 知っている本の一覧(パスだけ)をここへ記録し、メタデータ生成はその記録を読む。**機能を OFF にしても記録は残り、メタデータの
/// 対象は変わらない** ―― OFF の間に止まるのは、記録し直すこと(コレクションの行を読む・対象フォルダを探し直す)だけ。
///
/// - コレクションの本: ライブラリが ON の間に `CollectionStore` から写す(`recordCollectionBooks`)。OFF の間は `CollectionItem`
///   を読まない約束(CLAUDE.md)なので、最後に写した一覧を使う。
/// - スマートライブラリの対象フォルダの本: スマートライブラリが探した結果を対象フォルダごとに写す(`recordSmartLibraryScan`)。
///   対象フォルダを外したら、その一覧も外す(`keepSmartLibraryRoots`)。
///
/// 写しなので保存データの書き出しには入れない(読み込めば、機能が記録し直す)。**記録は行の窓口の表 `CorpusBookRow`**(2026-12-16、
/// DB 段 11。以前は corpus.json に持ち、起動時にメインで読み、アプリ自身がファイルを動かしたら自分で付け替えていた ―― 今は
/// `BookRecordRelocator.apply` が窓口の `rekeyBooks` で付け替え、付け替えの知らせ `BookRelocationNotice` で `changes` を送る。
/// ゴミ箱へ送った・消した本を外すのは `AppStores.handleFileSystemChange` の `removeBooks(where:)`)。以前の置き場からの移し替えは
/// `BookListMigration`。
@MainActor
final class MetadataCorpusStore {
    /// 記録が変わった(メタデータ生成が母体を集め直す)。
    let changes = PassthroughSubject<Void, Never>()
    private let records: Records
    /// 今の対象フォルダ(`keepSmartLibraryRoots` が渡したもの)。外れた対象フォルダの本は読むときに除く。nil はまだ知らされていない。
    private var smartLibraryRoots: [String]?
    /// 行の控え(本 → 行)。書いたら・付け替えの知らせが来たら作り直す。
    private var cachedRows: [String: CorpusBookRow]?
    /// 記録したコレクションの本の集合の控え(`recordsCollectionBook`)。
    private var recordedCollectionBookIDs: Set<String>?
    private var relocationObserver: NSObjectProtocol?

    init(records: Records) {
        self.records = records
        // 本が移った(窓口が行を付け替えた後の知らせ)。記録が変わっていれば知らせる。
        relocationObserver = NotificationCenter.default.addObserver(
            forName: .booksDidRelocate, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let before = self.cachedRows else { return }
                self.invalidate()
                if self.rowsByBook != before { self.changes.send() }
            }
        }
    }

    deinit {
        if let relocationObserver { NotificationCenter.default.removeObserver(relocationObserver) }
    }

    private var rowsByBook: [String: CorpusBookRow] {
        if let cachedRows { return cachedRows }
        let built = Dictionary(records.all(CorpusBookRow.self).map { ($0.row.bookID, $0.row) }, uniquingKeysWith: { first, _ in first })
        cachedRows = built
        return built
    }

    /// 行の控えを捨てる(書いたとき・付け替えの知らせ・起動の corpus.json の移し替えの後 ―― AppStores の `launchPreparation`)。
    func invalidate() {
        cachedRows = nil
        recordedCollectionBookIDs = nil
    }

    var collectionBookIDs: Set<String> { Set(rowsByBook.values.filter(\.inCollection).map(\.bookID)) }

    /// `bookID` が記録したコレクションの本か。**まだ何も記録していなければ true**(分からないものを「コレクションの本ではない」に
    /// しない)。ライブラリが OFF の間に表紙の作り直しを覚える本を絞るのに使う(CollectionCoverExtractor.isRecordedCollectionBook)。
    func recordsCollectionBook(_ bookID: String) -> Bool {
        if recordedCollectionBookIDs == nil { recordedCollectionBookIDs = collectionBookIDs }
        guard let recorded = recordedCollectionBookIDs, !recorded.isEmpty else { return true }
        return recorded.contains(bookID)
    }

    /// 記録したスマートライブラリの本(今の対象フォルダの中だけ)。
    var smartLibraryBookIDs: Set<String> {
        Set(rowsByBook.values.filter { $0.inSmartLibrary && isInCurrentRoots($0.bookID) }.map(\.bookID))
    }

    /// 一度でも探した対象フォルダ(今の対象フォルダだけ)。起動時の片付け(`AppStores.pruneParsedOnlyMetadata`)が、まだ探していない
    /// 対象フォルダの中の行を残すのに使う。
    func scannedSmartLibraryRoots() -> Set<String> {
        Set(rowsByBook.values.filter { $0.isScannedSmartLibraryRoot && (smartLibraryRoots?.contains($0.bookID) ?? true) }.map(\.bookID))
    }

    private func isInCurrentRoots(_ bookID: String) -> Bool {
        guard let smartLibraryRoots else { return true }
        return smartLibraryRoots.contains { MountTable.path(bookID, isAtOrUnder: $0) }
    }

    /// コレクションの本の一覧を記録する(ライブラリが ON の間だけ呼ぶ)。
    func recordCollectionBooks(_ bookIDs: Set<String>) {
        var changes: [CorpusBookRow] = []
        for row in rowsByBook.values where row.inCollection != bookIDs.contains(row.bookID) {
            var changed = row
            changed.inCollection.toggle()
            changes.append(changed)
        }
        for bookID in bookIDs where rowsByBook[bookID] == nil {
            changes.append(CorpusBookRow(bookID: bookID, inCollection: true))
        }
        write(changes)
    }

    /// スマートライブラリが探した結果を記録する。`roots` の対象フォルダごとに、その中の本で置き換える。
    /// 探しきれなかった(打ち切った)ときは、前の記録に足すだけ(見つからなかった本を「無い」にしない)。
    func recordSmartLibraryScan(roots: [String], bookIDs: [String], isTruncated: Bool) {
        let found = Set(bookIDs.filter { id in roots.contains { MountTable.path(id, isAtOrUnder: $0) } })
        var next: [String: CorpusBookRow] = [:]
        func edit(_ bookID: String, _ change: (inout CorpusBookRow) -> Void) {
            var row = next[bookID] ?? rowsByBook[bookID] ?? CorpusBookRow(bookID: bookID)
            change(&row)
            next[bookID] = row
        }
        for root in roots { edit(root) { $0.isScannedSmartLibraryRoot = true } }
        if !isTruncated {
            for row in rowsByBook.values where row.inSmartLibrary && !found.contains(row.bookID)
                && roots.contains(where: { MountTable.path(row.bookID, isAtOrUnder: $0) }) {
                edit(row.bookID) { $0.inSmartLibrary = false }
            }
        }
        for bookID in found { edit(bookID) { $0.inSmartLibrary = true } }
        write(next.values.filter { rowsByBook[$0.bookID] != $0 })
    }

    /// 条件に合う本を記録から外す(シークレットフォルダの本 ―― AppStores.startMetadataGeneration。ゴミ箱へ送った・消した本 ――
    /// AppStores.handleFileSystemChange)。対象フォルダの印は残す(以前の対象フォルダの鍵と同じ)。
    func removeBooks(where isRemoved: (String) -> Bool) {
        var changes: [CorpusBookRow] = []
        for row in rowsByBook.values where (row.inCollection || row.inSmartLibrary) && isRemoved(row.bookID) {
            var changed = row
            changed.inCollection = false
            changed.inSmartLibrary = false
            changes.append(changed)
        }
        write(changes)
    }

    /// 対象フォルダの設定に合わせる(外した対象フォルダの本を読みから除く)。機能が OFF でも呼ぶ(設定の変化なので)。**行は消さない** ――
    /// 対象フォルダを移したときは、設定の付け替え(この知らせ)が本の行の付け替え(`BookRecordRelocator.apply`、メインの外で計画を
    /// 作った後)より先に届くので、ここで消すと移した対象フォルダの本の記録が消える。消すのは起動の片付けの `dropSmartLibraryBooks`。
    func keepSmartLibraryRoots(_ roots: [String]) {
        let before = (smartLibraryBookIDs, scannedSmartLibraryRoots())
        smartLibraryRoots = roots
        if (smartLibraryBookIDs, scannedSmartLibraryRoots()) != before { changes.send() }
    }

    /// 外れた対象フォルダの本と印の行を消す(起動の片付け ―― `AppStores.pruneParsedOnlyMetadata` だけが、今の対象フォルダで呼ぶ)。
    func dropSmartLibraryBooks(outside roots: [String]) {
        var changes: [CorpusBookRow] = []
        for row in rowsByBook.values {
            var changed = row
            if row.isScannedSmartLibraryRoot, !roots.contains(row.bookID) { changed.isScannedSmartLibraryRoot = false }
            if row.inSmartLibrary, !roots.contains(where: { MountTable.path(row.bookID, isAtOrUnder: $0) }) { changed.inSmartLibrary = false }
            if changed != row { changes.append(changed) }
        }
        smartLibraryRoots = roots
        write(changes)
    }

    /// 変わった行を窓口へ(印が無くなった行は消す)。何か変われば知らせる。
    private func write(_ rows: [CorpusBookRow]) {
        guard !rows.isEmpty else { return }
        var inserting: [CorpusBookRow] = []
        var removing: [RecordID] = []
        for row in rows {
            let existing = records.rows(CorpusBookRow.self, bookID: row.bookID).first
            if row.isEmpty {
                if let existing { removing.append(existing.id) }
            } else if let existing {
                records.update(CorpusBookRow.self, id: existing.id, recording: .kept) { $0 = row }
            } else {
                inserting.append(row)
            }
        }
        records.delete(removing)
        // 母体はシークレットフォルダの本を記録の前に絞っている(呼ぶ側の recordCollectionBooks・集め直し)。まとめて書くので、本ごとの
        // 判定は書く口の 1 つの値では表せない(計画 docs/plans/write-permission-plan-2026-12-16.md 表 4「母体」)。
        records.insert(inserting, recording: .kept)
        invalidate()
        changes.send()
    }
}
