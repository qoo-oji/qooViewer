import Foundation
import QooMetaKit
import SwiftData

/// 本ごとの書誌メタデータ(著者・タイトル・シリーズ・巻数)。SwiftDataで永続化する。
/// bookID には MangaBook.id (フォルダ/アーカイブファイルのパス) を使う。
///
/// 2026-09-22 から、**ファイル名を解析した本はすべて行を持つ**(利用者の指示。`isLocked` の上のコメント)。
/// ロックした行(`isLocked`)は、規則をあとから変えても内容が変わらない。ロックしていない行は、規則が変わると
/// 読み直され、利用者が直した欄(`editsData`)だけが残る。それより前は「行がある = 登録済み(ロック)」だった。
///
/// 個々の欄が空文字であること
/// (例: タイトルだけ登録し著者は空のまま)は許容し、その欄については「登録されていない」
/// ものとして扱う(ツールバーのファイル名表示は、タイトルのみ登録なら「タイトル」、
/// 著者も登録済みなら「[著者] タイトル」を表示する。ViewerViewModel.displayTitle参照)。
///
/// `BookReadingState`と異なり`LibraryDataPruner`による自動削除の対象外とし、無制限に保持する
/// (Bookmark/BookLayoutSettingsと同じ扱い。設計コンセプト10.3節「手間をかけて登録した情報が
/// アプリの都合で勝手に消えることを避ける」という方針に従う)。
///
/// `@Attribute(.unique)`は付けない。Bookmark.id / PageLayoutOverride.compositeKey /
/// BookLayoutSettings.bookIDと同じ理由(詳細はBookmark.swiftのコメント参照): 同じ
/// ModelContextに対して短時間に複数回、一意制約を持つ同じエンティティ型の行を
/// insert()+save()すると、既存の無関係な行が消えることがあるというSwiftData側の不具合が
/// 疑われるため。この機能は「一覧の行を上から順に登録ボタンで登録していく」「JSONインポートで
/// 複数件を1件ずつ取り込む」という、まさにそのパターンに該当する経路を持つ。
/// 一意性自体はBookMetadataStoreがinsertの前に必ず既存行の有無を確認しているためアプリ側で
/// 保証されており、SwiftData側の一意制約に頼る必要が無い。
@Model
final class BookMetadata: BookMetadataFields {
    var bookID: String

    /// 著者名。未登録の欄は空文字(nilではなく空文字で統一する。SwiftDataの
    /// ライトウェイトマイグレーションで扱いやすく、比較・ソートの分岐も減るため)。
    var author: String = ""
    var title: String = ""
    /// シリーズ名(巻数を取り除いたタイトル)。
    var series: String = ""
    /// 巻数。数値ではなく文字列で保持する。Calibreのseries_indexが"10.5"のような小数を
    /// 許容すること、ユーザーが「上」「下」のような非数値を手入力する余地を残したいこと、
    /// および入力途中の状態(空文字)をそのまま持てることが理由
    /// (EPUB/PDFの数の欄へは、並べ替え用の数`volumeSort`か、これを数として読んだものを書く。exportableVolumeSort)。
    var seriesIndex: String = ""

    // MARK: qooMeta から来た欄(2026-09-21 追加)
    //
    // ファイル名からメタデータを作る処理を qooMeta へ置き換えたときに、qooMeta の欄(`QooMetaKit.BookMetadata`)に
    // 合わせて足した。**すべて既定値つき**(SwiftData の軽量マイグレーション)。欄の意味は qooMeta の docs/metadata.md。

    /// 2 人目以降の著者(改行でつなぐ)。**先頭の著者は `author` のまま** ―― 先頭だけを読む書き出し・表示・古い版は、
    /// そのまま正しい著者を読める。並びとして扱うときは `authors` を使う。
    var additionalAuthorsRaw: String = ""
    /// ジャンル(qooMeta の `@genre`)。
    var genre: String = ""
    /// 頒布会の名前(qooMeta の `@event`)。
    var event: String = ""
    /// 原作(qooMeta の `@source`)。
    var source: String = ""
    /// 情報(名前の中の付記。qooMeta の `@info`)。
    var info: String = ""
    /// 巻数の並べ替え用の数(qooMeta の `volumeSort`。総集編のオフセットを足した数)。`seriesIndex` が表示用。
    /// 手で入れた巻・古い行は nil(並べ替えは `numericSeriesIndex` へ落ちる。`sortableVolume`)。
    var volumeSort: Double?
    /// どの版の欄で登録したか。0 = qooMeta へ置き換える前(著者・タイトル・シリーズ・巻数の 4 つだけ)。1 = qooMeta の欄
    /// (2026-09-21)。0 の行は、ジャンル・原作などの欄を持たないまま登録されているので、メタデータの編集ウインドウを開いたときに
    /// 「空の欄だけファイル名から埋める / ロックを外して解析し直す」を尋ねる(利用者の指示 2026-09-21)。
    var fieldsVersion: Int = 0

