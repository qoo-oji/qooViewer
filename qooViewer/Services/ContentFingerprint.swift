import Foundation

/// 同じbookID(パス)のまま、フォルダ/アーカイブファイルの中身が実際には別物に差し替わっている
/// ケースを大まかに検知するための「軽量な指紋」。
///
/// フルハッシュ計算は行わない。ページ数・元ファイル/フォルダの更新日時・ファイルサイズという
/// 3点が偶然すべて一致してしまう差し替えは検知できないという理論上のブラインドスポットを
/// 許容する(既存の`BookReadingState`が採用していた方式をそのまま踏襲する)。
///
/// 元々は`ViewerViewModel.init`にベタ書きされていたロジックで、`BookLayoutSettings`
/// (アプリ内DBのページレイアウト設定)にも同じ仕組みが必要になったため、
/// `BookReadingState`・`BookLayoutSettings`のどちらからも使える形に切り出した。
enum ContentFingerprint {
    /// ある時点でのMangaBookの状態を表す指紋。
    struct Snapshot: Equatable {
        var pageCount: Int
        var modificationDate: Date?
        var fileSize: Int64?
        /// 本がフォルダか。**フォルダの更新日時は比べない**(looksReplaced)。フォルダの更新日時は中の項目が増減・改名される
        /// たびに変わり、Finder が表示の設定を書く `.DS_Store`、ネットワークや FAT の `._` ファイルでも変わる ―― 中身の
        /// 目印にならない。比べていたため、Finder でフォルダを表示しただけで「差し替えられた」と判断され、読書位置・
        /// 読み方向・ブックマークが消えていた(1.71 の「読み方向が記憶されない」の報告。2026-09-25 に再現)。
        /// フォルダの本はページ数だけで判定する(同じ枚数の別の本へ丸ごと入れ替えた場合は検知できない)。
        var isDirectory: Bool = false
    }

    /// 記録済みの指紋(SwiftDataモデルに保存されている3属性)。3つとも揃っていない
    /// (この仕組みを導入する前に保存された古いデータ等)場合はnilのまま扱う。
    struct Recorded: Equatable {
        var pageCount: Int?
        var modificationDate: Date?
        var fileSize: Int64?
    }

    /// 今開こうとしているMangaBookから、現在の指紋を計算する。
    ///
    /// 更新日時・大きさは、本を開いたときにメインの外で求めたもの(`MangaBook.sourceFacts`)を使う(2026-10-11 の規約監査 ――
    /// 以前は本を開くたびにここでメインで stat し、ネットワークボリュームでは最初の見開きを読む前に往復を待った)。
    /// 事実を持たない本(テストが直接組んだ本・事実を落とした不具合)では作らない(nil)。2026-12-17 まではその場でメインで問い合わせて
    /// いた(計画 fs-commonization の表 2 の 2、依頼者の決定 ―― 表 2 の 16・19 と同じ形)。nil は「比べようがない」で、記録しない・
    /// 照合は差し替えなし(指紋の仕組みを入れる前の行と同じ扱い。日時の無い指紋を記録すると、次に事実を持って開いたときに「日時が
    /// 違う」と誤って差し替えと判定する)。
    ///
    /// 読めなかった所のある本(`isIncomplete`)も作らない ―― ページ数が減ったのは差し替えではない(2026-12-29)。
    static func current(for book: MangaBook) -> Snapshot? {
        guard !book.isIncomplete else { return nil }
        // ファイルでない本(StackNest から渡された本)は置き場所の事実を持たない。同じ本であることは同一性の鍵が保証するので比べない
        // (指紋の無い本の今の扱い ―― 2026-12-21)。
        guard PlaceKey.pointsToFile(book.id) else { return nil }
        guard let facts = book.sourceFacts else {
            BookSourceFacts.noteMissingFacts(book, "ContentFingerprint.current")
            return nil
        }
        return Snapshot(
            pageCount: book.pages.count,
            modificationDate: facts.modificationDate,
            fileSize: facts.fileSize,
            isDirectory: facts.isDirectory
        )
    }

    /// 記録済みの指紋と現在の指紋を比較し、「中身が差し替わっていそうか」を判定する。
    ///
    /// - recordedがnil、またはrecorded.pageCountがnil(指紋の仕組みを導入する前に保存された
    ///   古いデータで、そもそも比較のしようがない)の場合は、「差し替えなし」として扱う
    ///   (既存のBookReadingStateの挙動をそのまま踏襲)。
    static func looksReplaced(recorded: Recorded?, current: Snapshot?) -> Bool {
        guard let recorded, let recordedPageCount = recorded.pageCount, let current else { return false }
        if recordedPageCount != current.pageCount { return true }
        // フォルダの本は更新日時(とサイズ。フォルダでは取れない)を比べない(Snapshot.isDirectory のコメント)。
        if current.isDirectory { return false }
        return recorded.modificationDate != current.modificationDate
            || recorded.fileSize != current.fileSize
    }
}

nonisolated extension ContentFingerprint.Recorded {
    init(_ state: ReadingStateRow) {
        (pageCount, modificationDate, fileSize) = (state.recordedPageCount, state.recordedSourceModificationDate, state.recordedSourceFileSize)
    }

    init(_ settings: BookLayoutRow) {
        (pageCount, modificationDate, fileSize) = (settings.recordedPageCount, settings.recordedSourceModificationDate, settings.recordedSourceFileSize)
    }
}
