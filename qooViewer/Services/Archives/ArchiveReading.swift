import Foundation

enum ArchiveReaderError: Error {
    case cannotOpen
    case entryNotFound
    /// `extract(at:to:maxByteCount:)`で、書き出したバイト数が上限を超えた(索引の申告より
    /// 実際の展開結果が大きい、細工された・壊れた書庫)。
    case entryTooLarge
    /// 分割された書庫(rar の複数ボリューム)。ファイルブラウザの展開は扱わない(段階 6)。
    case multiVolume
    /// 書庫の読み取りが途中で失敗した(ネットワークの瞬断など)。ライブラリが「そこで書庫が終わった」として短い結果を
    /// 返しても、こちらで失敗に直す(RarArchiveReader.ReadFailureLog)。
    case readFailed
}

/// 書庫の中の 1 項目(ファイルブラウザの展開で使う。改善要望7 段階 6、2026-09-14)。
///
/// `listFilePaths()` はページを数えるための「ファイルのパスの集合」で、並びも種類も持たない(zip は辞書の鍵)。
/// 展開には**書庫の中の順番**(7z はソリッドなので書庫順に読まないとブロックの伸長をやり直す ―― SevenZipArchiveReader の
/// 型コメント)、フォルダ・記号リンクの区別、宣言サイズが要るので、別に持つ。
nonisolated struct ArchiveEntryDescriptor: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case file
        case directory
        /// 記号リンク。**展開では作らない**(展開先の外を指すリンクを経由した書き込みの穴になる)。
        /// 見分けられるのは zip だけ(rar・7z の reader は属性を公開していないので、リンクは中身の短いファイルとして並ぶ)。
        case symbolicLink
    }

    /// ファイルなら `readEntry(at:)` に渡す鍵(= `listFilePaths()` の値)。フォルダ・リンクでは補正後のパス。
    let path: String
    let kind: Kind
    /// 索引の自己申告(細工された書庫では嘘をつく。展開は書いた量を自分で数える)。
    let uncompressedSize: UInt64
    let modified: Date?
    /// 暗号化されている(rar だけが見分けられる)。
    var isEncrypted = false
}

/// zip / 7z / rar など、圧縮ファイルの中身を読み出すための共通インターフェース。
/// 形式ごとの違いは各 Reader(CentralDirectoryZipReader など)の内部に閉じ込め、
/// 呼び出し側はこのプロトコルだけを見ればよいようにする。
// nonisolated: Xcode 26 (Swift 6.2)からの新規プロジェクトは既定で「Default Actor Isolation = MainActor」
// になっており、注釈のない型・関数は暗黙的にMainActor専用になる。ここから下のプロトコル・関数は
// すべてPageLoader(actor、メインスレッド外)から呼ばれるため、明示的にnonisolatedを付けている。
protocol ArchiveReading {
    /// アーカイブ内の全ファイルパス一覧(ディレクトリ自体は含まない)
    nonisolated func listFilePaths() throws -> [String]
    /// 指定パスのファイルをDataとして取り出す
    nonisolated func data(at path: String) throws -> Data
    /// 指定パスのファイルを、`limit` バイトまでDataとして取り出す。索引の申告か、**実際に伸長した量**が `limit` を超えたら
    /// `ArchiveReaderError.entryTooLarge` を投げる(伸長爆弾よけ。2026-12-18 にページの表示・書き出し・寸法の下調べ・サムネイル・
    /// 表紙の読み込み・書庫の中の PDF の上限をここへまとめた。それまでは申告だけを比べる所・全部読んでから比べる所があり、申告を
    /// 小さく偽ったエントリはメモリを使い切るまで伸長しえた)。
    ///
    /// 各 reader は `data(at:)` と同じ読み(格納のチャンクをそのまま持つ・読みの単位など、速さのための工夫)の中で数える。
    nonisolated func data(at path: String, limit: Int64) throws -> Data
    /// 指定パスのファイルの先頭maxByteCountバイトだけを取り出す(それより小さいエントリなら
    /// 全体)。画像のヘッダー(JPEGのSOFマーカー、PNGのIHDRチャンク等)だけを読めれば十分な
    /// 用途(PageLoader.pageSize/pageImageInfo)向け。
    ///
    /// 画像1枚を丸ごと伸長するコストは、ページ数ぶん積み上がると無視できない
    /// (ViewerViewModel.initは本を開いた直後に全ページの
    /// 縦横比を調べる)。実際に必要なのは先頭のごく一部だけなので、途中で打ち切れる形式では
    /// 打ち切る。
    ///
    /// 既定実装はdata(at:)による全体読みへのフォールバック。途中で伸長を打ち切れるかどうかは
    /// 形式・ライブラリ依存のため、対応できる実装(CentralDirectoryZipReader、SevenZipArchiveReader、RarArchiveReader ―― rar は
    /// 2026-10-25 から)だけが上書きする。
    nonisolated func dataPrefix(at path: String, maxByteCount: Int) throws -> Data
    /// 指定エントリの作成日時・更新日時(コンテキストメニュー「情報を見る」、ユーザー要望向け)。
    /// アーカイブ形式によって保持している情報が異なる: zip/7zは更新日時のみ(作成日時という
    /// 概念自体を持たない)、rarは両方持つ。取得できない項目はnil。エントリが見つからない場合は
    /// 両方nil。
    nonisolated func entryDates(at path: String) -> (created: Date?, modified: Date?)