    // いまの欄の版は `BookMetadataCoding.currentFieldsVersion`(2026-12-08、段 5d ―― 窓口の外が行の型の名前を書かずに読めるように)。

    /// 原作・情報の 2 つ目からの値(`BookMetadataExtraValues` の JSON。無ければ nil)。
    ///
    /// qooMeta 0.3.0(2026-09-27)で、シリーズと巻数のほかの欄が値をいくつも持てるようになった(`QooMetaKit.BookMetadata.moreValues`)。
    /// メタデータの編集ウインドウでそれを直せるようにしたとき(2026-10-01)に足した。qooViewer で値をいくつも持てるのは**著者・
    /// 原作・情報だけ**(利用者の判断 2026-10-01: タイトル・ジャンル・イベントを複数必要とする状況が思い浮かばない。原作は「よろず」と
    /// 書かれた本に複数の原作が混ざっていることがあるので複数。シリーズは巻数と同じく 1 つ ―― qooMeta の「足したシリーズ」は将来の問題に
    /// なりそうなので持たない)。著者は前からの `additionalAuthorsRaw`。**先頭の値は今までどおり `source` `info` の列** ―― 先頭だけを読む表示・書き出し・古い版は、そのまま正しい値を読める。
    /// ほとんどの本は nil(ほとんどの本は 1 つずつしか持たない)。
    var extraValuesData: Data?

    // MARK: ロックと解析の状態(2026-09-22 追加)
    //
    // 利用者の指示(2026-09-22): 「表示されているが保存されていない」値は利用者には意味が分からない。**解析した本は
    // すべて DB に登録し、ロックしたら変えない、削除したら消す**。それまでは「行がある = ロック(登録)」で、ロックして
    // いない本の値は保存されず(直した値は drafts.json の下書き)、画面にだけ出ていた。
    // 以前からある行はすべて利用者が登録したもの(ロック・1 冊ぶんのシート・取り込み)なので、既定値は「ロック」。

    /// ロックしているか。ロックした行の値は、規則を変えても・再生成しても・ファイルから取り込んでも変わらない。
    var isLocked: Bool = true
    /// ロックしていない行で、利用者が直した欄(qooMeta の `Confirmation` の JSON。nil なら直した欄は無い)。
    /// ロックしていない行の値は「ファイル名の解析 + この直した欄」から作り直される(規則を変えたとき・再生成)。
    var editsData: Data?
    /// 利用者が選んだルールセット(nil なら自動)。ロックした行も持ち続ける(外したときに戻るように)。
    var ruleSet: String?
    /// ファイル(EPUB/PDF/ComicInfo.xml)の持つ書誌情報を取り込んだか。取り込みは 1 冊につき 1 度だけ。
    var didImportSourceMetadata: Bool = false

    // 世代 9 で手がかりの列 `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID` を外した(2026-12-06) ―― 本の手がかりは
    // 同定の記録 `FileRecord` がパスごとに持つ。以前の版の値は `StoreHintMigration` が記録へ写してから消した。

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(bookID: String, author: String = "", title: String = "", series: String = "", seriesIndex: String = "") {
        self.bookID = bookID
        self.author = author
        self.title = title
        self.series = series
        self.seriesIndex = seriesIndex
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }

    /// 著者の並び(先頭が `author`、続きが `additionalAuthorsRaw`)。空の著者は含めない。読み方は値と同じ(`BookMetadataCoding`)。
    var authors: [String] {
        get { BookMetadataCoding.authors(author: author, additionalAuthorsRaw: additionalAuthorsRaw) }
        set {
            let cleaned = newValue.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            author = cleaned.first ?? ""
            additionalAuthorsRaw = cleaned.dropFirst().joined(separator: "\n")
        }
    }

