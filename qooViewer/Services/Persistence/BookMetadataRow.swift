import Foundation
import QooMetaKit
import SwiftData

/// 本ごとの書誌メタデータ(`BookMetadata` の値の型。2026-12-14、DB 操作の共通部品化の段 4 ―― docs/plans/db-commonization-plan-2026-12-14.md)。
/// 列の意味はモデルのコメントのとおり。計算した欄(著者の並び・値の形・巻数の数と書き出し・qooMeta との受け渡しの形・ロックと直した欄)と
/// 静的な関数は、モデルと BookMetadataRecord.swift の拡張からここへ移した(名前は同じ)。
///
/// 本ごとに 1 行(`rowsPerBook` = 1 行)。ページの鍵は持たない。**ファイル名の読みだけの行(`isParsedOnly`)は、付け替えで移ってくる行に
/// 場所を譲る**(`yieldsToRelocatedRow`。解析した本はすべて行を持つので、新しい名前の読みだけの行が先にできていると、直した値とロックが
/// 古い名前に残った ―― 2026-09-22、利用者の報告。以前はストアの 2 か所が自分で消していた)。
///
/// 2026-12-13 から書かない旧列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)は書かない。差分の書き込みは
/// それらに触れないので、残っている値はそのまま(`ItemRecords.migrateIfNeeded` が読む移行の元)。ただし識別子だけは読みだけの欄
/// `legacyFileNodeIdentifier` として持つ: 保存データの JSON の書き出しが今もこの列を書いている(ExportedBookMetadataEntry。段 4 では
/// 書き出しの中身を変えない ―― 計画の「別の課題」)。
struct BookMetadataRow: Equatable {
    var bookID: String
    var author: String
    var title: String
    var series: String
    var seriesIndex: String
    var additionalAuthorsRaw: String
    var genre: String
    var event: String
    var source: String
    var info: String
    var volumeSort: Double?
    var fieldsVersion: Int
    var extraValuesData: Data?
    var isLocked: Bool
    var editsData: Data?
    var ruleSet: String?
    var didImportSourceMetadata: Bool
    var createdAt: Date
    var updatedAt: Date
    /// 読みだけ(書かない旧列。上の型コメント)。
    let legacyFileNodeIdentifier: FileNodeIdentifier?

    /// いまの欄の版(モデルの `fieldsVersion` のコメント)。静的な欄はメインの外(書き出し・解析)からも読むので `nonisolated`(モデルにあった頃と同じ)。
    nonisolated static let currentFieldsVersion = 1

    /// 新しい行(モデルの init と同じ既定: 欄は空、欄の版は 0、ロック、作成日・更新日は今)。
    init(bookID: String) {
        self.bookID = bookID
        author = ""
        title = ""
        series = ""
        seriesIndex = ""
        additionalAuthorsRaw = ""
        genre = ""
        event = ""
        source = ""
        info = ""
        fieldsVersion = 0
        isLocked = true
        didImportSourceMetadata = false
        let now = Date()
        createdAt = now
        updatedAt = now
        legacyFileNodeIdentifier = nil
    }

    /// 著者の並び(先頭が `author`、続きが `additionalAuthorsRaw`)。空の著者は含めない。
    var authors: [String] {
        get {
            let rest = additionalAuthorsRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            return author.isEmpty ? rest : [author] + rest
        }
        set {
            let cleaned = newValue.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            author = cleaned.first ?? ""
            additionalAuthorsRaw = cleaned.dropFirst().joined(separator: "\n")
        }
    }

    /// すべての欄を値の形で読む・書く(qooMeta との受け渡し、JSON、編集の画面)。書くときは空白を落とす。
    var values: BookMetadataValues {
        get {
            let extras = extraValuesData.flatMap { try? JSONDecoder().decode(BookMetadataExtraValues.self, from: $0) }
            return BookMetadataValues(title: title, authors: authors, genre: genre, event: event, source: source, info: info,
                                      series: series, volume: seriesIndex, volumeSort: volumeSort,
                                      moreValues: extras?.moreValues ?? [:])
        }
        set {
            let v = newValue.trimmed
            let extras = BookMetadataExtraValues(moreValues: v.moreValues)
            extraValuesData = extras.isEmpty ? nil : try? JSONEncoder().encode(extras)
            title = v.title
            authors = v.authors
            genre = v.genre
            event = v.event
            source = v.source
            info = v.info
            series = v.series
            seriesIndex = v.volume
            volumeSort = v.volumeSort
        }
    }