    /// 指定エントリを展開したときのバイト数。実際に展開する**前**に大きさを知るための問い合わせ。
    ///
    /// 入れ子になった書庫を開くとき、その中身をメモリに載せてよいのか、一時ファイルへ
    /// 書き出すべきなのか、そもそも展開してよい大きさなのか(伸長爆弾よけ)を、
    /// 展開してしまう前に決める必要がある(NestedArchiveResolver参照)。3形式とも
    /// エントリの索引に非圧縮サイズを持っているため、追加のI/Oは発生しない。
    ///
    /// 取得できない場合はnil。呼び出し側は「分からない」を安全側(=メモリに載せない)へ
    /// 倒すこと。
    nonisolated func entryUncompressedSize(at path: String) -> Int64?

    /// このreaderが、エントリの取り出しのために**保持し続けている**展開用メモリ(バイト)。
    /// ページ画像や入れ子の書庫のキャッシュとは別に、ライブラリの内部に居座っているメモリで、
    /// リソースモニタに出すためのもの。
    ///
    /// zip/rarは0(チャンクごとに読み捨てる)。7zはフォークしたライブラリが「最後に読んだ
    /// ブロックのデコーダ」を次の読み取りのために持ち続けるので、そのLZMA辞書(書庫を作るときに
    /// 決まる。通常16〜64MB)+数百KBのバッファが常駐する(SevenZipArchiveReader参照)。
    /// 2026-09まではソリッドブロック全体が常駐していて上限見積りしか出せなかったが、いまは実値。
    nonisolated var residentDecompressionBufferBytes: Int { get }

    /// 書庫の中の全項目(フォルダ・リンクを含む)を**書庫の中の順番で**返す(ファイルブラウザの展開。段階 6)。
    nonisolated func entriesInArchiveOrder() throws -> [ArchiveEntryDescriptor]

    /// `entriesInArchiveOrder()` が書庫の項目を**最後まで**並べているか。zip は暗号化・破損した項目で一覧が止まる(ページのキーを
    /// 変えないため、本を読む側はそこまでを出す)。展開は、偽なら断る。
    nonisolated var listsAllEntries: Bool { get }

    /// ファイルの中身を、メモリへ丸ごと載せずにチャンクごとに `body` へ渡す(展開の書き込み)。
    /// `body` が投げたら伸長を打ち切ってその失敗を投げ直す(中止・書き込みの失敗・上限)。
    nonisolated func readEntry(at path: String, _ body: (Data) throws -> Void) throws

