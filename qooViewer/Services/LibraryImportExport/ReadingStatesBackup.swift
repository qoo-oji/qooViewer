import Foundation
import SwiftData

/// 保存データの読書位置とスマートライブラリ(書き出しと読み込み)。2026-09-23 に足した。
extension LibraryImportExportService {
    /// 読書位置をすべて書き出す。`BookReadingState` はファイルノード識別子を持たないので、
    /// 同じ本のレイアウト設定が覚えているものを使い、無ければその場で実ファイルから取る
    /// (`exportLayouts` と同じ手順)。識別子が取れなくても bookID(パス)で書き出す ――
    /// メタデータと同じで、実ファイルが今そこに無くても書き出せることに意味がある。
    static func exportReadingStates(
        records: Records,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore
    ) async -> [ExportedBookReadingState] {
        // 全部の行を書き出す(以前の全件フェッチと同じ)。
        let states = records.all(ReadingStateRow.self).map(\.row)
        // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。
        var entries: [ExportedBookReadingState] = []
        var hints: [(index: Int, hint: BookLocatorHints)] = []
        // 識別子は項目ごとの記録(窓口 C)から 1 回の問い合わせで。
        let anchors = layoutStore.records.anchorsNow(for: states.map(\.bookID))
        for state in states {
            let identifier = anchors[state.bookID]?.fileNodeIdentifier
            if identifier == nil {
                hints.append((entries.count, bookLocatorHints(
                    bookID: state.bookID, fileNodeIdentifier: nil, records: layoutStore.records
                )))
            }
            entries.append(ExportedBookReadingState(
                bookID: state.bookID,
                inodeNumber: identifier?.inodeNumber,
                volumeDeviceNumber: identifier?.volumeDeviceNumber,
                volumeUUID: identifier?.volumeUUID,
                lastPageIndex: state.lastPageIndex,
                lastPageKey: state.lastPageKey,
                displayMode: state.displayModeRaw,
                readingDirection: state.readingDirectionRaw,
                scalingMode: state.scalingModeRaw,
                updatedAt: state.updatedAt,
                recordedPageCount: state.recordedPageCount,
                recordedSourceModificationDate: state.recordedSourceModificationDate,
                recordedSourceFileSize: state.recordedSourceFileSize,
                isAtLastPage: state.isAtLastPage ? true : nil
            ))
        }
        // 識別子の取れない本の場所探しと識別子の取得は、まとめて `FileSystem` の上で(`locateAll`)。
        let located = await locateAll(hints.map(\.hint), identifies: true)
        for (pending, found) in zip(hints, located) {
            guard let identifier = found?.identifier else { continue }
            entries[pending.index].inodeNumber = identifier.inodeNumber
            entries[pending.index].volumeDeviceNumber = identifier.volumeDeviceNumber
            entries[pending.index].volumeUUID = identifier.volumeUUID
        }
        return entries.sorted { $0.bookID < $1.bookID }
    }

    /// 読書位置を取り込む。メタデータと同じく、本を読み直す必要が無い(ページ番号も鍵もそのまま
    /// 写すだけ)ので、実ファイルが今そこに無い本の読書位置もそのまま取り込める。
    ///
    /// - overwrite: 同じ本の既存の行を書き替える。
    /// - merge: まだ読書位置を持っていない本にだけ入れる。
    static func applyReadingStates(
        _ entries: [ExportedBookReadingState], policy: ImportPolicy, records: Records,
        layoutStore: LayoutStore, summary: inout ImportSummary
    ) async {
        // 他のカテゴリと同じく、ファイルノード識別子での照合を優先する(別の端末・移動後で
        // パスが変わっていても引き継げる)。手がかりはメインで項目ごとの記録(窓口 C)から集め、解決はまとめて FileSystem の上で(`locateAll`)。
        let located = await locateAll(await gatherHints(
            entries.map { ($0.bookID, $0.fileNodeIdentifier) }, records: layoutStore.records
        ), identifies: false)
        for (index, entry) in entries.enumerated() {
            // 譲った所で、ここまでの分は窓口が保存する(書いた回の終わり。譲っている間にほかの所が書いた行は、窓口の写しに
            // 入っている ―― 以前はここで全件を取り直していた)。
            _ = await yieldPeriodically(index)
            let bookID = located[index]?.url.path ?? entry.bookID
            let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
            guard recording == .kept else {
                summary.secretFolderSkippedBookIDs.insert(bookID)
                continue
            }
            // フォルダの本のページの鍵は絶対パスなので、本が別のパスで見つかったら鍵も付け替える(PageKeyRelocation。ブックマーク・
            // レイアウトの取り込みと同じ。2026-09-23 の 3 回目の監査の低 ―― 以前はそのまま写し、ページ番号へ落ちていた)。
            let lastPageKey = entry.lastPageKey.map {
                PageKeyRelocation.relocated($0, fromBookID: entry.bookID, toBookID: bookID) ?? $0
            }
            // ページ番号は書かれた値をそのまま信じない(手で直した・壊れた JSON。Int.max がスマートライブラリの進み具合の計算で
            // 溢れた ―― 2026-10-25 のハング・クラッシュの監査 #7)。0 以上、ページ数が分かればその範囲へ丸める。
            let lastPageIndex = Self.clampedPageIndex(entry.lastPageIndex, pageCount: entry.recordedPageCount)
            // 生の rawValue で写す(知らない値でも落とさない。読む側が既定へ落とす)。
            var row = ReadingStateRow(bookID: bookID, lastPageIndex: lastPageIndex, lastPageKey: lastPageKey)
            row.displayModeRaw = entry.displayMode
            row.readingDirectionRaw = entry.readingDirection
            row.scalingModeRaw = entry.scalingMode
            row.updatedAt = entry.updatedAt
            row.recordedPageCount = entry.recordedPageCount
            row.recordedSourceModificationDate = entry.recordedSourceModificationDate
            row.recordedSourceFileSize = entry.recordedSourceFileSize
            row.isAtLastPage = entry.isAtLastPage ?? false
            guard ReadingStates(records: records).restore(row, overwrites: policy == .overwrite, recording: recording) else { continue }
            summary.readingStatesImportedBooks += 1
        }
    }

    /// 取り込むページ番号(`applyReadingStates`)。0 以上、記録されたページ数があれば `0..<pageCount` に丸める。
    static func clampedPageIndex(_ index: Int, pageCount: Int?) -> Int {
        let nonNegative = max(index, 0)
        guard let pageCount, pageCount > 0 else { return nonNegative }
        return min(nonNegative, pageCount - 1)
    }

    static func exportSmartLibrary(store: SmartLibraryStore) -> ExportedSmartLibrary {
        var pins: [String: [SmartFacetValue]] = [:]
        for (field, values) in store.pins where !values.isEmpty {
            pins[field.rawValue] = values
        }
        return ExportedSmartLibrary(
            shelves: store.shelves, folderPaths: store.folders.map(\.path), pins: pins
        )
    }

    /// 書き出した形(欄の `rawValue` → 値)を、ストアの形へ。知らない欄は捨てる。
    static func decodePins(_ pins: [String: [SmartFacetValue]]) -> [SmartFacetField: [SmartFacetValue]] {
        var result: [SmartFacetField: [SmartFacetValue]] = [:]
        for (key, values) in pins {
            guard let field = SmartFacetField(rawValue: key) else { continue }
            result[field] = values
        }
        return result
    }
}