    /// すべての欄を値の形で読む・書く(qooMeta との受け渡し、JSON、編集の画面)。書くときは空白を落とす。
    var values: BookMetadataValues {
        get { BookMetadataCoding.values(of: self) }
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
}

/// メタデータの保存する欄(行 `BookMetadata` と値 `BookMetadataValue` が同じ約束に適合する ―― 2026-12-08、保存データの読み書きの共通化の段 5d。
/// 計算の属性を 2 か所に書かない。値の型は窓口が外へ渡す形で、行は窓口の中だけ)。
/// 隔離は既定(メイン)のまま(段 5c の `BookLayoutFields` と同じ。行がメインの型なので)。
protocol BookMetadataFields {
    var bookID: String { get }
    var author: String { get }
    var title: String { get }
    var series: String { get }
    var seriesIndex: String { get }
    var additionalAuthorsRaw: String { get }
    var genre: String { get }
    var event: String { get }
    var source: String { get }
    var info: String { get }
    var volumeSort: Double? { get }
    var fieldsVersion: Int { get }
    var extraValuesData: Data? { get }
    var isLocked: Bool { get }
    var editsData: Data? { get }
    var ruleSet: String? { get }
    var didImportSourceMetadata: Bool { get }
    var createdAt: Date { get }
    var updatedAt: Date { get }
    /// 著者の並び・すべての欄の値(行は書けもする。読み方は `BookMetadataCoding`)。直した欄 `edits` は要件にしない: 行は自分の getter と
    /// setter(下の `extension BookMetadata`)を持ち、値は約束の拡張(BookMetadataRecord.swift)の getter を使う。どちらも
    /// `BookMetadataCoding.edits` で読むので答えは同じ。
    var authors: [String] { get }
    var values: BookMetadataValues { get }
}

extension BookMetadataFields {
    /// 並べ替えに使う巻の数(qooMeta の並べ替え用の数、無ければ表示用の巻を数として読んだもの)。
    var sortableVolume: Double? { volumeSort ?? numericSeriesIndex }

    /// すべての欄が空かどうか。「登録はされているが中身が何も無い」行を作らないための
    /// 判定に使う(BookMetadataStore.upsertは、すべて空の内容で登録しようとした場合は
    /// 行そのものを削除する)。
    var isEmpty: Bool { values.isEmpty }

    /// 表示用の巻数(`seriesIndex`)を数として読んだもの。数値として解釈できない場合はnil。
    ///
    /// **書き出しの数の欄には使わない**(`exportableVolumeSort` を使う)。並べ替え用の数(`volumeSort`)を持たない
    /// 行 ―― 手で入れた巻・qooMeta へ置き換える前の行 ―― の代わりの数として `sortableVolume` から使う。
    var numericSeriesIndex: Double? { BookMetadataCoding.numericVolume(seriesIndex) }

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
    var exportableVolumeSort: String? { sortableVolume.flatMap(BookMetadataCoding.exportableVolumeText) }
}

/// 行と値が共有する読み方(段 5d。行の getter と値の両方がこれを使う)。
enum BookMetadataCoding {
    /// いまの欄の版(以前は `BookMetadata.currentFieldsVersion`)。
    nonisolated static let currentFieldsVersion = 1

    nonisolated static func authors(author: String, additionalAuthorsRaw: String) -> [String] {
        let rest = additionalAuthorsRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return author.isEmpty ? rest : [author] + rest
    }

    static func values(of row: some BookMetadataFields) -> BookMetadataValues {
        let extras = row.extraValuesData.flatMap { try? JSONDecoder().decode(BookMetadataExtraValues.self, from: $0) }
        return BookMetadataValues(title: row.title, authors: row.authors, genre: row.genre, event: row.event, source: row.source,
                                  info: row.info, series: row.series, volume: row.seriesIndex, volumeSort: row.volumeSort,
                                  moreValues: extras?.moreValues ?? [:])
    }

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
}

/// メタデータの行の値(窓口が外へ渡す形 ―― 段 5d)。保存する欄をすべて写す。**写し**なので、書いた後は窓口から取り直す(仕様 R14)。
struct BookMetadataValue: BookMetadataFields, Hashable, Sendable {
    let bookID: String
    let author: String
    let title: String
    let series: String
    let seriesIndex: String
    let additionalAuthorsRaw: String
    let genre: String
    let event: String
    let source: String
    let info: String
    let volumeSort: Double?
    let fieldsVersion: Int
    let extraValuesData: Data?
    let isLocked: Bool
    let editsData: Data?
    let ruleSet: String?
    let didImportSourceMetadata: Bool
    let createdAt: Date
    let updatedAt: Date