    /// ファイルを**書庫の中の順番で 1 回だけ**読み通す(展開)。ファイルごとに `visit(パス)` を呼び、nil なら読み飛ばし、
    /// 閉包を返せばそのファイルの中身をチャンクで渡す。閉包が投げたら止めて投げ直す。
    ///
    /// 既定は `entriesInArchiveOrder()` の順に `readEntry(at:)` を呼ぶ(zip は索引から直接引け、7z はフォークが前方へ読み進めるので、
    /// 1 件ずつ読んでも線形)。**rar は上書きする**: unrar の 1 件ずつの取り出しは毎回書庫を先頭から辿り、ソリッドでは読み飛ばす項目も
    /// 伸長するので、全件で書庫の大きさの 2 乗になった(180MB・60 ファイルのソリッドで 62 秒。2026-09-14 実測)。
    nonisolated func readEntriesInArchiveOrder(_ visit: (String) throws -> ((Data) throws -> Void)?) throws
}

/// 網越しに読む reader(StackNest の参照ファイルの本)。
///
/// ページは `pageData(at:priority:)` / `pageDataHoldingPermit(at:priority:)` で **async に**待つ(スレッドを塞がない)。
/// 要求の同時数は `requestGate` が絞る(StackNestRequestGate の型コメント。以前はページごとに `FileSystem` のスレッドを塞いで待ち、
/// 頼まれた数だけスレッドが増えた)。`ArchiveReading` の同期の口は応答が返るまでその場で待つので、PageLoader(actor)からは呼ばない。
/// `Sendable`(どのスレッドから呼んでもよい作り)であることを印の条件にする ―― ほかの reader は
/// スレッドセーフでなく actor の中から出せない。
///
/// `nonisolated` を付ける: 既定の分離が MainActor なので、付けないと準拠が MainActor に分離されたものと推論されうる。そうなると
/// PageLoader(actor)の上での `as? any RemoteArchiveReading` が実行時に失敗し(分離された準拠への動的なキャストは、その
/// actor の外では成り立たない)、網越しの reader が actor の上で読まれる。
nonisolated protocol RemoteArchiveReading: ArchiveReading, Sendable {
    /// この本の要求の同時数の門。
    var requestGate: StackNestRequestGate { get }
    /// 1 ページのバイト列(門の許可を取ってから待つ)。
    func pageData(at path: String, priority: RemotePageReadPriority) async throws -> Data
    /// 呼び出し側が門の許可を持っているときの `pageData(at:priority:)`。
    func pageDataHoldingPermit(at path: String, priority: RemotePageReadPriority) async throws -> Data
}

extension ArchiveReading {
    /// dataPrefix(at:maxByteCount:)の既定実装(プロトコルのコメント参照)。
    /// zip・7z・rar は先頭だけを伸長して打ち切る版で上書きしている。
    nonisolated func dataPrefix(at path: String, maxByteCount: Int) throws -> Data {
        try data(at: path)
    }

    /// data(at:)の既定実装: 上限なしの `data(at:limit:)`。
    nonisolated func data(at path: String) throws -> Data {
        try data(at: path, limit: .max)
    }

    /// data(at:limit:)の既定実装: 申告を比べ、`readEntry(at:)` のチャンクを数えながら溜め、超えた時点で伸長を打ち切る
    /// (rar は読み終えた大きさも確かめ、7z はフォークが申告で打ち切る版で上書きしている)。
    nonisolated func data(at path: String, limit: Int64) throws -> Data {
        try checkDeclaredSize(at: path, limit: limit)
        let declared = UInt64(max(entryUncompressedSize(at: path) ?? 0, 0))
        return try collect(limit: limit, declaredSize: declared) { try readEntry(at: path, $0) }
    }

    /// 索引の申告が `limit` を超えていれば投げる(伸長を始める前に断れるぶん)。
    nonisolated func checkDeclaredSize(at path: String, limit: Int64) throws {
        if let declared = entryUncompressedSize(at: path), declared > limit { throw ArchiveReaderError.entryTooLarge }
    }

