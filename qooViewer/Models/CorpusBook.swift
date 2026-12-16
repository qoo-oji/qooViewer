import Foundation
import SwiftData

/// メタデータ生成の母体の記録の 1 行(機能が記録した本・探した対象フォルダ。2026-12-16、DB 段 11。以前は
/// Application Support/MetadataCorpus/corpus.json に持っていた)。**機能はこの型を見ない**(値の型 `CorpusBookRow`)。
@Model
nonisolated final class CorpusBook {
    /// 本(または対象フォルダ)のパス。
    var bookID: String
    /// コレクションの本として記録した。
    var inCollection: Bool
    /// スマートライブラリの対象フォルダの本として記録した。
    var inSmartLibrary: Bool
    /// 一度でも探したスマートライブラリの対象フォルダ(本ではない)。
    var isScannedSmartLibraryRoot: Bool

    init(bookID: String) {
        self.bookID = bookID
        self.inCollection = false
        self.inSmartLibrary = false
        self.isScannedSmartLibraryRoot = false
    }
}
