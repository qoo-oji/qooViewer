import Foundation
import SwiftData

/// 保存データの読書位置とスマートライブラリ(書き出しと読み込み)。2026-09-23 に足した。
extension LibraryImportExportService {
    /// 読書位置を取り込む。メタデータと同じく、本を読み直す必要が無い(ページ番号も鍵もそのまま
    /// 写すだけ)ので、実ファイルが今そこに無い本の読書位置もそのまま取り込める。
    ///
    /// - overwrite: 同じ本の既存の行を書き替える。
    /// - merge: まだ読書位置を持っていない本にだけ入れる。
    static func applyReadingStates(
        _ entries: [ExportedBookReadingState], policy: ImportPolicy, stores: Stores, summary: inout ImportSummary
    ) async {
        // 他のカテゴリと同じく、ファイルノード識別子での照合を優先する(別の端末・移動後で
        // パスが変わっていても引き継げる)。手がかりはメインで項目ごとの記録(窓口 C)から集め、解決はまとめて FileSystem の上で(`locateAll`)。
        let follower = BookIDFollower()  // 書くまでに移った本は、移った先へ
        let located = await locateAll(await gatherHints(
            entries.map { ($0.bookID, $0.fileNodeIdentifier) }, records: stores.layouts.records
        ), identifies: false)
        // 譲った所で、ここまでの分は窓口が保存する(書いた回の終わり。譲っている間にほかの所が書いた行は、窓口の写しに
        // 入っている ―― 以前はここで全件を取り直していた)。
        await Array(zip(entries, located)).forEachBatch(of: 200) { batch in
            for (entry, found) in batch {
                let bookID = follower.current(of: found?.url.path ?? entry.bookID)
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
                guard ReadingStates(records: stores.records).restore(row, overwrites: policy == .overwrite, recording: recording) else { continue }
                summary.readingStatesImportedBooks += 1
            }
        }
    }

    /// 取り込むページ番号(`applyReadingStates`)。0 以上、記録されたページ数があれば `0..<pageCount` に丸める。
    static func clampedPageIndex(_ index: Int, pageCount: Int?) -> Int {
        (0...(pageCount.flatMap { $0 > 0 ? $0 - 1 : nil } ?? .max)).clamping(index)
    }

    static func exportSmartLibrary(stores: Stores) -> ExportedSmartLibrary {
        var pins: [String: [SmartFacetValue]] = [:]
        for (field, values) in stores.smartLibrary.pins where !values.isEmpty {
            pins[field.rawValue] = values
        }
        return ExportedSmartLibrary(
            shelves: stores.smartLibrary.shelves, folderPaths: stores.smartLibrary.folders.map(\.path), pins: pins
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