    /// entryUncompressedSize(at:)の既定実装。3形式とも上書きしているため実際には使われないが、
    /// 将来ArchiveReadingの実装が増えたときに「サイズを答えられない」を選べるようにしておく。
    nonisolated func entryUncompressedSize(at path: String) -> Int64? { nil }

    /// readEntriesInArchiveOrder の既定実装(プロトコル側のコメント参照)。
    nonisolated func readEntriesInArchiveOrder(_ visit: (String) throws -> ((Data) throws -> Void)?) throws {
        for entry in try entriesInArchiveOrder() where entry.kind == .file {
            guard let consumer = try visit(entry.path) else { continue }
            try readEntry(at: entry.path, consumer)
        }
    }

    /// listsAllEntries の既定実装(rar・7z は、最後まで並べられなければ一覧そのものが投げる)。
    nonisolated var listsAllEntries: Bool { true }

    /// residentDecompressionBufferBytesの既定実装。バッファを抱えない形式は0。
    nonisolated var residentDecompressionBufferBytes: Int { 0 }
}

/// 対応する画像の拡張子。AVIFはmacOS Sonoma(14)以降でImageIOがシステム全体で
/// デコードに対応している(本アプリの対象macOS 15以降ではすべて対応)ため含めている。
nonisolated let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "tif", "tiff", "avif"]

/// 対応する圧縮アーカイブの拡張子
nonisolated let archiveExtensions: Set<String> = ["zip", "cbz", "rar", "cbr", "7z", "cb7"]

nonisolated func isImageFile(_ path: String) -> Bool {
    imageExtensions.contains((path as NSString).pathExtension.lowercased())
}

nonisolated func isArchiveFile(_ path: String) -> Bool {
    archiveExtensions.contains((path as NSString).pathExtension.lowercased())
}

/// macOSが書庫の中へ勝手に入れる、リソースフォーク/拡張属性の入れ物かどうか
/// (`__MACOSX/`以下のエントリ、および`._`で始まるAppleDoubleファイル)。
///
/// ユーザー報告 2026-09-03: 拡張属性の付いたフォルダをFinderの「圧縮」で固めたcbzには
/// `__MACOSX/B_src/._001.jpg`のようなエントリが入る。**拡張子が.jpgのため`isImageFile`を
/// 通ってしまい**、3ページの本が6ページになり、実体は画像ではないので開けないページが
/// 交互に並ぶ(書き出すと出力先にも`._001.jpg`として出る)。中身はAppleDouble形式の
/// メタデータであって画像ではないため、ページの数え上げからも、サイドパネルの本の中身
/// ブラウザからも除外する。
///
/// フォルダの本には同じ問題が無い ―― `FileManager`の列挙を`.skipsHiddenFiles`付きで
/// 呼んでいるため、`.DS_Store`も`._`で始まるファイルも最初から返ってこない。
/// 書庫のエントリ一覧にはその仕組みが無いので、ここで自分で弾く。
///
/// 判定はパスの要素単位で行う。`__MACOSX`は常に書庫の最上位に置かれるが、入れ子の書庫の
/// 中にも同じ構造が現れうるため、先頭要素だけを見るのでは足りない。
nonisolated func isAppleDoubleEntry(_ path: String) -> Bool {
    path.split(separator: "/").contains { $0 == "__MACOSX" || $0.hasPrefix("._") }
}

/// 書庫の中の隠しファイル・隠しフォルダかどうか(パスの要素のどれかが`.`で始まる)。
///
/// フォルダの本では`FileManager`の列挙を`.skipsHiddenFiles`付きで呼んでいるため、
/// ドット始まりのファイルも、ドット始まりのフォルダの中身も(そこへ降りていかないので)
/// 最初から返ってこない。同じ中身を書庫に固めた途端に`.hidden/001.jpg`や`.001.jpg`が
/// ページとして現れるのは非対称なので、書庫の側でも同じように弾く。
///
/// 書庫のエントリには「隠し属性」に当たるものが実質無く(zipのDOS属性は読んでいない)、
/// 判定できるのはドット始まりという命名だけ。`__MACOSX`はドット始まりではないため、
/// AppleDoubleの判定(isAppleDoubleEntry)はこれとは別に要る。
nonisolated func isHiddenArchiveEntry(_ path: String) -> Bool {
    path.split(separator: "/").contains { $0.hasPrefix(".") }
}