    var authors: [String] { BookMetadataCoding.authors(author: author, additionalAuthorsRaw: additionalAuthorsRaw) }
    var values: BookMetadataValues { BookMetadataCoding.values(of: self) }
}

/// 行の直した欄の読み書きと、外へ渡す値(窓口の中で使う。2026-12-08 の段 5d ―― 直した欄の読み書きは BookMetadataRecord.swift から、
/// 行の型を書くのを保存先の型のファイルに寄せた)。
extension BookMetadata {
    /// 直した欄(`editsData` を読んだもの。読めなければ無し ―― 読み方は `BookMetadataCoding.edits`)。
    var edits: Confirmation {
        get { BookMetadataCoding.edits(editsData) }
        set { editsData = newValue == .none ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// ロックと直した欄を書く(ロックした行は直した欄を持たない ―― 値そのものが確定しているので)。
    func apply(_ state: BookMetadataRowState) {
        isLocked = state.isLocked
        edits = state.isLocked ? .none : state.edits
        ruleSet = state.ruleSet
    }

    /// 行の値(窓口が外へ渡す形 ―― 段 5d)。
    var value: BookMetadataValue {
        BookMetadataValue(
            bookID: bookID, author: author, title: title, series: series, seriesIndex: seriesIndex,
            additionalAuthorsRaw: additionalAuthorsRaw, genre: genre, event: event, source: source, info: info,
            volumeSort: volumeSort, fieldsVersion: fieldsVersion, extraValuesData: extraValuesData, isLocked: isLocked,
            editsData: editsData, ruleSet: ruleSet, didImportSourceMetadata: didImportSourceMetadata,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

/// 書誌メタデータの全欄を値で持つもの(`BookMetadata` の行と、qooMeta の欄 `QooMetaKit.BookMetadata` の仲立ち)。
///
/// qooMeta の欄とは名前を合わせてある(`volume` = qooViewer の `seriesIndex`)。**空の欄は空の文字列・空の並び**で表す
/// (「無い」と「空」を分けない。qooMeta と同じ)。
///
/// **著者・原作・情報は、値をいくつも持てる**(qooMeta 0.3.0。2026-10-01 にメタデータの編集ウインドウとインスペクタへ取り込んだ)。
/// 先頭の値が `source` `info`、2 つ目からが `moreValues`(著者は前から `authors` の並び)。qooMeta はタイトル・ジャンル・イベントにも
/// 許すが、qooViewer では 1 つに固定する(利用者の判断 2026-10-01。`QMBookMetadata.Field.holdsSeveralInQooViewer`)。シリーズと巻数も
/// 1 つ(qooMeta の「足したシリーズ」`alternateSeries` は持たない)。先頭しか受けない所(表示・書き出し・並べ替え・絞り込み)は、
/// 今までどおり先頭の欄を読む。
nonisolated struct BookMetadataValues: Hashable, Sendable, Codable {
    var title: String = ""
    var authors: [String] = []
    var genre: String = ""
    var event: String = ""
    var source: String = ""
    var info: String = ""
    var series: String = ""
    /// 巻数(表示用。名前のとおりの表記)。
    var volume: String = ""
    /// 巻数(並べ替え用)。
    var volumeSort: Double?
    /// 原作・情報の 2 つ目からの値。鍵は qooMeta の欄の名前(`moreValueKeys`)。
    /// 先頭の欄が空のまま、ここにだけ値があることはない(`trimmed` が詰める)。
    var moreValues: [String: [String]] = [:]

    /// `moreValues` の鍵になる欄(qooMeta の `Field` の rawValue。著者は `authors` の並びそのもの)。
    static let moreValueKeys = ["source", "info"]

    init(title: String = "", authors: [String] = [], genre: String = "", event: String = "", source: String = "",
         info: String = "", series: String = "", volume: String = "", volumeSort: Double? = nil,
         moreValues: [String: [String]] = [:]) {
        self.title = title
        self.authors = authors
        self.genre = genre
        self.event = event
        self.source = source
        self.info = info
        self.series = series
        self.volume = volume
        self.volumeSort = volumeSort
        self.moreValues = moreValues
    }

    /// 先頭の著者(1 人だけを書く所 ―― 表示・PDF の Author の既定・古い保存データ)。
    var author: String { authors.first ?? "" }

    var isEmpty: Bool {
        title.isEmpty && authors.isEmpty && genre.isEmpty && event.isEmpty && source.isEmpty && info.isEmpty
            && series.isEmpty && volume.isEmpty && moreValues.values.allSatisfy(\.isEmpty)
    }

    /// 欄の先頭の値(`moreValueKeys` の欄)。
    private subscript(first key: String) -> String {
        get { key == "source" ? source : info }
        set { if key == "source" { source = newValue } else { info = newValue } }
    }

    /// 値をいくつも持てる欄の、すべての値(`moreValueKeys` の欄。空の先頭は含めない)。
    func allValues(_ key: String) -> [String] {
        let first = self[first: key]
        let more = moreValues[key] ?? []
        return first.isEmpty ? more : [first] + more
    }

    /// 値をいくつも持てる欄を書き換える(先頭を欄に、2 つ目からを `moreValues` に。空の値は除く)。
    mutating func setAllValues(_ key: String, to values: [String]) {
        let list = values.filter { !$0.isEmpty }
        self[first: key] = list.first ?? ""
        moreValues[key] = list.count > 1 ? Array(list.dropFirst()) : nil
    }

    /// 前後の空白を落とし、空の著者を除いたもの。
    var trimmed: BookMetadataValues {
        func t(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var v = self
        v.title = t(title)
        v.authors = authors.map(t).filter { !$0.isEmpty }
        v.genre = t(genre)
        v.event = t(event)
        // 先頭が空になった欄は、2 つ目の値が先頭へ繰り上がる(qooMeta の `BookMetadata.set` と同じ)。ほかの欄の鍵は落とす。
        v.moreValues = [:]
        for key in Self.moreValueKeys { v.setAllValues(key, to: ([self[first: key]] + (moreValues[key] ?? [])).map(t)) }
        v.series = t(series)
        v.volume = t(volume)
        // 並べ替え用の数はシリーズの中の位置なので、シリーズも巻の表記も無い本には持たせない。巻の表記が空でもシリーズが
        // あれば残す(2026-09-22、利用者の要望: 巻数(表示)が空の本にも並べ替え用の巻数を入れたい。以前は表記が空なら
        // 捨てていた。qooMeta は表記の無い本に数を導かないので、ここに来る数は利用者が確定したもの)。
        if v.volume.isEmpty && v.series.isEmpty { v.volumeSort = nil }
        return v
    }

    // 2 つ目からの値は、あるときだけ書く(スマートライブラリの catalog.json が前の版の形のまま読めるように。
    // 前の版が書いたファイルも読める)。
    private enum CodingKeys: String, CodingKey {
        case title, authors, genre, event, source, info, series, volume, volumeSort, moreValues
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
                  authors: try c.decodeIfPresent([String].self, forKey: .authors) ?? [],
                  genre: try c.decodeIfPresent(String.self, forKey: .genre) ?? "",
                  event: try c.decodeIfPresent(String.self, forKey: .event) ?? "",
                  source: try c.decodeIfPresent(String.self, forKey: .source) ?? "",
                  info: try c.decodeIfPresent(String.self, forKey: .info) ?? "",
                  series: try c.decodeIfPresent(String.self, forKey: .series) ?? "",
                  volume: try c.decodeIfPresent(String.self, forKey: .volume) ?? "",
                  volumeSort: try c.decodeIfPresent(Double.self, forKey: .volumeSort),
                  moreValues: try c.decodeIfPresent([String: [String]].self, forKey: .moreValues) ?? [:])
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(authors, forKey: .authors)
        try c.encode(genre, forKey: .genre)
        try c.encode(event, forKey: .event)
        try c.encode(source, forKey: .source)
        try c.encode(info, forKey: .info)
        try c.encode(series, forKey: .series)
        try c.encode(volume, forKey: .volume)
        try c.encodeIfPresent(volumeSort, forKey: .volumeSort)
        if !moreValues.isEmpty { try c.encode(moreValues, forKey: .moreValues) }
    }
}

/// `BookMetadata.extraValuesData` の中身(2 つ目からの値)。
nonisolated struct BookMetadataExtraValues: Hashable, Sendable, Codable {
    var moreValues: [String: [String]] = [:]

    var isEmpty: Bool { moreValues.isEmpty }
}

/// 書誌メタデータの追加・変更・削除が、変更した側(BookMetadataStore、または今開いている
/// ViewerViewModel)以外にも通知されるようにするための共通の通知名。
/// Notification.Name.bookmarksDidChange / .layoutDataDidChangeと同じ考え方・同じ理由
/// (「メタデータの編集」ウインドウ・EPUB/PDF出力ウインドウ・今開いている本のビューアが、
/// 同じSwiftDataのモデルを同時に参照しうるため)。
///
/// userInfoの"bookID"(String)には、変更があった本のbookIDを入れる。全件リセットの場合は
/// userInfoを付けずに投げる。
extension Notification.Name {
    static let bookMetadataDidChange = Notification.Name("qooViewer.bookMetadataDidChange")
    /// ロックしていない行を新しいパスへ付け替えた(移動・名前の変更への追従)。その行の値は古いファイル名の読みなので、
    /// 受け手(MetadataGenerator)が今の規則で読み直す(2026-09-22 の監査。以前は読み直さず、名前を直しても題・巻数が古いままだった)。
    static let bookMetadataUnlockedRowsRelocated = Notification.Name("qooViewer.bookMetadataUnlockedRowsRelocated")
}
