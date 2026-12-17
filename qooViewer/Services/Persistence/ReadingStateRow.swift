import Foundation
import SwiftData

/// 本ごとの読書位置と表示の設定(`BookReadingState` の値の型。2026-12-14 の段 1)。列の意味はモデルのコメントのとおり。
///
/// 読み方向・見開き/単ページ・拡大縮小は生の値(rawValue)のまま持つ。保存データの取り込みは知らない値も落とさずに写し、
/// 読むところで既定へ落とす(LibraryImportExportService.applyReadingStates)ので、型の値に直して持つと新しい版の値が消える。
nonisolated struct ReadingStateRow: Equatable {
    var bookID: String
    var lastPageIndex: Int
    var lastPageKey: String?
    var displayModeRaw: String
    var readingDirectionRaw: String
    var scalingModeRaw: String
    var updatedAt: Date
    var recordedPageCount: Int?
    var recordedSourceModificationDate: Date?
    var recordedSourceFileSize: Int64?
    var isAtLastPage: Bool

    /// モデルの init と同じ既定(更新日は今、指紋は無し、最後のページではない)。
    init(bookID: String, lastPageIndex: Int = 0, lastPageKey: String? = nil,
         displayMode: DisplayMode = .spread, readingDirection: ReadingDirection = .rightToLeft,
         scalingMode: ScalingMode = .fitToScreen) {
        self.bookID = bookID
        self.lastPageIndex = lastPageIndex
        self.lastPageKey = lastPageKey
        self.displayModeRaw = displayMode.rawValue
        self.readingDirectionRaw = readingDirection.rawValue
        self.scalingModeRaw = scalingMode.rawValue
        self.updatedAt = Date()
        self.recordedPageCount = nil
        self.recordedSourceModificationDate = nil
        self.recordedSourceFileSize = nil
        self.isAtLastPage = false
    }

    var displayMode: DisplayMode {
        get { DisplayMode(rawValue: displayModeRaw) ?? .spread }
        set { displayModeRaw = newValue.rawValue }
    }

    var readingDirection: ReadingDirection {
        get { ReadingDirection(rawValue: readingDirectionRaw) ?? .rightToLeft }
        set { readingDirectionRaw = newValue.rawValue }
    }

    var scalingMode: ScalingMode {
        get { ScalingMode(rawValue: scalingModeRaw) ?? .fitToScreen }
        set { scalingModeRaw = newValue.rawValue }
    }
}

nonisolated extension ReadingStateRow: RecordRow, UnownedRow {
    typealias Model = BookReadingState

    /// 本ごとに 1 行(窓口の `insert` が保つ)。
    static var rowsPerBook: RowsPerBook<ReadingStateRow> { .one }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {
        if let key = lastPageKey.flatMap(relocate) { lastPageKey = key }
    }

    init(model: BookReadingState) {
        bookID = model.bookID
        lastPageIndex = model.lastPageIndex
        lastPageKey = model.lastPageKey
        displayModeRaw = model.displayModeRaw
        readingDirectionRaw = model.readingDirectionRaw
        scalingModeRaw = model.scalingModeRaw
        updatedAt = model.updatedAt
        recordedPageCount = model.recordedPageCount
        recordedSourceModificationDate = model.recordedSourceModificationDate
        recordedSourceFileSize = model.recordedSourceFileSize
        isAtLastPage = model.isAtLastPage
    }

    func makeModel() -> BookReadingState {
        BookReadingState(bookID: bookID)
    }

    func write(to model: BookReadingState, changedFrom old: ReadingStateRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.lastPageIndex != lastPageIndex { model.lastPageIndex = lastPageIndex }
        if old == nil || old?.lastPageKey != lastPageKey { model.lastPageKey = lastPageKey }
        if old?.displayModeRaw != displayModeRaw { model.displayModeRaw = displayModeRaw }
        if old?.readingDirectionRaw != readingDirectionRaw { model.readingDirectionRaw = readingDirectionRaw }
        if old?.scalingModeRaw != scalingModeRaw { model.scalingModeRaw = scalingModeRaw }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
        if old == nil || old?.recordedPageCount != recordedPageCount { model.recordedPageCount = recordedPageCount }
        if old == nil || old?.recordedSourceModificationDate != recordedSourceModificationDate {
            model.recordedSourceModificationDate = recordedSourceModificationDate
        }
        if old == nil || old?.recordedSourceFileSize != recordedSourceFileSize {
            model.recordedSourceFileSize = recordedSourceFileSize
        }
        if old?.isAtLastPage != isAtLastPage { model.isAtLastPage = isAtLastPage }
    }
}