/// 書庫のエントリのうち、ページの数え上げ(BookLoader.collectPages)からも、サイドパネルの
/// 本の中身ブラウザ(BookInternalBrowsing)からも外すもの。
///
/// **この2箇所は必ず同じ判定を使うこと。** 片方だけに足すと、ページには無いものが
/// ブラウザにだけ並ぶ(あるいはその逆)という食い違いが出る。
nonisolated func isExcludedArchiveEntry(_ path: String) -> Bool {
    isAppleDoubleEntry(path) || isHiddenArchiveEntry(path)
}

/// PDFファイルかどうか。PDFは中身を展開するアーカイブではなく、1ファイルの中に複数ページを
/// 直接持つ形式のため、アーカイブ(archiveExtensions)とは別に扱う(BookLoader.load、
/// PageLoader.decodedImage参照)。
nonisolated func isPDFFile(_ path: String) -> Bool {
    (path as NSString).pathExtension.lowercased() == "pdf"
}

/// EPUBファイルかどうか。EPUB自体はzipコンテナ(=archiveExtensionsのzip/cbzと読み出し方法は
/// 共通)だが、「zip内の画像ファイルを名前順に並べる」だけのcbz/cbrとは異なり、
/// container.xml/package documentが定義する正しい読み順(spine)を解決する必要があるため、
/// archiveExtensionsには含めず、BookLoader.loadという専用の読み込み経路にしている
/// (詳細はEpubStructureResolver.swift参照)。
nonisolated func isEpubFile(_ path: String) -> Bool {
    (path as NSString).pathExtension.lowercased() == "epub"
}

/// ファイルが自分でページ順を持つ本(PDF・EPUB)の名前か。
nonisolated func isDocumentFileName(_ path: String) -> Bool { isPDFFile(path) || isEpubFile(path) }

/// 本のファイル(書庫・PDF・EPUB)の名前か。
nonisolated func isBookFileName(_ path: String) -> Bool { isArchiveFile(path) || isDocumentFileName(path) }

/// 書庫の形式。拡張子だけで決まり、「どのReader実装を使うか」「メモリ上のDataから直接
/// 開けるか」の判断をこの1箇所に集約する(makeArchiveReader / NestedArchiveResolver)。
/// 対応形式を増やすときに触るのはarchiveKind(forFileName:)とarchiveExtensionsだけで済む。
nonisolated enum ArchiveKind {
    case zip
    case sevenZip
    case rar

    /// メモリ上のDataからそのまま開けるか(makeArchiveReader(kind:data:)が使えるか)。
    ///
    /// いまは3形式ともtrue。zipはZIPFoundationがData版のAPIを持ち、rar/7zは2026-09に
    /// ライブラリをフォークしてData版の入口を足した(qoo-oji/Unrar.swiftの`RAROpenArchiveMem`、
    /// qoo-oji/SevenZip.swiftの`7zMemInStream`)。それまではunrarのRAROpenArchiveExもLZMA SDKの
    /// InFile_Openもファイルパスしか受け付けず、入れ子のrar/7zは一時ファイルへ書き出すほか
    /// なかった。入れ子の書庫がディスクに出るかどうかは、形式ではなく大きさ(環境設定の
    /// メモリ上限)だけで決まる(NestedArchiveResolver.materialize参照)。
    /// 将来「Dataから開けない形式」を足すときのために、判定そのものは残してある。
    var opensFromMemory: Bool { true }
}

/// ファイル名の拡張子から書庫の形式を返す。書庫ではない(対応していない)ならnil。
///
/// EPUBをzip扱いにしているのは、EPUB自体がzipコンテナで読み出し方法が同じだから
/// (ページの読み順の解決はBookLoader.load/EpubStructureResolver側の責務で、
/// ここでは単なるzip展開として扱ってよい)。
nonisolated func archiveKind(forFileName fileName: String) -> ArchiveKind? {
    switch (fileName as NSString).pathExtension.lowercased() {
    case "zip", "cbz", "epub":
        return .zip
    case "7z", "cb7":
        return .sevenZip
    case "rar", "cbr":
        return .rar
    default:
        return nil
    }
}