    /// 並べ替えに使う巻の数(qooMeta の並べ替え用の数、無ければ表示用の巻を数として読んだもの)。
    var sortableVolume: Double? { volumeSort ?? numericSeriesIndex }

    /// すべての欄が空かどうか(`BookMetadataStore.upsert` は、すべて空の内容で登録しようとしたら行を消す)。
    var isEmpty: Bool { values.isEmpty }

    /// 表示用の巻数(`seriesIndex`)を数として読んだもの。数値として解釈できない場合はnil。
    ///
    /// **書き出しの数の欄には使わない**(`exportableVolumeSort` を使う)。並べ替え用の数(`volumeSort`)を持たない
    /// 行 ―― 手で入れた巻・qooMeta へ置き換える前の行 ―― の代わりの数として `sortableVolume` から使う。
    var numericSeriesIndex: Double? { Self.numericVolume(seriesIndex) }

    /// 巻数の文字列を数として読む。数値として解釈できない場合はnil。
    ///
    /// NaN・無限大を弾いているのは、Double(_: String)が"nan"/"inf"という綴りを受け付けるため
    /// (seriesIndexはユーザーが自由に入力できる欄なので、実際に書かれうる)。
    nonisolated static func numericVolume(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        // 小数点はロケールに依らず"."のみを受け付ける(Calibre/EPUBの仕様に合わせるため、
        // ユーザーのロケールで","が小数点になっている環境でも解釈を変えない)。
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    /// EPUBのgroup-position / calibre:series_index、PDFのXMPのcalibreSI:series_indexへ書き出す巻数
    /// (**シリーズの中の位置**)。並べ替え用の数(`volumeSort`)があればそれ、無ければ表示用の巻数を数として
    /// 読んだもの(`sortableVolume`)。どちらも無ければnil(書き出し側はseries_indexを省略する)。
    ///
    /// バグ修正(2026-09-22): 以前は表示用の巻数だけを数として読んでいた(`exportableSeriesIndex`)。qooMeta が
    /// 表示用に入れる「上」「総集編2」のような表記は数に読めないので、並べ替え用の数(1、4.5)があっても
    /// group-position も series_index も書かれなかった。これらの欄は「シリーズの中の位置」なので、並べ替え用の
    /// 数と意味が一致する。
    ///
    /// さらに前のバグ修正: 以前は書き出し側がseriesIndexを生のまま埋めていた。非数値を書くと次の2つの問題が起きていた。
    /// - EPUB3のgroup-positionは数値でなければならず、非数値を書くとepubcheckが弾く
    ///   (dc:languageを"und"で出していてKindle Previewerに弾かれたのと同じ種類の問題)。
    /// - PDFのXMPのcalibreSI:series_indexはCalibreがfloatとして読むため、非数値を書くと
    ///   往復できない(当時はPDFのKeywordsへ独自形式で書いており、事情は同じだった)。
    var exportableVolumeSort: String? { sortableVolume.flatMap(Self.exportableVolumeText) }

    /// 巻数の数を、書き出す文字列にする。書き出せない値ならnil。
    ///
    /// 整数で表せる値は整数の文字列にする(Calibreが書き出す"3.0"を"3"として読み込む
    /// EpubStructureResolver.normalizedSeriesIndexと表記を合わせるため)。
    nonisolated static func exportableVolumeText(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        // Intへ変換して安全な範囲かどうか。1e15を超える巻数は現実に存在しないため、
        // ここに来る時点で入力が壊れているとみなし、書き出さない側に倒す。
        guard abs(value) < 1e15 else { return nil }
        if value == value.rounded() { return String(Int(value)) }
        return String(value)
    }

    // MARK: qooMeta との受け渡し(以前は BookMetadataRecord.swift のモデルの拡張)

    var record: BookMetadataRecord {
        BookMetadataRecord(values: values, isLocked: isLocked, edits: isLocked ? .none : edits, ruleSet: ruleSet)
    }

    /// 直した欄(`editsData` を読んだもの。読めなければ無し)。
    var edits: Confirmation {
        get {
            editsData.flatMap { try? JSONDecoder().decode(Confirmation.self, from: $0) }?.restrictedToQooViewerFields ?? .none
        }
        set { editsData = newValue == .none ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// ファイル名の読みだけから作った行か(ロックも直した欄も利用者のルールセットも無く、ファイルの書誌も取り込んでいない)。
    /// 消しても、その本がまた解析されれば同じ行ができる(`BookMetadataStore.pruneParsedOnlyRows`)。
    var isParsedOnly: Bool {
        !isLocked && editsData == nil && ruleSet == nil && !didImportSourceMetadata
    }

    var rowState: BookMetadataRowState {
        BookMetadataRowState(isLocked: isLocked, edits: isLocked ? .none : edits, ruleSet: ruleSet)
    }

    /// ロックと直した欄を書く(ロックした行は直した欄を持たない ―― 値そのものが確定しているので)。
    mutating func apply(_ state: BookMetadataRowState) {
        isLocked = state.isLocked
        edits = state.isLocked ? .none : state.edits
        ruleSet = state.ruleSet
    }
}

extension BookMetadataRow: RecordRow {
    typealias Model = BookMetadata

    /// 本ごとに 1 行(重なっていれば更新日の新しい行を採る ―― I10)。
    static var rowsPerBook: RowsPerBook<BookMetadataRow> { .one }

    /// ファイル名の読みだけの行は、付け替えで移ってくる行に場所を譲る(型コメント)。
    var yieldsToRelocatedRow: Bool { isParsedOnly }

    /// ページの鍵は持たない。
    mutating func relocatePageKeys(_ relocate: (String) -> String?) {}

    init(model: BookMetadata) {
        bookID = model.bookID
        author = model.author
        title = model.title
        series = model.series
        seriesIndex = model.seriesIndex
        additionalAuthorsRaw = model.additionalAuthorsRaw
        genre = model.genre
        event = model.event
        source = model.source
        info = model.info
        volumeSort = model.volumeSort
        fieldsVersion = model.fieldsVersion
        extraValuesData = model.extraValuesData
        isLocked = model.isLocked
        editsData = model.editsData
        ruleSet = model.ruleSet
        didImportSourceMetadata = model.didImportSourceMetadata
        createdAt = model.createdAt
        updatedAt = model.updatedAt
        legacyFileNodeIdentifier = model.legacyFileNodeIdentifier
    }

    func makeModel() -> BookMetadata {
        BookMetadata(bookID: bookID)
    }

    func write(to model: BookMetadata, changedFrom old: BookMetadataRow?) {
        // 新しいモデル(old が nil)には全部を書く(任意の列は「old も nil」と比べると書かれないため)。
        let all = old == nil
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.author != author { model.author = author }
        if old?.title != title { model.title = title }
        if old?.series != series { model.series = series }
        if old?.seriesIndex != seriesIndex { model.seriesIndex = seriesIndex }
        if old?.additionalAuthorsRaw != additionalAuthorsRaw { model.additionalAuthorsRaw = additionalAuthorsRaw }
        if old?.genre != genre { model.genre = genre }
        if old?.event != event { model.event = event }
        if old?.source != source { model.source = source }
        if old?.info != info { model.info = info }
        if all || old?.volumeSort != volumeSort { model.volumeSort = volumeSort }
        if old?.fieldsVersion != fieldsVersion { model.fieldsVersion = fieldsVersion }
        if all || old?.extraValuesData != extraValuesData { model.extraValuesData = extraValuesData }
        if old?.isLocked != isLocked { model.isLocked = isLocked }
        if all || old?.editsData != editsData { model.editsData = editsData }
        if all || old?.ruleSet != ruleSet { model.ruleSet = ruleSet }
        if old?.didImportSourceMetadata != didImportSourceMetadata { model.didImportSourceMetadata = didImportSourceMetadata }
        if old?.createdAt != createdAt { model.createdAt = createdAt }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
    }
}