/// ディスク上の書庫ファイルを開いて、適切な ArchiveReading の実装を返す。
///
/// - Parameter stagesWholeFile: ネットワークボリューム上の書庫なら、残りを裏で手元へ取り寄せ始める(ビューアで本を開いた
///   PageLoader だけが true。一覧の絵・表紙・ComicInfo のように最初の数ページしか読まない読みでは、フォルダを表示した
///   だけで中の本を丸ごと取り寄せないよう false。`FileSystem.openForReading` の expectsToReadAll)。
nonisolated func makeArchiveReader(for url: URL, stagesWholeFile: Bool = false) throws -> ArchiveReading {
    // StackNest の本の参照ファイル。書庫の分類(ArchiveKind・archiveExtensions)には入れず、ディスク上のファイルから
    // reader を作るこの入口だけで分ける ―― 分類に入れると、書庫の中の参照ファイルが入れ子の書庫として開かれ(中の鍵で知らない
    // 宛先へ要求を出す)、ファイルブラウザの「展開」にも出てしまう。ページは StackNest の API から読むので、ネットワーク
    // ボリュームの読み込み層(`FileSystem.openForReading`)も通さない(参照ファイルそのものは数百バイトで、読むのは作るときの 1 回だけ)。
    if isHandoffFile(url.lastPathComponent) {
        return try StackNestReferenceReader(referenceFileURL: url)
    }
    guard let kind = archiveKind(forFileName: url.lastPathComponent) else {
        throw ArchiveReaderError.cannotOpen
    }
    return try makeArchiveReader(kind: kind, url: url, stagesWholeFile: stagesWholeFile)
}

/// 形式が既に分かっている場合の版(NestedArchiveResolverが一時ファイルを開くときに使う。
/// 一時ファイルの拡張子は元のエントリ名から付け直しているが、形式は取り出した時点で
/// 確定しているので、そちらを信じるほうが素直)。
///
/// **書庫はボリュームを問わず窓口の読み手(`FileSystem.openForReading`)で読む**(2026-12-17。それまで読み手を渡すのはネットワーク上の
/// 書庫と zip だけで、手元の 7z・rar はパッケージに場所を渡していた)。ネットワーク上なら窓口が読み込み層(StagedFileSource。
/// 2026-09-24、.claude/plans/network-volume-study.md)を選ぶ。本の読み込み・ビューア・サイドパネル・ComicInfo・一覧の絵・表紙・展開は、
/// どれもここ(か `makeArchiveReader(for:)`)で書庫を開くので、呼び出し側は読み方の違いを知らなくてよい。ページのキー
/// (`PageRef.id`/`sortKey`)は変わらない(読み手は reader の中の話で、`ArchiveLocator` はファイルのパスのまま)。
///
/// **zip はローカルでも `CentralDirectoryZipReader` で読む**(2026-10-25 のハング・クラッシュの監査 #1・#6)。ZIPFoundation
/// は、(1) 終端レコード(EOCD)が無いファイル ―― 中身が RAR の .cbz・途中までのコピー ―― で、ファイル全体を
/// 末尾から 1 バイトずつ fseek + fread で遡り(100MB で約 100 秒、中止も効かない。フォルダをアイコン表示するだけでサムネイル作りから
/// 届いた)、(2) ZIP64 の位置・大きさに 2^63 以上の値を書いた書庫で `off_t(…)` / `Int64(…)` が trap した。どちらもネットワーク側の
/// reader では直してあった(探す範囲は末尾 22+65535 バイト、書庫の値はあふれない形で比べる)。答えは ZIPFoundation と一致させてあり
/// (`NetworkVolumeReadingTests` がフィクスチャ全件で突き合わせる)、違いは型コメントの 3 つ(途中のローカルヘッダーだけが壊れた
/// 書庫ではページが増えて読めないページになる・末尾に 64KB を超えるゴミが付いた zip は開けない・Info-ZIP Unicode Path 拡張欄の
/// 名前を推定より優先する)だけ。
nonisolated func makeArchiveReader(kind: ArchiveKind, url: URL, stagesWholeFile: Bool = false) throws -> ArchiveReading {
    let file = try FileSystem.openForReading(url, expectsToReadAll: stagesWholeFile)
    switch kind {
    case .zip:
        return try CentralDirectoryZipReader(file: file)
    case .sevenZip:
        return try SevenZipArchiveReader(file: file)
    case .rar:
        return try RarArchiveReader(file: file)
    }
}

/// メモリ上のDataから書庫を開く(入れ子の書庫用。NestedArchiveResolver.materialize参照)。
///
/// **渡すDataは必ず独立した実体にすること**(3つのreaderともDataを保持するか読み出しのたびに借りるので、親のバッファのスライスを渡すと
/// 親の全バイトが道連れで常駐する)。`ArchiveReading.data(at:)`の返り値をそのまま渡すぶんには
/// 問題ない。
///
/// zip は `CentralDirectoryZipReader` で読む(上の `makeArchiveReader(kind:url:stagesWholeFile:)` のコメント。入れ子の zip も
/// 細工された ZIP64 の値で ZIPFoundation が trap した)。
nonisolated func makeArchiveReader(kind: ArchiveKind, data: Data) throws -> ArchiveReading {
    switch kind {
    case .zip:
        return try CentralDirectoryZipReader(file: ReadableFile(data: data))
    case .sevenZip:
        return try SevenZipArchiveReader(data: data)
    case .rar:
        return try RarArchiveReader(data: data)
    }
}

/// 目的のバイト数に達したことを伝えるためだけの内部エラー。読み出し側は「途中で止める」APIを持たないが、チャンクを受け取る
/// クロージャがthrowできるので、それを打ち切りの合図として使い、`collectPrefix` で握り潰す。
private nonisolated struct PrefixReached: Error {}

/// `read` が流すチャンクを `maxByteCount` まで溜めて返す(達したら打ち切る)。
nonisolated func collectPrefix(
    upTo maxByteCount: Int, declaredSize: UInt64, _ read: (_ consume: (Data) throws -> Void) throws -> Void
) throws -> Data {
    guard maxByteCount > 0 else { return Data() }
    var result = Data(reservingDeclaredSize: min(declaredSize, UInt64(maxByteCount)))
    do {
        try read { chunk in
            result.append(chunk.prefix(maxByteCount - result.count))
            if result.count >= maxByteCount { throw PrefixReached() }
        }
    } catch is PrefixReached {
        // 必要なぶんが読めたので打ち切っただけ。正常系。
    }
    return result
}

/// `read` が流すチャンクを全部溜めて返す。伸長した量は足すたびに `limit` と比べ、超えたら `entryTooLarge` で打ち切る
/// (deflate の出力は申告に縛られないので、ここで数えないと、申告を小さく偽ったエントリが際限なく伸びる)。
nonisolated func collect(
    limit: Int64, declaredSize: UInt64, _ read: (_ consume: (Data) throws -> Void) throws -> Void
) throws -> Data {
    var result = Data(reservingDeclaredSize: declaredSize)
    try read { chunk in
        guard Int64(result.count) + Int64(chunk.count) <= limit else { throw ArchiveReaderError.entryTooLarge }
        result.append(chunk)
    }
    return result
}

private nonisolated extension Data {
    /// 書庫の申告の大きさぶんを先に確保した空のデータ。申告は細工・破損で天文学的な値になりうるので、確保は 64MB まで
    /// (再確保を減らすためだけのもので、足りなければ足すたびに伸びる)。
    init(reservingDeclaredSize declared: UInt64) {
        self.init()
        reserveCapacity(Int(Swift.min(declared, 64 * 1024 * 1024)))
    }
}
