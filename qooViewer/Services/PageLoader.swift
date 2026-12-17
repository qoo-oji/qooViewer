import Foundation
import CoreGraphics
import os
import StackNestViewerKit

/// 1ページ分の画像ファイル情報(コンテキストメニュー「情報を見る」、ユーザー要望)。
/// PageLoader.pageImageInfo(at:)が、ピクセルデコードを伴わないヘッダー読み取りだけで
/// 組み立てる。PDFソースの場合はcolorModel/colorProfileName/hasAlphaChannel/fileSizeBytesが
/// 常にnilになる(独立した画像ファイルではなく、PDF自体の1ページのため。pageImageInfo(at:)の
/// コメント参照)。
struct PageImageInfo {
    let fileName: String
    /// 例: "JPEG"、"PDF"。
    let formatDescription: String
    /// 見たときの幅・高さ(利用者がページの向きを記録していれば、その向きで ―― PageLoader.pageImageInfo(at:))。
    var pixelWidth: Int
    var pixelHeight: Int
    /// 例: "RGB"、"Gray"、"CMYK"。取得できない場合はnil。
    let colorModel: String?
    /// 画像ファイル自体のバイト数(アーカイブ内エントリは展開後のサイズ)。PDFはnil。
    let fileSizeBytes: Int64?
    /// ファイル(アーカイブ内エントリの場合はアーカイブファイル自体)が置かれている場所。
    /// アーカイブ内エントリでは、アーカイブファイルのフルパスにエントリのアーカイブ内
    /// フォルダパスを続けたもの(pageImageInfo(at:)のコメント参照)。取得できない場合はnil。
    let location: String?
    /// アーカイブ形式によっては取得できない(ArchiveReading.entryDates(at:)のコメント参照)。
    let createdDate: Date?
    let modifiedDate: Date?
    /// ICCカラープロファイル名(例: "sRGB IEC61966-2.1")。取得できない場合はnil。
    let colorProfileName: String?
    let hasAlphaChannel: Bool?
}

/// 1冊分のページ画像の読み込みを担当するactor。
///
/// - アーカイブの読み込み(ArchiveReading)はスレッドセーフではないため、
///   actorによる排他制御下でのみ触る。
/// - デコード自体(ImageDecoder.decode)はCPU負荷が高いため、actorの外の
///   バックグラウンドタスクで行い、他のページの読み込みリクエストをブロックしないようにする。
/// - 結果はPagePixelCache(上限付きの厳密なLRU)に保存する。上限を超えた分と、メモリが
///   逼迫したときは古いものから自動的に捨てるため、際限なくメモリを消費し続けない。
/// - 現在ページの前後を先読み(プリフェッチ)し、ページ送りの体感速度を上げる。
///   スクロールが速くて不要になった先読みはキャンセルする。
actor PageLoader {
    /// varなのは、updateBook(_:)でViewerViewModelから最新のbookを渡し直せるようにするため
    /// (詳細はupdateBook(_:)のコメント参照)。
    private var book: MangaBook

    /// 本単位で記憶されたコントラスト補正設定(BookLayoutSettings.contrastCorrectionEnabled)。
    /// trueの間、decodedImage(for:maxPixelSize:)がデコード直後の画像にContrastCorrector.applyを
    /// かける(カラーページの判定・除外自体はContrastCorrector側が行う)。ViewerViewModelの
    /// initで本を開いた時点の値を渡し、以後setContrastCorrectionEnabled(_:)で変更を反映する。
    private var contrastCorrectionEnabled: Bool

    /// この本の書庫を解決する係(入れ子の書庫は必要になった時に取り出す)。
    /// **このactor専用のインスタンス**で、他の隔離ドメインとは共有しない
    /// (NestedArchiveResolverの型コメント参照)。
    private let resolver: NestedArchiveResolver
    /// PDFファイルごとにCGPDFDocumentを使い回す(アーカイブのreaders同様、actorの外から
    /// 同時に触られることはないため安全に直列化される)。
    private var pdfDocuments: [String: CGPDFDocument] = [:]
    /// メモリ上に中身を抱えているPDF(書庫の中のPDF)のキーを、使った順に並べたもの
    /// (末尾が直近)。ディスク上のPDFはmmapで読まれるためここには入れない
    /// (pdfDocument(for:)のコメント参照)。
    private var inMemoryPDFKeys: [String] = []
    /// メモリ上に同時に載せておく書庫内PDFの本数。1本あたりPDFファイルのバイト列を
    /// 丸ごと抱えるため、入れ子の書庫(NestedArchiveResolver.Limits.maxOpenReaders)より
    /// 更に絞ってある。見開き2ページが別々のPDFにまたがっても取り出し直しが起きない数。
    private static let maxInMemoryPDFDocuments = 3
    /// 進行中の先読み。範囲外になったときに、ラッパーのTaskだけでなくその内側で走っている
    /// 実際の読み込み(inFlightTasks)も打ち切れるよう、対応するキーを一緒に覚えておく
    /// (cancellableInFlightKeysのコメント参照)。indexからその都度book.pagesを引いて求める
    /// 方式にしないのは、先読みを始めてから範囲外になるまでの間にupdateBook(_:)でページの
    /// 並びが変わりうるため。
    private struct PrefetchEntry {
        let task: Task<Void, Never>
        let inFlightKey: String
        /// どの先読みの控えか(`clearPrefetchTask`。同じページの控えを、取り消した前の先読みが消さないため)。
        let token: UUID
    }
    private var prefetchTasks: [Int: PrefetchEntry] = [:]
    /// 進行中の読み込み(アーカイブ展開+デコード)を、ページ+キャッシュの組ごとに覚えておく。
    /// 例えば先読み中のページへちょうどページ送りしたとき、先読みタスクの結果を待たずに
    /// 同じページをもう一度アーカイブ展開・デコードしてしまうと、無駄な二重作業になるうえ
    /// アーカイブ展開(actorで直列化される)が詰まって他のページの表示も遅れてしまう。
    /// そのため、同じページへの読み込みが既に進行中ならその結果を待ち合わせる(合流させる)。
    private var inFlightTasks: [String: Task<PagePixelBuffer?, Never>] = [:]

    /// inFlightTasksのうち、「prefetch(around:)が起点で始まり、まだ実際の表示要求が合流して
    /// いない」もののキー。この集合に含まれる読み込みだけは、途中で打ち切ってよい。
    ///
    /// バグ修正: image(at:)がinFlightTasks用に作る`Task { ... }`は非構造化タスクであり、
    /// **キャンセルを継承しない**(Swiftの仕様。実機相当の最小コードでも確認した)。そのため
    /// prefetch(around:)が先読み範囲から外れたタスクをcancel()しても、その内側で走っている
    /// decodedImage(for:maxPixelSize:)のTask.isCancelledは常にfalseのままで、
    /// 「スクロールが速くて不要になった先読みはキャンセルする」「表示されないとわかっている
    /// ページのデコードでCPUを使い切ってしまうのを防ぐ」という、このクラスが謳っている挙動は
    /// 実際にはimage(at:)冒頭の「まだ始めていない場合」にしか効いていなかった。
    ///
    /// 内側のタスクを直接cancel()すれば意図通りに効くが、そのタスクは同じページを要求した
    /// 他の呼び出しと共有される(dedup)ため、無条件に打ち切ると「実際に表示しようとしている
    /// ページ」の読み込みまで巻き込んでnilを返してしまう。そこで、打ち切ってよいのは
    /// 「先読みが始めた、かつ実表示の要求がまだ合流していない」ものだけに限定する。
    private var cancellableInFlightKeys: Set<String> = []

    /// pageSize(at:)の結果を、page.id(内容ベースの安定したキー。imageCacheと同じ)で覚えておく。
    ///
    /// pageSize(at:)はピクセルデコードこそ伴わないが、ヘッダーを読むためにrawData(for:)で
    /// 画像の生データを取り出す必要があり、アーカイブ本(zip/rar/7z)ではこれがエントリの
    /// 完全な展開になる(ZipArchiveReader.data(at:)参照)。一方、呼び出し元である
    /// ViewerViewModelの横長判定は、本を開いた直後の全ページ先読み判定
    /// (warmUpWideImageCacheForEntireBook)・表示のたびの周辺ページ判定(primeWideImageCache)・
    /// 自動レイアウト計算(wideImageAspectRatios)と、同じページへ複数の経路から到達しうる。
    /// 呼び出し側にもキャッシュ(wideImageCache)はあるが、あちらは判定結果(Bool)を持つもので、
    /// 複数の経路が同時に走った場合は同じページの展開が重複しうる。幅・高さはページの内容が
    /// 同じである限り不変なので、ここで素直に覚えておく。
    ///
    /// 画像本体と違いメモリをほとんど使わない(1ページあたり整数2つ)ため、NSCacheではなく
    /// 素のDictionaryでよい。コントラスト補正の切り替え(setContrastCorrectionEnabled)でも
    /// ピクセル寸法は変わらないため、そちらでは破棄しない。
    private var pageSizeCache: [String: (width: Int, height: Int)] = [:]
    /// pageSizeCacheに、まだディスク(BookPageListCache.Entry.pageSizes)へ書いていない
    /// 寸法があるか(persistPageSizesIfNeededの判定)。
    private var hasUnpersistedPageSizes = false

    /// 表示・サムネイルのために読んだ書庫内エントリのバイト列から取ったヘッダー情報と、
    /// そのバイト数。キーはheaderCacheKey(for:)。
    ///
    /// 「情報を見る」の先取り(pageImageInfo)と寸法の問い合わせ(pageSize)は、以前は同じページを
    /// 書庫からもう一度取り出していた。ソリッド7zでは、表示のための先読みが進んだ後にそれを
    /// 行うと「後方読み」になり、辞書の外ならブロック先頭からのやり直しになる(監査 2026-09-04。
    /// SevenZipArchiveReaderの型コメント参照)。ヘッダーの解析は一瞬なので、バイト列が手元に
    /// あるうちに取っておく。
    private var headerInfoCache: [String: (header: ImageDecoder.HeaderInfo, byteCount: Int)] = [:]
    /// StackNest の参照ファイルの本の reader(`stackNestReader(for:at:)`)。
    private var cachedStackNestReader: StackNestReferenceReader?

    /// 本全体の下調べ(scanPage)が進行中か。beginWholeBookScan/endWholeBookScanで切り替える。
    private var isWholeBookScanActive = false
    /// 下調べ専用のreader(ルートが7zの本だけ。scanReaderIfAvailable参照)。下調べの間だけ持つ。
    private var scanReader: ArchiveReading?
    /// 下調べ専用の reader で FileSystem の上の取り出しが走っている間 true(`scanPage`。reader を 2 本のスレッドで同時に使わない)。
    private var isScanReadInFlight = false
    /// ルートが rar の本の下調べの読み通し(`startRarScanIfNeeded`)が走っている間 true。
    private var isRarScanRunning = false
    /// 読み通しが寸法を届ける相手のページ(`waitForRarScan` はこの中のページだけ待つ)。
    private var rarScanPageIDs: Set<String> = []
    /// 読み通しを止める旗(下調べの終わり・本を閉じたとき)。
    private var rarScanCancellation: Cancellation?
    /// loadPersistedPageSizesで寸法が1つでも戻ってきたか(=この本の下調べは初回ではない)。
    /// 初回の下調べだけは、寸法が既に分かっているページも読む(scanPage参照)。
    private var hadPersistedPageSizes = false

    /// 進行中のpageSize(at:)を、ページごとに覚えておく(image(at:)のinFlightTasksと同じ考え方)。
    /// pageSizeはactorの外へ処理を逃がすようになった=途中で中断点(await)を挟むため、同じページ
    /// への問い合わせが複数の経路(warmUpWideImageCacheForEntireBook / primeWideImageCache /
    /// wideImageAspectRatios)から重なると、キャッシュに入る前に二重に読み込みうる。
    private var inFlightPageSizeTasks: [String: Task<(width: Int, height: Int)?, Never>] = [:]

    /// 網越しの読み込み(StackNest の本のサムネイルと寸法)を待っている人の札(`awaitRemote`)。鍵は読み込みの鍵。
    ///
    /// **actor の状態ではなく、ロックで守る帳簿**(`RemoteWaitBook`。2026-10-25)。取り消しの閉包はその場で(取り消した側のスレッドで)
    /// 札を返し、最後の 1 人なら読み込みを取り消す。以前は閉包が `Task { await leaveRemoteWait(…) }` で actor の順番を待ってから
    /// 取り消していたので、取り消しから読み込みの取り消しまでの間がスケジューラ次第で空き、その間に、先に飛んでいた取り寄せの取り消しで
    /// 空いた門の枠を、まだ取り消しの届いていない待ちが受け取って StackNest へ要求を送った(CI で、取り消した 10 件のうち 6〜7 件が
    /// 届いた。StackNestRequestGate の型コメント)。
    private nonisolated let remoteWaiters = RemoteWaitBook()

    /// 画像のヘッダー解析のために読む先頭バイト数。JPEGのSOFマーカー・PNGのIHDRチャンクなどは
    /// ファイル先頭のごく近くにあるが、EXIF/ICCプロファイルが大きい画像ではSOFがその後ろへ
    /// 押し出されるため、ある程度の余裕を持たせる。ここで足りずにヘッダーを読み取れなかった
    /// 場合は、呼び出し側がエントリ全体の読み込みへフォールバックする(pageSize/pageImageInfo参照)。
    private static let headerProbeByteCount = 128 * 1024

    /// 1枚のページ画像として展開してよい、書庫内エントリの非圧縮サイズの上限(512MB)。
    ///
    /// 細工された書庫(zip/cbz・rar/cbr・7z/cb7、およびzipコンテナのEPUB)は、数KBの
    /// 圧縮エントリが数GBに展開されるよう申告できる(いわゆる解凍爆弾)。本を開くと現在の
    /// 見開きに加えて前後ページを先読みするため、この歯止めが無いと**細工した本を「開くだけ」で**
    /// 巨大確保が走りアプリが落ちる。実在するマンガのページ画像は高解像度スキャンでも
    /// せいぜい数十〜百数十MBで、この上限に達することはない。上限を超えるエントリは
    /// 「読めなかったページ」として扱う(壊れた書庫と同じ扱い)。
    /// NestedArchiveResolverが入れ子の書庫に設けている`maxSingleArchiveBytes`(4GB)の、
    /// 1枚の画像版にあたる安全弁。
    private static let maxDecodableEntryBytes: Int64 = 512 * 1024 * 1024

    // countLimitは64。環境設定の「先読みする画像数」は最大10まで設定できるため、
    // 前後合わせて最大22枚(2*10+見開きの2)が先読み対象になる。枚数の上限はその数倍の余裕を
    // 持たせ、実質的な上限はtotalCostLimit(メモリ量)に任せる。
    //
    // ■ 3つのキャッシュが持つのはCGImageではなくPagePixelBuffer
    // 以前はCGImage(をCGImageBoxに包んだもの)を入れていた。表示したCGImageが生きている限り
    // CoreAnimation側に同じ大きさのコピーが2つ残り続けるため、キャッシュの真のコストは
    // コスト計算の3倍になっていた(PagePixelBufferの型コメント参照)。ピクセルのバイト列だけを
    // 持ち、表示のたびに使い捨てのCGImageを作る形に変えてある。コストはbyteCount
    // (グレースケールなら1バイト/画素)で数えるので、上限の数字がそのままメモリの上限になる。
    //
    // totalCostLimitは環境設定「キャッシュ」の「メモリに残しておくページ画像」で決まる
    // (init / setImageCacheLimit参照)。
    //
    // ■ 3つともNSCacheではなくPagePixelCache(自前の厳密なLRU)
    // 以前はNSCacheだった。NSCacheは上限に達したときにどれを追い出すか約束せず、先読みした
    // ばかりの隣のページが追い出されて遠い古いページが残る現象を、サイドパネルのリソース
    // モニタで実際に観測した。また現在の合計コストも中身のキーも教えてくれないため、
    // モニタが「上限に対していま何MB・何枚」「前後何ページが残っているか」を出せなかった。
    // 詳細はPagePixelCacheの型コメント参照。
    private let imageCache = PagePixelCache(countLimit: 64)

    private let thumbnailCache = PagePixelCache(
        countLimit: 300,
        totalCostLimit: PageLoader.thumbnailCacheLimitBytes
    )

    /// ページ一覧(グリッド)専用のサムネイルキャッシュ。進捗バー用のthumbnailCache(固定240px)とは
    /// 別に持つ。グリッドはスライダーでセルを最大320ptまで拡大でき、その解像度は可変(セルの高さ×
    /// 画面倍率)。同じページでも要求サイズが違えば別物なので、キーにサイズを含める("id|px")。
    /// 1枚が大きくなりうるぶん、進捗バー用より枚数上限は控えめ・総容量は多めにしてある。
    private let gridThumbnailCache = PagePixelCache(
        countLimit: 200,
        totalCostLimit: PageLoader.gridThumbnailCacheLimitBytes
    )

    /// 進捗バー用サムネイル(thumbnailCache)の容量上限(約60MB)。リソースモニタが
    /// 「上限に対する実使用量」を出すために公開している。
    static let thumbnailCacheLimitBytes = 60 * 1024 * 1024
    /// 拡大サムネイル(gridThumbnailCache)の容量上限(約128MB)。同上。
    static let gridThumbnailCacheLimitBytes = 128 * 1024 * 1024

    /// サムネイルの永続キャッシュ(ThumbnailDiskCache)を引くためのキー。
    ///
    /// initでは作らず、最初に必要になった時点(thumbnailDiskKey()の呼び出し時)で作る。
    /// キーの生成にはソースファイルの更新日時・サイズの問い合わせ(stat)が伴い、
    /// PageLoaderのinitはactorのinitなので**呼び出し側のスレッド上で同期実行される**。
    /// ViewerViewModel.init / BookLayoutEditorViewModelはメインアクター上でPageLoaderを
    /// 作るため、initで問い合わせると、応答しないネットワークボリューム上の本を開いたときに
    /// メインスレッドがそのまま止まる。actorのメソッドの中ならメインアクターの外で動く。
    ///
    /// コントラスト補正を切り替えたら作り直す必要があるため、
    /// setContrastCorrectionEnabled(_:)でnilに戻す。
    private var cachedThumbnailDiskKeys: [CGFloat: ThumbnailDiskCache.BookKey] = [:]

    /// サムネイルのディスクキャッシュ(ThumbnailDiskCache)を読み書きするか。
    /// シークレットウインドウ(AppState.isPrivateWindow)で開いた本はfalseで、読みも書きもしない
    /// (読むだけでも、ヒットしたファイルの更新日時を触るため)。メモリ上のキャッシュは本を閉じれば
    /// 消えるので、そちらは通常どおり使う。
    private let usesThumbnailDiskCache: Bool
    /// サムネイルのディスクキャッシュを読み書きするときの値(2026-12-16、要求 Q38)。`usesThumbnailDiskCache` が偽(シークレットウインドウ・
    /// 記録を残さない本・StackNest の本)か、**読み書きする瞬間に**本がシークレットフォルダの中なら `.discarded` で、読みも書きもしない。
    /// 以前は書き出し・編集ウインドウの呼ぶ側がシークレットフォルダを判定して `usesThumbnailDiskCache` に混ぜていた。
    private var diskCacheRecording: Recording { Recording.of(bookID: book.id, leavesNoRecord: !usesThumbnailDiskCache) }
    /// ディスクキャッシュの置き場所(BookDiskCaches。テストは一時フォルダのものを渡す)。`usesThumbnailDiskCache` が false なら触らない。
    private let diskCaches: BookDiskCaches
    /// ネットワークボリューム上の本の残りを裏で取り寄せるか(init のコメント)。
    private let stagesWholeFile: Bool
    /// リソースモニタの「メモリ」の内訳への届け出(MemoryUsageRegistry)。読み込みを手放したら外す(`releaseAllResources`)。
    /// `memoryOwnerID` は、同じ本の行へ項目を足す側(ビューアの拡大の画像)と、このウインドウの本を見分けるモニタが使う。
    private nonisolated let memoryRegistration = MemoryUsageRegistration()
    nonisolated var memoryOwnerID: UUID { memoryRegistration.ownerID }
    /// 下調べ専用の reader(`scanReader`)の 7z のデコーダが抱えているメモリ。reader はスレッド安全でないので、FileSystem の上で
    /// 使っていない間(`isScanReadInFlight` が false のとき)に actor の上で読んでここへ控える(`cacheStatistics` が読む)。
    private var scanReaderDecoderBytes = 0

    /// - Parameter imageCacheLimitBytes: ページ画像のメモリキャッシュ(imageCache)の上限。
    ///   画面から作る場合は環境設定「キャッシュ」の値を渡す(AppPreferences.pageImageCacheLimitBytes)。
    ///   書き出し(CbzExporter/PDFExporter/EpubExporter)のように、ページキャッシュを実質使わず
    ///   環境設定にも触れられない(nonisolated)経路は既定値のままでよい。
    /// - Parameter memoryUsageRole: リソースモニタの「メモリ」の内訳に出す名前と機能(MemoryUsageRegistry)。アプリの中で作るときは
    ///   必ず渡す(既定の `.otherBookReading` は「どの機能か分からない読み込み」として出る)。テストでは届け出ない。
    init(
        book: MangaBook,
        contrastCorrectionEnabled: Bool = false,
        usesThumbnailDiskCache: Bool = true,
        diskCaches: BookDiskCaches = .shared,
        imageCacheLimitBytes: Int = Int(AppPreferences.defaultPageImageCacheLimitMB) * 1024 * 1024,
        nestedArchiveMemoryLimitBytes: Int = AppPreferences.defaultNestedArchiveMemoryLimitBytes,
        stagesWholeFile: Bool = false,
        memoryUsageRole: MemoryUsageRole = .otherBookReading,
        rotationOverrides: [String: Int] = [:]
    ) {
        self.book = book
        self.contrastCorrectionEnabled = contrastCorrectionEnabled
        self.rotationOverrides = rotationOverrides.mapValues(PageRotation.normalized)
        // StackNest の参照ファイルの本はサムネイルをディスクに残さない(2026-10-18 のレビュー): 鍵を掛けられる StackNest の
        // ライブラリや中継したリモートの本のページの縮小画像が、StackNest の施錠や鍵の期限と関係なく qooViewer の Caches に
        // 残り続ける。中身の目印(更新日時・大きさ)も無く、同じパスに別の本が来ると前の本の絵が出うる。メモリの上のキャッシュは使う。
        self.usesThumbnailDiskCache = usesThumbnailDiskCache && book.stackNestReference == nil
        self.diskCaches = diskCaches
        self.stagesWholeFile = stagesWholeFile
        // ネットワークボリューム上の本を、開いたら残りを裏で手元へ取り寄せるか(読み進めるうちにいずれ全部要る。
        // `FileSystem.openForReading` の expectsToReadAll 参照)。**本をめくる画面だけ**(ビューア・ブックマークとレイアウトの編集)。
        // 以前は常に取り寄せていたので、コレクションの表紙・ファイルブラウザの表紙ページのサムネイルを 1 枚作るたびに、本を
        // 丸ごとネットワークから取り寄せていた(2026-09-27 の監査)。書き出しは全ページを順に読むので、要るぶんの取り寄せで足りる。
        self.resolver = NestedArchiveResolver(
            limits: .standard(inMemoryBytes: nestedArchiveMemoryLimitBytes), stagesWholeFile: stagesWholeFile
        )
        imageCache.totalCostLimit = imageCacheLimitBytes
        memoryRegistration.activate(in: MemoryUsageRegistry.forCurrentProcess, role: memoryUsageRole) { [weak self] in
            guard let self else { return [] }
            return await self.memoryUsageItems()
        }
        #if DEBUG
        DebugLiveInstances.didCreate("PageLoader")
        #endif
    }

    /// リソースモニタ向けに、3つのメモリキャッシュの中身と先読みの状態をまとめて返す。
    /// キャッシュの中身を数えるだけで、画像には触れない。
    func cacheStatistics() -> PageCacheStatistics {
        var nestedArchives = resolver.statistics()
        // 下調べ専用の reader も 7z のデコーダ(LZMA 辞書)を抱える。resolver の外に持っているので、ここで足す
        // (2026-10-11 のリソースモニタの点検。以前は下調べの間、辞書 1 つぶんがどの行にも載っていなかった)。
        nestedArchives.decompressionBufferBytes += scanReaderDecoderBytes
        return PageCacheStatistics(
            pageImages: imageCache.snapshot(),
            pageImageLimitBytes: imageCache.totalCostLimit,
            thumbnails: thumbnailCache.snapshot(),
            thumbnailLimitBytes: thumbnailCache.totalCostLimit,
            gridThumbnails: gridThumbnailCache.snapshot(),
            gridThumbnailLimitBytes: gridThumbnailCache.totalCostLimit,
            nestedArchives: nestedArchives,
            prefetchingIndices: Set(prefetchTasks.keys)
        )
    }

    /// リソースモニタの「メモリ」の内訳(MemoryUsageRegistry)へ届ける項目。`MemoryUsageItem.items(from: cacheStatistics())` と同じ値だが、
    /// 毎秒・モニタの数だけ呼ばれるので、キャッシュの鍵の一覧と先読みのページは写さない(2026-10-11 のレビュー。PagePixelCache.memoryUsage)。
    func memoryUsageItems() -> [MemoryUsageItem] {
        var nestedArchives = resolver.statistics()
        nestedArchives.decompressionBufferBytes += scanReaderDecoderBytes
        return [
            imageCache.memoryUsage(.pageImages),
            thumbnailCache.memoryUsage(.thumbnails),
            gridThumbnailCache.memoryUsage(.gridThumbnails),
        ] + MemoryUsageItem.items(nestedArchives: nestedArchives)
            // StackNest の本: 部品が持つ直近のページ(同じセッションを使う PageLoader のうち 1 つだけが届ける。StackNestSessions.Book)。
            + (cachedStackNestReader?.book.memoryUsageItems(for: memoryOwnerID) ?? [])
    }

    /// 環境設定「メモリに残しておくページ画像」が変わったときにViewerViewModelから呼ぶ。
    /// 上限を下げるとその場で超過ぶんを追い出すので、効果は即座に出る。
    func setImageCacheLimit(bytes: Int) {
        imageCache.totalCostLimit = bytes
    }

    private func thumbnailDiskKey(maxPixelSize: CGFloat) async -> ThumbnailDiskCache.BookKey {
        if let cached = cachedThumbnailDiskKeys[maxPixelSize] { return cached }
        // BookKeyの生成はファイルの更新日時・サイズの問い合わせ(stat)を伴うため、サイズごとに
        // 一度だけ作って使い回す(元は単一のキーをキャッシュしていた)。問い合わせは本ごとに 1 回、`FileSystem` の上で
        // (`sourceFileAttributes`。2026-10-11 の規約監査 ―― 以前は actor の上、つまり協調スレッドプールで stat していた)。
        // StackNest の参照ファイルの本はここへ来ない(ディスクキャッシュを使わない。init の usesThumbnailDiskCache)。
        let contrast = contrastCorrectionEnabled
        let attributes = await sourceFileAttributes()
        let key = ThumbnailDiskCache.BookKey(
            bookID: book.id,
            modificationDate: attributes.modificationDate,
            fileSize: attributes.fileSize,
            contrastCorrectionEnabled: contrast,
            maxPixelSize: maxPixelSize,
            // PDF の描き方が変わったときに古い絵を使わないため(ThumbnailDiskCache.pdfRenderingGeneration)。
            containsPDFPages: book.pages.contains { if case .pdf = $0.source { true } else { false } }
        )
        // 待っている間にコントラスト補正を切り替えられたら(`setContrastCorrectionEnabled` が控えを捨てる)、古い設定の鍵は控えない。
        if contrast == contrastCorrectionEnabled { cachedThumbnailDiskKeys[maxPixelSize] = key }
        return key
    }

    /// 本体の更新日時・大きさ(サムネイルのディスクキャッシュの鍵)。本ごとに 1 回だけ `FileSystem` の上で問い合わせて控える。
    private func sourceFileAttributes() async -> (modificationDate: Date?, fileSize: Int64?) {
        if let cachedSourceFileAttributes { return cachedSourceFileAttributes }
        let url = book.sourceURL
        let attributes = await FileSystem.run(urgency: .soon) { (access: borrowing FileAccess) -> (modificationDate: Date?, fileSize: Int64?) in
            let values = try? access.info(url, followingLinks: false, [.dates, .fileSize]).get()
            return (values?.modified, values?.fileSize.map(Int64.init))
        }
        cachedSourceFileAttributes = attributes
        return attributes
    }
    private var cachedSourceFileAttributes: (modificationDate: Date?, fileSize: Int64?)?

    /// 本を閉じてこのPageLoaderが解放されるとき、まだ走っている読み込みを畳んでおく。
    ///
    /// 各タスクは[weak self]で自分を捕まえているため放置しても最終的には終わるが、それは
    /// 「次のチェックポイントまで進んでから」であり、それまでは表示されることのないページの
    /// アーカイブ展開・デコードにCPUとディスクI/Oを使い続けることになる(特に
    /// prefetch(around:)は最大21ページぶんを同時に抱えうる)。ここで明示的に打ち切る。
    deinit {
        #if DEBUG
        DebugLiveInstances.didRelease("PageLoader")
        #endif
        for entry in prefetchTasks.values {
            entry.task.cancel()
        }
        for task in inFlightTasks.values {
            task.cancel()
        }
        for task in inFlightPageSizeTasks.values {
            task.cancel()
        }
        // releaseAllResources を呼ばずに手放される PageLoader(書き出しの 3 つ)のぶん(2026-10-25 のリークの点検):
        // rar の読み通しと、StackNest の本へのメモリの届け出(残すと、同じセッションのビューアがページのメモリを出さなくなる)。
        rarScanCancellation?.request()
        cachedStackNestReader?.book.endMemoryReport(for: memoryOwnerID)
    }

    /// 本を閉じた(または同じウインドウで別の本へ切り替えた)ときに、ViewerViewModelから呼ぶ。
    /// deinitと同じ後始末に加えて、3つのメモリキャッシュを空にする。
    ///
    /// deinitに任せてはいけない理由: 同じウインドウで次の本を開くと、SwiftUIが古いViewerViewの
    /// ノード(=その@StateObjectであるViewerViewModel、ひいてはこのPageLoader)を1世代ぶん
    /// 抱えたままにすることがある。実測では、前の本のPagePixelBufferが27枚(約840MB)そのまま
    /// 残り、サイドパネルのリソースモニタでも「2冊を表示中」と出ていた。
    /// 誰が参照を握っているかに関係なく中身だけは確実に空けるため、解放を「オブジェクトの寿命」
    /// ではなく「もう表示していない」という事実に紐づける
    /// (ViewerViewModel.releaseResources / ViewerView.handleOnDisappear参照)。
    ///
    /// ■ 解放後の要求は受け付けない(監査で指摘)
    /// releaseResources()はViewerViewModel側の走行中タスクも止めるが、それらは非構造化
    /// タスクで、既に`await pageImage(...)`から戻っていたものはキャンセルを見ずに
    /// `prefetch(around:)`まで進みうる。ここで`isReleased`を立て、以後の読み込み・先読みを
    /// すべて空振りにすることで、「解放したはずの旧世代のキャッシュが先読みで再び埋まる」
    /// (最大で設定上限ぶん)経路を確実に閉じる。
    ///
    /// ■ 書庫リーダー・CGPDFDocumentもここで閉じる
    /// deinitに任せると、SwiftUIが旧世代を抱えている間は書庫のファイルハンドル(7zなら索引の
    /// メモリも)が開きっぱなしになる。「もう表示していない」以上、これらも手放す。
    func releaseAllResources() {
        isReleased = true
        memoryRegistration.end()
        for entry in prefetchTasks.values {
            entry.task.cancel()
        }
        prefetchTasks.removeAll()
        for task in inFlightTasks.values {
            task.cancel()
        }
        for task in inFlightPageSizeTasks.values {
            task.cancel()
        }
        imageCache.removeAll()
        thumbnailCache.removeAll()
        gridThumbnailCache.removeAll()
        // 入れ子の書庫のために書き出した一時ファイルも、ここで確実に消える
        // (NestedArchiveResolver.purgeAll参照)。ARCのdeinit任せにしないのは、
        // SwiftUIが旧世代を抱えているあいだ残り続けてしまうため ―― この型コメントに
        // 書いてある「書庫リーダーもここで閉じる」のと同じ理由。
        resolver.purgeAll()
        cachedStackNestReader?.book.endMemoryReport(for: memoryOwnerID)
        cachedStackNestReader = nil
        pdfDocuments.removeAll()
        inMemoryPDFKeys.removeAll()
        scanReader = nil
        scanReaderDecoderBytes = 0
        rarScanCancellation?.request()
        headerInfoCache.removeAll()
        // 下調べが途中だった場合でも、ここまでに分かった寸法は次回のために書き戻しておく。
        Task { await self.persistPageSizesIfNeeded() }
    }

    /// releaseAllResources()が呼ばれた後か。trueなら読み込み・先読みの入口はすべて何もせず
    /// nilを返す(上のコメント参照)。
    private var isReleased = false

    /// この本のコントラスト補正設定(本単位、BookLayoutSettings.contrastCorrectionEnabled)が
    /// 変わったときにViewerViewModelから呼ぶ。値が実際に変わった場合のみ、imageCache/
    /// thumbnailCacheを全消去する。既にキャッシュ済みの画像は変更前の設定で(補正あり/なしの
    /// いずれかに)デコード済みのため、消去して次回アクセス時に新しい設定で再デコードさせないと
    /// 表示に反映されない。呼び出し元(ViewerViewModel.reloadLayoutData)は、このメソッドの
    /// 完了後にloadCurrentSpread()を呼んで実際の再表示を行う想定。
    func setContrastCorrectionEnabled(_ enabled: Bool) {
        guard contrastCorrectionEnabled != enabled else { return }
        contrastCorrectionEnabled = enabled
        imageCache.removeAll()
        thumbnailCache.removeAll()
        gridThumbnailCache.removeAll()
        // 永続キャッシュ側は補正の有無をキーに含めているため、消す必要はない。キーを
        // 作り直すだけで、補正あり/なしそれぞれのサムネイルが別々に貯まる。
        cachedThumbnailDiskKeys.removeAll()
    }

    /// この本のページ構成(並び順・除外)が変わったとき、呼び出し元(ViewerViewModel)から
    /// 最新のbookを渡し直すために使う。ユーザー要望により、除外(非表示)・並べ替えの変更を
    /// この本を開き直さずに画像ビューアの表示へ即座に反映できるようにした
    /// (ViewerViewModel.reloadLayoutData参照)。
    ///
    /// 画像そのもののキャッシュ(imageCache/thumbnailCache)はpage.id(内容ベースの安定した
    /// キーで、並び順やインデックスには依存しない)をキーにしているため、ここでは無効化せず
    /// そのまま使い回せる。一方、index基準の参照(image(at:)/prefetch(around:)/
    /// rawImageData(at:))は、この呼び出し以降、新しいbook.pagesの並びに基づいて解決される
    /// ようになる。
    func updateBook(_ book: MangaBook) {
        self.book = book
    }

    // MARK: - 利用者が決めたページの向き(PageRotationOverride、2026-11-23)

    /// pageKey(PageRef.sortKey)→ 元の画素から見た時計回りの回転。ここにあるページは、ファイルの向きの指定(EXIF・`/Rotate`)の
    /// **代わりに**この向きで描く・測る・書き出す(PageRotationOverride の型コメント)。
    ///
    /// 絵のキャッシュ(imageCache/thumbnailCache/gridThumbnailCache)・読み込み中の合流・ディスクのサムネイルは、向きを含めた
    /// 鍵(`cacheID(for:)`)で引く ―― 向きを変えると別の絵として読み直され、古い向きの絵は使われない(LRU で追い出される)。
    /// 寸法のキャッシュ(pageSizeCache・保存した寸法)は**ファイルのとおりの寸法**のまま持ち、答えるときに向きを当てる(pageSize(at:))。
    private var rotationOverrides: [String: Int]

    /// 向きの記録を差し替える(ビューアがレイアウトを読み直したとき。ViewerViewModel.reloadLayoutData)。
    func setRotationOverrides(_ overrides: [String: Int]) {
        rotationOverrides = overrides.mapValues(PageRotation.normalized)
    }

    /// このページの向きの記録(無ければ nil = ファイルの向き)。
    private func rotationOverride(for page: PageRef) -> Int? {
        rotationOverrides[page.sortKey]
    }

    /// 絵のキャッシュの鍵(向きの記録があるページは、向きを含める。`rotationOverrides` のコメント)。
    private func cacheID(for page: PageRef) -> String {
        guard let rotation = rotationOverride(for: page) else { return page.id }
        return "\(page.id)#rot\(rotation)"
    }

    /// ファイルそのものの向き(時計回りの回転。画像は EXIF の向き、PDF は `/Rotate`)。分からなければ 0。
    /// 利用者がいまの向きから回す(ViewerViewModel.rotatePage)ときの基準と、向きを差し替えたページの寸法に使う。
    func fileRotation(at index: Int) async -> Int {
        guard book.pages.indices.contains(index) else { return 0 }
        return await fileRotation(of: book.pages[index])
    }

    /// いま描いている向き(記録があればそれ、無ければファイルの向き)。
    func effectiveRotation(at index: Int) async -> Int {
        guard book.pages.indices.contains(index) else { return 0 }
        let page = book.pages[index]
        if let rotation = rotationOverride(for: page) { return rotation }
        return await fileRotation(of: page)
    }

    /// ファイルの向き(page.id ごとに覚える。ファイルが変われば本は開き直される)。
    private var fileRotationCache: [String: Int] = [:]

    private func fileRotation(of page: PageRef) async -> Int {
        if let cached = fileRotationCache[page.id] { return cached }
        let rotation: Int
        switch page.source {
        case .pdf(let container, let pageIndex):
            guard let document = pdfDocument(for: container), let pdfPage = document.page(at: pageIndex + 1),
                  let geometry = PDFPageGeometry(page: pdfPage)
            else { return 0 }
            rotation = geometry.rotation
        case .file(let url):
            if let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] {
                rotation = PageRotation.rotation(forOrientation: cached.header.orientation)
            } else {
                // ヘッダーだけを読む(ImageDecoder.headerInfo(ofFileAt:))。読むのは `FileSystem` の上で(pageSize(at:)と同じ)。
                let header = await FileSystem.run { _ in ImageDecoder.headerInfo(ofFileAt: url) }
                rotation = PageRotation.rotation(forOrientation: header?.orientation ?? 1)
            }
        case .archive(let locator, let entryPath):
            if let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] {
                rotation = PageRotation.rotation(forOrientation: cached.header.orientation)
            } else if remoteReader(for: page.source) != nil {
                // 網越しのページ(StackNest)は取り寄せ直さない(2026-11-23 のレビュー: 以前は表示の列でページ全体をもう 1 回取り寄せ、
                // awaitRemote も通らなかった)。進んでいる絵の取り寄せがあれば待ち、その中身から控えたヘッダーで答える
                // (filePageSize と同じ)。無ければ分からないので 0 とし、覚えない(次に絵を読んだ後で読み直す)。
                let inFlightKey = "\(ObjectIdentifier(imageCache))#\(cacheID(for: page))"
                if let imageTask = inFlightTasks[inFlightKey], !imageTask.isCancelled {
                    _ = await awaitRemote(imageTask, key: inFlightKey)
                }
                guard let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] else { return 0 }
                rotation = PageRotation.rotation(forOrientation: cached.header.orientation)
            } else {
                // 先頭だけを伸長して向きを読む(pageSize(at:)と同じ。向きの指定は JPEG の先頭の EXIF にある)。
                guard let reader = reader(for: locator) else { return 0 }
                let prefix = try? reader.dataPrefix(at: entryPath, maxByteCount: Self.headerProbeByteCount)
                var header = prefix.flatMap(ImageDecoder.headerInfo(of:))
                if header == nil, let full = await rawData(for: page.source) { header = ImageDecoder.headerInfo(of: full) }
                rotation = PageRotation.rotation(forOrientation: header?.orientation ?? 1)
            }
        }
        fileRotationCache[page.id] = rotation
        return rotation
    }

    /// 寸法 `size`(ファイルのとおり)を、このページの向きの記録で見たときの寸法にする。記録が無ければそのまま。
    private func applyingRotationOverride(
        to size: (width: Int, height: Int), of page: PageRef
    ) async -> (width: Int, height: Int) {
        guard let override = rotationOverride(for: page) else { return size }
        let file = await fileRotation(of: page)
        guard PageRotation.isSideways(override) != PageRotation.isSideways(file) else { return size }
        return (size.height, size.width)
    }

    /// 指定ページのフルサイズ画像を取得する(キャッシュ済みなら即座に、なければ読み込んでキャッシュする)
    func pageImage(at index: Int) async -> CGImage? {
        guard !isReleased else { return nil }
        return await pixels(at: index, cache: imageCache, maxPixelSize: ImageDecoder.pageMaxPixelSize)?.makeImage()
    }

    /// 指定ページのフルサイズ画像が、もう手元(キャッシュ)にあれば返す。読み込みは始めない(ページめくりの通過コマで、
    /// 網越しの本のページを待たないため ―― ViewerViewModel.loadTransitFrame)。
    func cachedPageImage(at index: Int) -> CGImage? {
        guard !isReleased, book.pages.indices.contains(index) else { return nil }
        return imageCache.object(forKey: cacheID(for: book.pages[index]) as NSString)?.makeImage()
    }

    /// プログレスバー用の小さいサムネイルを取得する
    /// サムネイルは、メモリ上のthumbnailCacheに無ければ、まずローカルの永続
    /// キャッシュ(ThumbnailDiskCache)を見てから実デコードへ進む。
    ///
    /// これは「ブックマーク・レイアウトの編集」ウインドウのように、本を開き直すたびに
    /// PageLoaderごと作り直される画面のためのもの。本体が未接続の外付け/ネットワーク
    /// ボリューム上にあっても、2回目以降はローカルディスクから即座に返せる
    /// (詳細はThumbnailDiskCacheの型コメント参照)。
    func thumbnail(at index: Int) async -> CGImage? {
        guard !isReleased else { return nil }
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        // 向きの記録があるページは、向きを含めた鍵で(rotationOverrides のコメント)。
        let pageCacheID = cacheID(for: page)
        let key = pageCacheID as NSString

        if let cached = thumbnailCache.object(forKey: key) {
            return cached.makeImage()
        }
        if let derived = await thumbnailDerivedFromPageImage(
            pageID: pageCacheID, maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize
        ) {
            // 待っている間に手放された(本を閉じた)なら、キャッシュへ戻さない(2026-10-25 のリークの点検。`pixels(at:)` と同じ。
            // 以前はここと下のディスクからの 3 か所だけ見ておらず、古い世代の PageLoader が残る間、閉じた本の絵を持ち続けた)。
            if !isReleased { thumbnailCache.store(derived, forKey: key) }
            return derived.makeImage()
        }

        // ディスクキャッシュが OFF(環境設定の既定)なら、読みにも書きにも行かない(2026-09-25 の監査。以前は OFF でも 1 枚ごとに
        // 読みの問い合わせと、書き込み用の Task・CGImage を作ってから向こうで捨てられていた)。
        let recording = diskCacheRecording
        guard recording == .kept, await diskCaches.thumbnails.isEnabled else {
            return await pixels(
                at: index, cache: thumbnailCache, maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize
            )?.makeImage()
        }

        let diskKey = await thumbnailDiskKey(maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize)
        if let fromDisk = await diskCaches.thumbnails.thumbnail(bookKey: diskKey, pageID: pageCacheID),
           let buffer = await Self.renderBuffer(from: fromDisk) {
            if !isReleased { thumbnailCache.store(buffer, forKey: key) }
            return buffer.makeImage()
        }

        let decoded = await pixels(
            at: index, cache: thumbnailCache, maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize
        )
        guard let decoded else { return nil }
        // 書き込みは待たない(次に同じページを要求されるまでに終わっていればよく、
        // 失敗しても次回またデコードするだけ)。
        let pageID = pageCacheID
        let thumbnailCache = diskCaches.thumbnails
        Task.detached(priority: .background) {
            guard let image = decoded.makeImage() else { return }
            await thumbnailCache.store(image, bookKey: diskKey, pageID: pageID, recording: recording)
        }
        return decoded.makeImage()
    }

    /// ページ一覧(グリッド)用のサムネイルを、指定した解像度(maxPixelSize)で返す。
    ///
    /// 進捗バー用のthumbnail(at:)が固定240pxなのに対し、こちらは呼び出し側(ThumbnailGridView)が
    /// セルの大きさ(高さ×画面倍率)から決めた解像度を渡す。スライダーでセルを大きくしたときに、
    /// 240pxを引き伸ばしてぼやけるのを避けるため(ユーザー報告)。
    ///
    /// 進捗バー用のパスや、フル画像(imageCache)・先読みには一切触らないよう、専用の
    /// gridThumbnailCacheと、サイズを含むキー・サイズ別のディスクキャッシュだけを使う。
    /// デコードはdecodedImage(for:maxPixelSize:)に委ねる(コントラスト補正のON/OFFも含めて、
    /// thumbnail(at:)/pageImage(at:)と同じ扱いになる)。
    ///
    /// - Parameter usesDiskCache: ディスクキャッシュ(ThumbnailDiskCache)を読み書きするか。
    ///   ホバー時の拡大プレビュー(最大1600px、PNGで1枚数MB)はfalseで呼ぶ。このサイズを
    ///   永続化すると、「表示中のサムネイルの拡大画像を先読み」で画面内のセル数ぶんのPNG
    ///   エンコードと書き込みがスクロールのたびに走り、既定200MBの上限では数十枚で、本来この
    ///   キャッシュが守りたい240px/セルサイズのサムネイルを刈り込んでしまう(監査で指摘)。
    ///   シークレットウインドウ(usesThumbnailDiskCache == false)ではこの値に関わらず使わない。
    /// - Parameter asksAsDisplay: 網越しの本(StackNest)で、取り寄せを表示の列で頼むか。利用者がいま見ようとしている絵
    ///   (ホバーした拡大プレビュー)だけ true にする。サムネイルの列のままだと、先読みとサムネイルの後ろに並び、1 ページの
    ///   往復が遅い StackNest ではプレビューが何秒も出なかった(2026-10-19 の監査)。
    func gridThumbnail(
        at index: Int, maxPixelSize: CGFloat, usesDiskCache: Bool = true, asksAsDisplay: Bool = false
    ) async -> CGImage? {
        guard !isReleased else { return nil }
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        // 向きの記録があるページは、向きを含めた鍵で(rotationOverrides のコメント)。
        let pageCacheID = cacheID(for: page)
        let rotation = rotationOverride(for: page)
        let key = "\(pageCacheID)|\(Int(maxPixelSize))" as NSString

        if let cached = gridThumbnailCache.object(forKey: key) {
            return cached.makeImage()
        }
        if let derived = await thumbnailDerivedFromPageImage(pageID: pageCacheID, maxPixelSize: maxPixelSize) {
            if !isReleased { gridThumbnailCache.store(derived, forKey: key) }
            return derived.makeImage()
        }
        // ディスクキャッシュが OFF(環境設定の既定)なら読みにも書きにも行かない(thumbnail(at:)と同じ)。
        let recording = diskCacheRecording
        var usesDisk = recording == .kept && usesDiskCache
        if usesDisk { usesDisk = await diskCaches.thumbnails.isEnabled }

        // シークレットウインドウ(usesThumbnailDiskCache == false)ではディスクを読み書きしない。
        if usesDisk {
            let diskKey = await thumbnailDiskKey(maxPixelSize: maxPixelSize)
            if let fromDisk = await diskCaches.thumbnails.thumbnail(bookKey: diskKey, pageID: pageCacheID),
               let buffer = await Self.renderBuffer(from: fromDisk) {
                if !isReleased { gridThumbnailCache.store(buffer, forKey: key) }
                return buffer.makeImage()
            }
        }

        guard let decoded = await decodedPixels(
            for: page.source, maxPixelSize: maxPixelSize, asksAsDisplay: asksAsDisplay, rotation: rotation
        ),
              !isReleased else {
            return nil
        }
        gridThumbnailCache.store(decoded, forKey: key)
        if usesDisk {
            let diskKey = await thumbnailDiskKey(maxPixelSize: maxPixelSize)
            let pageID = pageCacheID
            let thumbnailCache = diskCaches.thumbnails
            // 書き込みは待たない(thumbnail(at:)と同じ考え方)。
            Task.detached(priority: .background) {
                guard let image = decoded.makeImage() else { return }
                await thumbnailCache.store(image, bookKey: diskKey, pageID: pageID, recording: recording)
            }
        }
        return decoded.makeImage()
    }

    /// 表示用のページ画像(imageCache)が既にあるページなら、それを縮小してサムネイルを作る。
    /// 無ければnil(呼び出し側は従来どおりディスクキャッシュ→元ファイルのデコードへ進む)。
    ///
    /// 先読み(prefetch)で現在ページの前後は表示用の画像がメモリにあるので、進捗バーの
    /// フィルムストリップやページ一覧でその付近を見るとき、元ファイルを読み直して
    /// デコードし直す(書庫なら展開もし直す)必要が無い。縮小は3〜7msで、元ファイルからの
    /// デコードより一桁近く速い(PagePixelBuffer.downscaled(toFit:)参照)。表示用の画像には
    /// コントラスト補正も既に反映されているので、元ファイルから作った場合と同じ結果になる。
    ///
    /// `peek`(触った扱いにしない)で覗くのは、サムネイルの要求でLRUの並びを乱さないため
    /// (PagePixelCache.peekのコメント参照)。縮小はactorの外で行う(renderBufferと同じ理由)。
    /// ディスクキャッシュへの書き込みは行わない ―― この経路が使えるのはページ画像が
    /// メモリにある間だけで、元ファイルから作る経路(thumbnail/gridThumbnail)が別途書く。
    private func thumbnailDerivedFromPageImage(pageID: String, maxPixelSize: CGFloat) async -> PagePixelBuffer? {
        guard let pageImage = imageCache.peek(forKey: pageID as NSString) else { return nil }
        let task = Task.detached(priority: .userInitiated) { () -> PagePixelBuffer? in
            pageImage.downscaled(toFit: maxPixelSize)
        }
        return await task.value
    }

    /// 生の画像データ(デコード前)を返す。EPUB書き出し(EpubExporter、7節)で、画質を落とさず
    /// 元の画像ファイルをそのまま複製するために使う。pageImage/thumbnailと異なりキャッシュは
    /// 行わない(書き出し中に一度読めば十分で、同じページへ二度アクセスすることが無いため)。
    /// PDFソースの場合は常にnil(PDFのページに「元の画像ファイル」という単位が無いため。
    /// PDFを書き出しの入力にする経路はexportableImage(at:)を使うこと)。
    func rawImageData(at index: Int) async -> Data? {
        guard book.pages.indices.contains(index) else { return nil }
        return await rawData(for: book.pages[index].source)
    }

    /// PDF書き出しのパススルー用に、そのページの元PDFファイル**そのもの**のバイト列を返す。
    ///
    /// PDF→PDFの書き出しは元のページをそのまま写す(PDFExporter.exportのコメント参照)ため、
    /// 書き出し側にCGPDFDocumentが要る。書庫の中のPDFは実ファイルとして存在しないので、
    /// ここでバイト列だけを渡し、CGPDFDocumentの生成は書き出し側で行う ―― 書庫のreaderは
    /// このactorの外へ出さない、というこのアプリの約束(CLAUDE.md)に従うため。
    func rawPDFFileData(at index: Int) async -> Data? {
        guard book.pages.indices.contains(index) else { return nil }
        guard case .pdf(let container, _) = book.pages[index].source else { return nil }
        switch container {
        case .file(let url):
            // ファイルを読むのは `FileSystem` の上で(rawData(for:)と同じ。2026-10-11 の規約監査)。
            return await FileSystem.run { access in try? access.read(url) }
        case .entry(let locator, let entryPath):
            guard let reader = reader(for: locator) else { return nil }
            if let declared = reader.entryUncompressedSize(at: entryPath),
               Int64(declared) > BookLoader.maxInMemoryPDFBytes {
                return nil
            }
            return try? reader.data(at: entryPath)
        }
    }

    /// 書き出し(EPUB)にそのまま使える画像データと、その拡張子。
    ///
    /// ユーザー要望により、EPUB書き出しの対象へ元がPDFの本も含めるようになったため、
    /// 「1ページ分の書き出し用データ」をソースの種類に依らず1つの窓口で得られるようにしたもの。
    /// - フォルダ・zip/cbz・rar/cbr・7z/cb7・EPUB: 元の画像ファイルのバイト列をそのまま返す
    ///   (拡張子も元のファイル名のもの)。
    /// - PDF: 埋め込まれている画像を取り出す(JPEGはそのまま、Flate等の可逆形式はPNGへ変換。
    ///   PDFImageExtractor参照)。JPEG/可逆形式以外が含まれる場合はエラーを投げる。
    ///
    /// 戻り値がnilになるのは、画像データを読み出せなかった場合(壊れた書庫など)。呼び出し側は
    /// 従来通りそのページを飛ばす。PDFで「対応していない画像形式」だった場合だけは、黙って
    /// 飛ばすとページが欠けたEPUBが出来上がってしまうため、エラーとして投げて書き出し自体を
    /// 失敗させる。
    func exportableImage(at index: Int) async throws -> (data: Data, fileExtension: String)? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        let rotation = rotationOverride(for: page)
        guard case .pdf(let container, let pdfPageIndex) = page.source else {
            guard let raw = await rawData(for: page.source) else { return nil }
            // 利用者がページの向きを記録していれば、その向きの画素で同じ形式に書き直す(向きの指定は付けない。OrientationBaking。
            // 2026-11-23: 書き出しはアプリの記録に従う)。記録の無いページは元のバイト列のまま(CBZ・EPUB はこの後でファイルの
            // 向きの指定を焼き込む)。書き直しは重いので actor の外で。
            // 網越しのページの名前は仮のもの(exportableImageFileExtension(at:)のコメント)なので、拡張子は中身から。
            let sniffed = remoteReader(for: page.source) != nil ? ImageDecoder.fileExtension(sniffing: raw) : nil
            let sourceExtension = sniffed ?? Self.fileExtension(forEntryPathOf: page)
            guard let rotation else { return (raw, sourceExtension) }
            let orientation = PageRotation.orientation(for: rotation)
            // ImageIO が同じ形式で書けない画像(WebP)は、回した画素を PNG で出す(拡張子も png ―― exportableImageFileExtension(at:)
            // も同じ判断をする。2026-11-23 のレビュー: 以前は元のバイト列へ落ちて、記録した向きが捨てられた)。
            if !OrientationBaking.canWrite(fileExtension: sourceExtension) {
                let png = await Task.detached(priority: .userInitiated) {
                    OrientationBaking.orientedPNG(raw, orientation: orientation)
                }.value
                return png.map { ($0, "png") } ?? (raw, sourceExtension)
            }
            let baked = await Task.detached(priority: .userInitiated) {
                OrientationBaking.bakedForExport(raw, orientationOverride: orientation)
            }.value
            return (baked ?? raw, sourceExtension)
        }
        guard let document = pdfDocument(for: container),
              let pdfPage = document.page(at: pdfPageIndex + 1)
        else { return nil }
        // PDF の参照に触れる前半だけを actor の上で行い、復号・回転・符号化は actor の外で(CLAUDE.md の actor の境界。
        // PDFImageExtractor.extractParts のコメント)。
        let parts = try PDFImageExtractor.extractParts(
            from: pdfPage, pageNumber: pdfPageIndex + 1, rotationOverride: rotation
        )
        let extracted = try await Task.detached(priority: .userInitiated) { try PDFImageExtractor.finish(parts) }.value
        return (extracted.data, extracted.format.fileExtension)
    }

    /// exportableImage(at:)が返すであろう拡張子だけを、画像データを読まずに求める。
    ///
    /// EPUB書き出しは、実際に画像を書き込むより前に全ページ分のファイル名(=拡張子)を確定して
    /// package document(OPF)と目次を組み立てる必要があるため、その段階で使う。PDFの場合も
    /// 画像ストリームの辞書を読むだけで、画像本体の復号・コピーは行わない。
    ///
    /// PDFを開けない・そのページが取れない場合は、"jpg"を返して先へ進めるのではなくエラーを
    /// 投げる。そのまま進むと、拡張子だけは決まったのに後段のexportableImage(at:)がnilを返し、
    /// manifestに載っているのに実体の無いページが生まれる(EpubExportError.
    /// pageImageUnavailableのコメント参照)。書き出し先を作る前のこの段階で止めるほうがよい。
    ///
    /// 網越しの本(StackNestの参照ファイルの本)のページは、名前が仮のもの(`000001.jpg`。StackNestReferenceReader)で、
    /// 届く画像はPNG・WebPのこともあるので、拡張子は中身からでないと決まらない。1ページの書き出し(ViewerView)は、この本では
    /// これを使わず、先にexportableImage(at:)でバイト列ごと取り寄せる(取り寄せを1回にし、待ちを見せるため。2026-10-18)。
    /// ここへ来た網越しのページは、取り寄せて中身から決める。取れなければ仮の名前の拡張子のまま進め、後の
    /// exportableImage(at:)がnilを返して「読み込めませんでした」になる。
    func exportableImageFileExtension(at index: Int) async throws -> String {
        guard book.pages.indices.contains(index) else {
            throw PDFImageExtractor.ExtractionError.imageDataUnavailable(pageNumber: index + 1)
        }
        let page = book.pages[index]
        guard case .pdf(let container, let pdfPageIndex) = page.source else {
            var ext = Self.fileExtension(forEntryPathOf: page)
            if remoteReader(for: page.source) != nil,
               let sniffed = await rawData(for: page.source).flatMap(ImageDecoder.fileExtension(sniffing:)) {
                ext = sniffed
            }
            // 向きを記録したページで、ImageIO が同じ形式で書けない画像(WebP)は PNG で出す(exportableImage(at:) と同じ判断)。
            if rotationOverride(for: page) != nil, !OrientationBaking.canWrite(fileExtension: ext) { return "png" }
            return ext
        }
        guard let document = pdfDocument(for: container),
              let pdfPage = document.page(at: pdfPageIndex + 1)
        else {
            throw PDFImageExtractor.ExtractionError.imageDataUnavailable(pageNumber: pdfPageIndex + 1)
        }
        return try PDFImageExtractor.imageFormat(of: pdfPage, pageNumber: pdfPageIndex + 1).fileExtension
    }

    /// フォルダ内の画像・書庫内エントリの拡張子(小文字)。拡張子を持たない場合はjpgとみなす
    /// (EpubExporterが従来から使っていた既定と同じ)。
    private static func fileExtension(forEntryPathOf page: PageRef) -> String {
        switch page.source {
        case .file(let url):
            return url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
        case .archive(_, let entryPath):
            let ext = (entryPath as NSString).pathExtension
            return ext.isEmpty ? "jpg" : ext.lowercased()
        case .pdf:
            // 呼び出し側でPDFを先に振り分けているため到達しない。
            return "jpg"
        }
    }

    /// 指定ページの画像サイズ(幅・高さ、ピクセル単位)だけを取得する。ピクセルデータの
    /// デコードを一切伴わないため、画像の解像度に関わらずほぼ一瞬で終わる
    /// (ViewerViewModelの横長/縦長判定(isWideImage)向け。以前はthumbnail(at:)でサムネイルを
    /// デコードして幅・高さを得ていたが、判定に必要なのは縦横比だけで実際のピクセルは
    /// 使わないため、ImageDecoder.pixelSize(of:)(フォーマットのヘッダー部分だけを読む)に
    /// 置き換えた)。
    ///
    /// PDFソースの場合は、ページ描画(renderPDFPage)と同じPDFPageGeometry(`/Rotate`を反映し、CropBoxで切った見たときの寸法)から
    /// 直接取得する(レンダリング不要)。
    ///
    /// JPEG等のEXIFの向きの指定が付いた画像は、指定を反映した(見たときの)寸法を返す(ImageDecoder.HeaderInfo。
    /// 2026-11-23 までは指定を反映する前の生の寸法で、表示と食い違っていた)。
    ///
    /// 利用者がページの向きを記録している(rotationOverrides)ページは、その向きで見たときの寸法(縦横を入れ替えうる)。
    func pageSize(at index: Int) async -> (width: Int, height: Int)? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        guard let size = await filePageSize(at: index) else { return nil }
        return await applyingRotationOverride(to: size, of: page)
    }

    /// ファイルのとおりの(向きの記録を当てる前の)寸法。キャッシュ(pageSizeCache・保存した寸法)が持つのはこちら。
    private func filePageSize(at index: Int) async -> (width: Int, height: Int)? {
        guard !isReleased else { return nil }
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        if let cached = pageSizeCache[page.id] { return cached }
        // 表示のために既に読んだページなら、そのときのヘッダー情報から答える(headerInfoCache参照)。
        if let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] {
            let size = (width: cached.header.pixelWidth, height: cached.header.pixelHeight)
            notePageSize(size, for: page)
            return size
        }
        // 網越しの本(StackNest)の寸法は、待っている人が全員取り消したら取り寄せも取り消す(awaitRemote)。
        let sizeWaitKey = "size#\(page.id)"
        let waitsRemotely = isRemoteSource(page.source)
        // 待っていた人が全員抜けて取り消された読み込みには合流しない(nil が返る。読み直す)。
        if let existing = inFlightPageSizeTasks[page.id], !existing.isCancelled {
            return waitsRemotely ? await awaitRemote(existing, key: sizeWaitKey) : await existing.value
        }
        // 網越しの本で、同じページの絵をもう取り寄せている(先読み・表示)なら、それを待って、届いた中身から控えたヘッダーで答える
        // (2026-10-19 の実測: 横長の判定の下調べが先読みと同じページを別々に取りに行き、背景の枠を取り合っていた)。
        // 絵の取り寄せは先読み・表示の持ち物なので、ここで待つのをやめても取り消さない(awaitRemote にしない)。
        if waitsRemotely, !Task.isCancelled,
           let imageTask = inFlightTasks["\(ObjectIdentifier(imageCache))#\(cacheID(for: page))"], !imageTask.isCancelled {
            _ = await imageTask.value
            if let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] {
                let size = (width: cached.header.pixelWidth, height: cached.header.pixelHeight)
                notePageSize(size, for: page)
                return size
            }
        }

        // PDFはページ寸法がCGPDFPageから直接取れる(ファイルの読み込み・解析を伴わない)ため、
        // actorの外へ逃がす意味が無い。ここで完結させる。
        if case .pdf(let container, let pageIndex) = page.source {
            guard let document = pdfDocument(for: container), let pdfPage = document.page(at: pageIndex + 1) else {
                return nil
            }
            // 見たときの(`/Rotate` を反映し、CropBox で切った)寸法。描くもの(renderPDFPixels)と同じ PDFPageGeometry から
            // ―― 回転前の寸法を答えると、横倒しのページの横長判定(見開きの組み方)がずれる。
            // 壊れた PDF の巨大な箱で `Int(_:)` がトラップしないように(CGRect.hasUsablePDFPageSize。PDFPageGeometry が確かめる)。
            guard let geometry = PDFPageGeometry(page: pdfPage) else { return nil }
            let size = geometry.displayedPointSize
            pageSizeCache[page.id] = size
            return size
        }

        // 以降(フォルダ内の画像・書庫内エントリ)は、ファイルの読み込みとヘッダー解析を伴う。
        // これをactorを保持したまま行うと、本を開いた直後の全ページ先読み判定
        // (warmUpWideImageCacheForEntireBook)が走っている間、ユーザーのページ送りが要求する
        // pageImage(at:)がactorの順番待ちになってしまう(タスクの優先度を下げても、actorを
        // 掴んでいる間は横取りされない)。decodedImage(for:maxPixelSize:)と同じ考え方で、
        // 重い部分はactorの外のバックグラウンドタスクへ逃がす。
        let task: Task<(width: Int, height: Int)?, Never>
        switch page.source {
        case .file(let url):
            // フォルダの本は、そもそもactorが守るべき共有状態(アーカイブのreader)を触らない。
            // ファイルを丸ごと読まずヘッダーだけを読むURL版を、そのままactor外で使う
            // (ImageDecoder.headerInfo(ofFileAt:)のコメント参照)。
            //
            // 読むのは `FileSystem` の上で(2026-10-11 の規約監査 ―― 以前は `Task.detached`、つまり協調スレッドプールで読み、
            // 応答しない共有の上のフォルダの本では、横長判定の全ページ先読みがプールのスレッドを塞いだ)。
            task = Task(priority: .utility) {
                await FileSystem.run(urgency: .soon) { _ in ImageDecoder.pixelSize(ofFileAt: url) }
            }
        case .archive(let locator, let entryPath):
            guard let reader = reader(for: locator) else { return nil }
            if let remote = reader as? any RemoteArchiveReading {
                // 網越しの reader は先頭だけを読めない(1 ページが 1 往復)。全体を async の口で取り(背景の列。スレッドを
                // 塞がない。StackNestRequestGate)、ヘッダーを actor の外で読む。ヘッダーは控える(headerInfoCache): 続く表示の
                // デコードは同じバイト列からヘッダーを取り直さず、「情報を見る」も往復しない。取ったバイト列は部品のセッションも
                // 直近の数ページぶん持つ(StackNestSessions の型コメント)。取り消し(releaseAllResources)は Task の取り消しで届く。
                let source = page.source
                task = Task(priority: .utility) { [weak self] in
                    guard let data = try? await remote.pageData(at: entryPath, priority: .probe) else { return nil }
                    let header = await Task.detached(priority: .utility) { ImageDecoder.headerInfo(of: data) }.value
                    guard let header else { return nil }
                    await self?.noteHeaderInfo(header, byteCount: data.count, for: source)
                    return (width: header.pixelWidth, height: header.pixelHeight)
                }
            } else {
                // 書庫からの取り出しはreaderがスレッドセーフでないためactor上で行うほかないが、
                // エントリ全体ではなく先頭だけを伸長する(ArchiveReading.dataPrefix参照)。
                guard let prefix = try? reader.dataPrefix(at: entryPath, maxByteCount: Self.headerProbeByteCount) else {
                    return nil
                }
                task = Task.detached(priority: .utility) {
                    ImageDecoder.pixelSize(of: prefix)
                }
            }
        case .pdf:
            return nil // 上で早期リターン済み(switchを網羅させるためのプレースホルダー)。
        }

        inFlightPageSizeTasks[page.id] = task
        var size = waitsRemotely ? await awaitRemote(task, key: sizeWaitKey) : await task.value
        if inFlightPageSizeTasks[page.id] == task { inFlightPageSizeTasks[page.id] = nil }

        // 先頭だけではヘッダーを読み取れなかった書庫エントリは、従来通りエントリ全体を読んで
        // やり直す(巨大なEXIF/ICCプロファイルがJPEGのSOFマーカーを先頭から押し出している
        // 画像など)。フォルダの本(.file)はURL版が最初からファイル全体を対象にできるので、
        // この作り直しは要らない。
        //
        // 途中で打ち切ったデータからは、誤った寸法ではなく必ずnilが返る(ヘッダーを読み切れて
        // いなければpixelWidth/pixelHeight自体が存在しないため)ので、ここで作り直すかどうかの
        // 判定にそのままnilを使ってよい。
        //
        // なお、この作り直しは上でinFlightPageSizeTasksを外した後に行うため、ちょうど同じ
        // ページを待ち合わせていた別の呼び出しにはnilが返る。その呼び出し元(横長判定の
        // 先読み)は「まだ判定できていないページ」として扱い、後で改めて問い合わせるだけなので
        // 実害は無い(キャッシュにも入っていないため、次回は正しく読み直される)。
        // 網越しの reader は最初から全体を取っている(取れなかったか寸法が読めない)ので、取り直さない。
        if size == nil, !page.source.isFile, remoteReader(for: page.source) == nil, let fullData = await rawData(for: page.source) {
            size = await Task.detached(priority: .utility) {
                ImageDecoder.pixelSize(of: fullData)
            }.value
        }

        // 取得できなかった場合(未対応フォーマット等)はキャッシュしない。次回改めて試みる。
        if let size {
            notePageSize(size, for: page)
        }
        return size
    }

    /// 分かった寸法をpageSizeCacheへ入れ、書庫の本ならディスクへの書き戻し対象として印を付ける
    /// (persistPageSizesIfNeeded参照)。
    private func notePageSize(_ size: (width: Int, height: Int), for page: PageRef) {
        if pageSizeCache[page.id] == nil, case .archive = page.source {
            hasUnpersistedPageSizes = true
        }
        pageSizeCache[page.id] = size
    }

    /// headerInfoCacheのキー。書庫内エントリとフォルダの本の画像ファイルが対象(PDFはCGPDFPageを見れば済むので要らない)。
    ///
    /// フォルダの本も入れる(2026-10-05 の効率の監査 C7)。以前は「ファイルを直接見れば済む」として外していたが、「情報を見る」の
    /// 先取り(ViewerViewModel.cachePageImageInfo)はページを出すたびに呼ばれ、そのたびに actor の上でファイルを開いてヘッダーを
    /// 読み直し、属性も 2 回問い合わせていた(ネットワーク上の本では往復が 3 回)。表示のために読んだバイト列から取っておけば要らない。
    private nonisolated static func headerCacheKey(for source: PageSource) -> String? {
        switch source {
        case .archive(let locator, let entryPath): locator.displayPath + "#" + entryPath
        case .file(let url): "file:" + url.path
        case .pdf: nil
        }
    }

    private func noteHeaderInfo(_ header: ImageDecoder.HeaderInfo, byteCount: Int, for source: PageSource) {
        guard let key = Self.headerCacheKey(for: source) else { return }
        headerInfoCache[key] = (header, byteCount)
    }

    // MARK: - 本全体の下調べ(ウォームアップ)と、ページ寸法の永続化

    /// 本全体の下調べ(ViewerViewModel.warmUpWideImageCacheForEntireBook)を始める前に呼ぶ。
    /// 終わったら(途中でやめる場合も)endWholeBookScan()を呼ぶこと。
    func beginWholeBookScan() {
        isWholeBookScanActive = true
        startRarScanIfNeeded()
    }

    /// 下調べ専用のreaderを手放す(辞書ぶんのメモリが戻る)。rar の読み通しが走っていれば止める。
    func endWholeBookScan() {
        isWholeBookScanActive = false
        scanReader = nil
        scanReaderDecoderBytes = 0
        rarScanCancellation?.request()
    }

    // MARK: rar の本の下調べ(2026-10-05 の効率の監査 A1)

    /// **ルートが rar の本は、寸法の分からないページの寸法を、書庫を書庫順に 1 回だけ読み通して集める**。
    ///
    /// rar には「エントリの先頭だけを伸長する」口が無く(`ArchiveReading.dataPrefix` の既定 = エントリ全体)、unrar の 1 件ずつの
    /// 取り出しは毎回書庫を開き直して見出しを先頭から辿る。ソリッドの rar では読み飛ばすエントリも伸長するので、下調べがページごとに
    /// `pageSize(at:)` を呼ぶと、本全体で書庫の大きさの 2 乗の伸長になり、その間 PageLoader の actor を握ってページ送りを待たせた
    /// (2026-10-05 の実測: 合成した 80 ページ・163MB のソリッドの cbr で、1 件ずつの取り出し 42.1 秒、読み通し 1.05 秒。ソリッドでない
    /// cbr では 0.08 秒と 0.04 秒)。展開(`ArchiveExtractor`)が 2026-09-14 に `readEntriesInArchiveOrder` へ移ったのと同じ理由。
    ///
    /// - 読み通しは専用の reader で、FileSystem の上で(actor を握らない。表示用の reader の位置も動かさない)。
    /// - 寸法は 7z・zip の下調べと同じく先頭 128KB から(足りなければ伸ばし、エントリの終わりで全体から ―― 以前の全体から求めた
    ///   答えと同じ)。分かった順に actor へ渡す。`scanPage(at:)` は、読み通しの間は寸法が届くのを待つ(1 件ずつ取り出さない)。
    /// - 同じ名前のエントリが 2 つあれば先のもの(`RarArchiveReader.entryByFileName` と同じ)。入れ子の書庫のページ・読めなかった
    ///   ページは今までどおり `pageSize(at:)`。
    /// - rar の書庫がいくつも入ったフォルダの本(章ごとの cbr など)は、書庫を本の並びに出てくる順に 1 つずつ読み通す(コードレビュー:
    ///   最初の書庫だけを読み通し、ほかの書庫のページは読み通しの終わりを待ってから 1 件ずつ取り出していた)。
    private func startRarScanIfNeeded() {
        guard !isRarScanRunning, !isReleased else { return }
        var groups: [(rootURL: URL, pageIDsByEntry: [String: [String]])] = []
        var groupIndexByRoot: [URL: Int] = [:]
        var pageIDs = Set<String>()
        for page in book.pages {
            guard pageSizeCache[page.id] == nil, case .archive(let locator, let entryPath) = page.source, !locator.isNested,
                  archiveKind(forFileName: locator.rootURL.lastPathComponent) == .rar
            else { continue }
            let groupIndex: Int
            if let known = groupIndexByRoot[locator.rootURL] {
                groupIndex = known
            } else {
                groupIndex = groups.count
                groupIndexByRoot[locator.rootURL] = groupIndex
                groups.append((locator.rootURL, [:]))
            }
            groups[groupIndex].pageIDsByEntry[entryPath, default: []].append(page.id)
            pageIDs.insert(page.id)
        }
        guard !groups.isEmpty else { return }
        let cancellation = Cancellation()
        rarScanCancellation = cancellation
        rarScanPageIDs = pageIDs
        isRarScanRunning = true
        let scans = groups
        Task { [weak self] in
            for scan in scans {
                guard !cancellation.isRequested else { break }
                let entries = scan.pageIDsByEntry
                let wanted = Set(entries.keys)
                let report: @Sendable ([String: RarPageSize]) -> Void = { [weak self] batch in
                    Task { await self?.noteRarScanSizes(batch, pageIDsByEntry: entries) }
                }
                let rootURL = scan.rootURL
                let all = await FileSystem.run(cancellation: cancellation, urgency: .soon) { _ in
                    (try? PageLoader.readRarPageSizes(url: rootURL, wanted: wanted, report: report)) ?? [:]
                }
                // 途中で渡した分は Task で届くので、届き損ねがないよう全部をもう一度当てる。
                await self?.noteRarScanSizes(all, pageIDsByEntry: entries)
            }
            await self?.finishRarScan(cancellation: cancellation)
        }
    }

    /// 読み通しで分かった寸法を当てる。相手はすべて書庫のページなので、`notePageSize` と同じことを ID で直に行う(1 件ごとに
    /// `book.pages` を探すと、読み通しの全体でページ数の 2 乗の比較が actor の上に乗った ―― コードレビュー)。
    private func noteRarScanSizes(_ sizes: [String: RarPageSize], pageIDsByEntry: [String: [String]]) {
        guard !isReleased else { return }
        for (entryPath, size) in sizes {
            for pageID in pageIDsByEntry[entryPath] ?? [] where pageSizeCache[pageID] == nil {
                hasUnpersistedPageSizes = true
                pageSizeCache[pageID] = (size.width, size.height)
            }
        }
    }

    /// 読み通しが終わった(止めた・失敗したときも)。
    private func finishRarScan(cancellation: Cancellation) {
        guard rarScanCancellation === cancellation else { return }
        isRarScanRunning = false
        rarScanCancellation = nil
        rarScanPageIDs = []
    }

    /// 読み通しが走っていて、このページがその相手なら、寸法が届くまで(読み通しが終わるまで)待つ。届いた寸法を返す。
    private func waitForRarScan(_ page: PageRef) async -> (width: Int, height: Int)? {
        guard isRarScanRunning, rarScanPageIDs.contains(page.id) else { return nil }
        while isRarScanRunning, pageSizeCache[page.id] == nil, !isReleased, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return pageSizeCache[page.id]
    }

    nonisolated struct RarPageSize: Sendable {
        let width: Int
        let height: Int
    }

    /// `url` の rar を書庫順に 1 回だけ読み通し、`wanted` のエントリの寸法を求める(`startRarScanIfNeeded`)。**ブロッキングする**
    /// (FileSystem の上で)。分かった寸法は `report` へ 16 件ずつも渡す。止めるのは `Cancellation`(FileSystem の旗)。
    nonisolated static func readRarPageSizes(
        url: URL, wanted: Set<String>, report: @escaping @Sendable ([String: RarPageSize]) -> Void
    ) throws -> [String: RarPageSize] {
        final class State {
            var sizes: [String: RarPageSize] = [:]
            var batch: [String: RarPageSize] = [:]
            var seen = Set<String>()
            /// 読んでいる途中のエントリ(寸法がまだ分からないもの)。
            var pending: (path: String, buffer: Data)?
            var nextProbe = 0

            func record(_ path: String, _ size: (width: Int, height: Int), report: ([String: RarPageSize]) -> Void) {
                let value = RarPageSize(width: size.width, height: size.height)
                sizes[path] = value
                batch[path] = value
                if batch.count >= 16 {
                    report(batch)
                    batch = [:]
                }
            }

            /// 前のエントリを読み終えた: まだ分かっていなければ全体から求める。
            func finishPending(report: ([String: RarPageSize]) -> Void) {
                guard let pending else { return }
                self.pending = nil
                if let size = ImageDecoder.pixelSize(of: pending.buffer) { record(pending.path, size, report: report) }
            }
        }
        let state = State()
        let reader = try makeArchiveReader(kind: .rar, url: url)
        do {
            try reader.readEntriesInArchiveOrder { path in
                state.finishPending(report: report)
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                guard wanted.contains(path), state.seen.insert(path).inserted else { return nil }
                state.pending = (path, Data())
                state.nextProbe = headerProbeByteCount
                return { chunk in
                    if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                    guard var pending = state.pending else { return }
                    state.pending = nil
                    pending.buffer.append(chunk)
                    if pending.buffer.count >= state.nextProbe {
                        if let size = ImageDecoder.pixelSize(of: pending.buffer) {
                            // 分かった。残りのチャンクは捨てる(`pending` を空にしておく)。
                            state.record(pending.path, size, report: report)
                            return
                        }
                        state.nextProbe = pending.buffer.count * 2
                    }
                    state.pending = pending
                }
            }
            state.finishPending(report: report)
        } catch {
            // 途中まで分かった寸法は使う(止めた・壊れた書庫。残りのページは `pageSize(at:)`)。
            state.finishPending(report: report)
        }
        if !state.batch.isEmpty { report(state.batch) }
        return state.sizes
    }

    /// 下調べ用: pageSize(at:)と同じ寸法を返すが、**ルートが7zの本**では表示用とは別の専用reader
    /// でエントリ全体を読み、ついでに進捗バー用サムネイルをディスクキャッシュへ作っておく。
    ///
    /// ■ なぜ専用readerか(監査 2026-09-04)
    /// 下調べは本全体を書庫順に舐める。ソリッド7zではこれが本1冊ぶんの伸長で、表示用と同じ
    /// デコーダで行うと、終わった後にデコーダが本の末尾に居座り、以後のページ読み(前方への
    /// ページ送りであっても)がすべて「後方読み=ブロック先頭からのやり直し」になっていた。
    /// 別のreader(=別のデコーダ)で読めば表示用の位置は動かない。追加のメモリは下調べの間の
    /// 辞書1つぶん(16〜64MB)で、endWholeBookScan()で戻る。
    ///
    /// ■ なぜサムネイルも作るか
    /// 先頭だけを読んでも、ソリッドではそのページの全バイトがデコーダを通る。どうせ通るなら
    /// 全体を受け取ってサムネイルまで作っておけば、進捗バーのフィルムストリップや
    /// サイドパネルが後からランダムに要求しても書庫に触らずに済む(ランダムアクセスは
    /// ソリッド7zの最も苦手な読み方)。対象はディスクキャッシュを使える本(シークレット
    /// ウインドウでない・設定でONの)だけで、既にあるページは作り直さない。コントラスト補正が
    /// ONの本は、補正の適用がdecodedImage経由でしかできないので作らない(通常経路に任せる)。
    ///
    /// ■ 初回の下調べだけは、寸法が分かっているページも読む
    /// 表示ページの近傍はprimeWideImageCacheが表示用readerで先に寸法を取ってしまうので、
    /// 「寸法が無いページだけ読む」だとその近傍のサムネイルが作られない(実測: 24ページ中15枚)。
    /// 寸法が永続化されていない=初回の下調べでは、サムネイルを作る条件のときに限り全ページを
    /// 読む(近傍の十数ページを二度読むだけ)。2回目以降は寸法が永続化されているので書庫に触らない。
    ///
    /// 上の条件に当たらない本(zip/rar/フォルダ/PDF/EPUB、入れ子の7z)ではpageSize(at:)そのもの。
    ///
    /// 答える寸法は pageSize(at:) と同じく、向きの記録を当てたもの(下調べは横長の判定に使う)。
    func scanPage(at index: Int) async -> (width: Int, height: Int)? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        guard let size = await fileScanPage(at: index) else { return nil }
        return await applyingRotationOverride(to: size, of: page)
    }

    /// scanPage(at:) の本体(ファイルのとおりの寸法を答える)。作るディスクのサムネイルは、ファイルの向きの絵なので `page.id` の鍵
    /// (向きの記録の無い鍵)へ入れる。
    private func fileScanPage(at index: Int) async -> (width: Int, height: Int)? {
        guard !isReleased, book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        let cachedSize = pageSizeCache[page.id]
        // ディスクキャッシュが設定でOFFなら作っても捨てられるだけなので、デコードもしない。
        let recording = diskCacheRecording
        var makesThumbnail = recording == .kept && !contrastCorrectionEnabled && !hadPersistedPageSizes
        if makesThumbnail {
            makesThumbnail = await diskCaches.thumbnails.isEnabled
        }
        if let cachedSize, !makesThumbnail { return cachedSize }
        guard case .archive(let locator, let entryPath) = page.source,
              let reader = scanReaderIfAvailable(for: locator)
        else {
            if let cachedSize { return cachedSize }
            // ルートが rar の本は、読み通しから寸法が届くのを待つ(1 件ずつ取り出さない。`startRarScanIfNeeded`)。
            if let size = await waitForRarScan(page) { return size }
            // 下調べを止めた(本を閉じた)ときは、1 件ずつの取り出しへ落ちない(ソリッドではそのページまでの全部の伸長が actor に乗り、
            // 解放を待たせる ―― コードレビュー)。
            if Task.isCancelled { return nil }
            return await filePageSize(at: index)
        }

        // 解凍爆弾よけはrawData(for:)と同じ。
        if let declared = reader.entryUncompressedSize(at: entryPath), declared > Self.maxDecodableEntryBytes {
            return nil
        }
        // **取り出しは actor の外(FileSystem の上)で**(2026-10-06 の応答性の点検 R1-4)。専用の reader は新しいので、最初の 1 件は
        // ソリッドブロックの先頭から再開位置までの伸長になる(250MB の本を中ほどから再開すると数秒)。以前はそれを actor の上で同期に
        // 行い、その間ページ送りの要求がすべて待った(寸法を永続化していない初回と、永続化した寸法を読まないシークレットウインドウでは
        // 開くたび)。rar の読み通し(`startRarScanIfNeeded`)と同じ考え方。専用の reader を使うのは下調べだけで、下調べは 1 件ずつ
        // 待って次を頼むが、念のため同時には使わない(`isScanReadInFlight`。reader はスレッド安全でない)。
        //
        // ディスクの鍵は取り出しの**前に**決める(待つ間に補正を切り替えられても、補正なしの絵を補正ありの鍵で残さない。コードレビュー)。
        // 鍵を求めるのは初回に FileSystem を待つ(`thumbnailDiskKey`)ので、**下の順番待ちより前に**求める ―― 順番待ちを抜けてから
        // `isScanReadInFlight = true` までの間に await を挟むと、2 つの下調べが両方抜けて同じ reader を同時に使いうる(2026-10-11 のレビュー)。
        let diskKey = makesThumbnail
            ? await thumbnailDiskKey(maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize) : nil
        while isScanReadInFlight, !isReleased, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard !isReleased, !Task.isCancelled else { return nil }
        isScanReadInFlight = true
        let handoff = ScanReaderHandoff(reader: reader)
        let read = await FileSystem.run(urgency: .soon) { _ in try? handoff.reader.data(at: entryPath) }
        isScanReadInFlight = false
        // 使い終えた今なら reader を読んでよい(`scanReaderDecoderBytes`)。下調べを止めていれば(scanReader が nil)0。
        scanReaderDecoderBytes = scanReader != nil ? reader.residentDecompressionBufferBytes : 0
        guard !isReleased, let data = read else { return nil }
        let pageID = page.id
        let thumbnailCache = diskCaches.thumbnails
        // 解析・デコードはactorの外で行う(pageSize(at:)と同じ理由)。
        let task = Task.detached(priority: .utility) { () -> ImageDecoder.HeaderInfo? in
            let header = ImageDecoder.headerInfo(of: data)
            if let diskKey,
               await !thumbnailCache.hasThumbnail(bookKey: diskKey, pageID: pageID),
               let thumbnail = ImageDecoder.decodePixels(
                   data, maxPixelSize: ImageDecoder.progressBarThumbnailMaxPixelSize
               )?.makeImage() {
                await thumbnailCache.store(thumbnail, bookKey: diskKey, pageID: pageID, recording: recording)
            }
            return header
        }
        guard let header = await task.value else { return nil }
        noteHeaderInfo(header, byteCount: data.count, for: page.source)
        let size = (width: header.pixelWidth, height: header.pixelHeight)
        notePageSize(size, for: page)
        return size
    }

    /// 下調べ専用の reader を FileSystem の上へ渡す箱(`scanPage`)。reader はスレッド安全ではないが、`isScanReadInFlight` で 1 度に 1 本の
    /// スレッドしか使わない。そのための `@unchecked`。
    private nonisolated struct ScanReaderHandoff: @unchecked Sendable {
        let reader: ArchiveReading
    }

    /// 下調べ専用のreader。下調べ中で、かつ本そのものが7zの書庫で、そのページがその書庫に
    /// 直接入っている(入れ子ではない)ときだけ用意する。入れ子の7zは章単位で小さく、専用readerを
    /// 作るとメモリ上の書庫をもう1部コピーすることになるので対象外。
    private func scanReaderIfAvailable(for locator: ArchiveLocator) -> ArchiveReading? {
        guard isWholeBookScanActive, !locator.isNested,
              archiveKind(forFileName: locator.rootURL.lastPathComponent) == .sevenZip
        else { return nil }
        if let scanReader { return scanReader }
        scanReader = try? makeArchiveReader(kind: .sevenZip, url: locator.rootURL)
        return scanReader
    }

    /// 前回までに分かったページ寸法を構造キャッシュから読み込む(下調べの前に呼ぶ)。
    /// 入っていたページはpageSize/scanPageが書庫に触らずに答えられる。
    func loadPersistedPageSizes() async {
        guard diskCacheRecording == .kept, let fingerprint = await pageSizePersistenceFingerprint() else { return }
        guard let sizes = await diskCaches.pageLists.pageSizes(forBookID: book.id, fingerprint: fingerprint),
              !isReleased
        else { return }
        for page in book.pages {
            guard pageSizeCache[page.id] == nil,
                  let value = sizes[page.sortKey], value.count == 2, value[0] > 0, value[1] > 0
            else { continue }
            pageSizeCache[page.id] = (width: value[0], height: value[1])
            hadPersistedPageSizes = true
        }
    }

    /// 新しく分かったページ寸法を構造キャッシュへ書き戻す(下調べの後と、本を閉じるときに呼ぶ)。
    func persistPageSizesIfNeeded() async {
        let recording = diskCacheRecording
        guard hasUnpersistedPageSizes, recording == .kept,
              let fingerprint = await pageSizePersistenceFingerprint()
        else { return }
        hasUnpersistedPageSizes = false
        var sizes: [String: [Int]] = [:]
        for page in book.pages {
            guard case .archive = page.source, let size = pageSizeCache[page.id] else { continue }
            sizes[page.sortKey] = [size.width, size.height]
        }
        await diskCaches.pageLists.storePageSizes(sizes, forBookID: book.id, fingerprint: fingerprint, recording: recording)
    }

    /// 寸法を永続化してよい本(本体が書庫ファイル1つ。BookPageListCache.Entry.pageSizesの
    /// コメント参照)なら、その本体の今の指紋。そうでなければnil。
    /// 指紋の問い合わせ(stat)は `FileSystem` の上で(2026-10-11 の規約監査。以前は actor の上 = 協調スレッドプールで問い合わせていた)。
    private func pageSizePersistenceFingerprint() async -> BookPageListCache.Entry.Fingerprint? {
        let url = book.sourceURL
        let name = url.lastPathComponent
        guard isArchiveFile(name), !isPDFFile(name), !isEpubFile(name) else { return nil }
        return await FileSystem.run(urgency: .soon) { access in BookPageListCache.Entry.Fingerprint.current(for: url, access: access) }
    }

    /// コンテキストメニュー「情報を見る」(ユーザー要望)向けに、指定ページの画像ファイル情報を
    /// 取得する。pageSize(at:)と同じくヘッダー情報の読み取りのみ(ピクセルデコード無し)。
    func pageImageInfo(at index: Int) async -> PageImageInfo? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        guard var info = await filePageImageInfo(at: index) else { return nil }
        let size = await applyingRotationOverride(to: (info.pixelWidth, info.pixelHeight), of: page)
        info.pixelWidth = size.width
        info.pixelHeight = size.height
        return info
    }

    /// pageImageInfo(at:) の本体(寸法はファイルのとおり)。
    private func filePageImageInfo(at index: Int) async -> PageImageInfo? {
        guard !isReleased else { return nil }
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        switch page.source {
        case .pdf(let container, let pageIndex):
            // PDFのページは独立した画像ファイルではない(PDF自体の1ページ)ため、色空間・
            // カラープロファイル・アルファチャンネル・ファイルサイズはページ単位では
            // 意味を持たない(nilのまま)。場所・作成日・変更日はPDFファイル自体のもの
            // (書庫の中のPDFなら、その書庫ファイルのもの)。
            guard let document = pdfDocument(for: container), let pdfPage = document.page(at: pageIndex + 1) else {
                return nil
            }
            // 寸法は見たときのもの(pageSize(at:)と同じ。PDFPageGeometry)。
            // 壊れた PDF の巨大な箱で `Int(_:)` がトラップしないように(CGRect.hasUsablePDFPageSize。PDFPageGeometry が確かめる)。
            guard let geometry = PDFPageGeometry(page: pdfPage) else { return nil }
            let pointSize = geometry.displayedPointSize
            // 日付の問い合わせは `FileSystem` の上で(2026-10-25 のハング・クラッシュの監査 A2-4。PDF はネットワーク上にありうる。
            // 以前は actor の上 = 協調スレッドプールで問い合わせていた。書庫の reader を使わないので、actor の外へ出してよい)。
            let revealURL = container.revealURL
            let dates = await FileSystem.run { access in Self.fileSystemDates(for: revealURL, access: access) }
            return PageImageInfo(
                fileName: page.displayName,
                formatDescription: "PDF",
                pixelWidth: pointSize.width,
                pixelHeight: pointSize.height,
                colorModel: nil,
                fileSizeBytes: nil,
                location: container.displayPath,
                createdDate: dates.created,
                modifiedDate: dates.modified,
                colorProfileName: nil,
                hasAlphaChannel: nil
            )
        case .file(let url):
            // 表示のために読んだページなら、そのときのバイト列から取っておいたヘッダーと大きさを使う(headerInfoCache参照)。
            // 無ければpageSize(at:)と同じ理由で、ファイルを丸ごと読まずヘッダーだけを読む(ImageDecoder.headerInfo(ofFileAt:)の
            // コメント参照)。その場合のファイルサイズはファイルシステムに問い合わせる。属性は 1 回の問い合わせで取る。
            let header: ImageDecoder.HeaderInfo
            let cachedByteCount: Int?
            // ヘッダーと属性を読むのは `FileSystem` の上で(rawData(for:)と同じ。2026-10-11 の規約監査)。
            let cached = Self.headerCacheKey(for: page.source).flatMap { headerInfoCache[$0] }
            let read = await FileSystem.run { (access: borrowing FileAccess) -> (header: ImageDecoder.HeaderInfo?, fileSize: Int?, created: Date?, modified: Date?) in
                let values = try? access.info(url, followingLinks: false, [.fileSize, .dates]).get()
                return (cached == nil ? ImageDecoder.headerInfo(ofFileAt: url) : nil,
                        values?.fileSize, values?.created, values?.modified)
            }
            if let cached {
                (header, cachedByteCount) = (cached.header, cached.byteCount)
            } else {
                guard let parsed = read.header else { return nil }
                (header, cachedByteCount) = (parsed, nil)
            }
            let fileSize = cachedByteCount.map(Int64.init) ?? read.fileSize.map(Int64.init)
            let dates = (created: read.created, modified: read.modified)
            return PageImageInfo(
                fileName: page.displayName,
                formatDescription: Self.imageFormatDescription(forFileName: page.displayName),
                pixelWidth: header.pixelWidth,
                pixelHeight: header.pixelHeight,
                colorModel: header.colorModel,
                fileSizeBytes: fileSize,
                location: url.deletingLastPathComponent().path,
                createdDate: dates.created,
                modifiedDate: dates.modified,
                colorProfileName: header.colorProfileName,
                hasAlphaChannel: header.hasAlpha
            )
        case .archive(let locator, let entryPath):
            // 表示のために読んだバイト列から取っておいたヘッダー情報があればそれを使い、
            // 書庫からは読み直さない(headerInfoCache参照)。
            let header: ImageDecoder.HeaderInfo
            let byteCount: Int
            if let key = Self.headerCacheKey(for: page.source), let cached = headerInfoCache[key] {
                (header, byteCount) = (cached.header, cached.byteCount)
            } else {
                guard let data = await rawData(for: page.source),
                      let parsed = ImageDecoder.headerInfo(of: data)
                else { return nil }
                (header, byteCount) = (parsed, data.count)
                noteHeaderInfo(parsed, byteCount: data.count, for: page.source)
            }
            let dates = reader(for: locator)?.entryDates(at: entryPath) ?? (created: nil, modified: nil)
            // アーカイブ内エントリ自身はディスク上のパスを持たないため、アーカイブファイルの
            // フルパスに、エントリのアーカイブ内フォルダパス(サブフォルダが無ければ空文字列)を
            // 続けたものを「場所」とする。
            let internalFolder = (entryPath as NSString).deletingLastPathComponent
            let archivePath = locator.displayPath
            var location = internalFolder.isEmpty ? archivePath : "\(archivePath)/\(internalFolder)"
            // 網越しのページ(StackNest の本)の名前は仮のもの(`000041.jpg`)なので、拡張子と形式は中身から(2026-10-18 のレビュー:
            // PNG のページも「JPEG」と出ていた)。
            var fileName = page.displayName
            let isRemote = remoteReader(for: page.source) != nil
            if isRemote, let sniffed = header.sniffedFileExtension {
                fileName = ((fileName as NSString).deletingPathExtension as NSString).appendingPathExtension(sniffed) ?? fileName
            }
            // 場所は「StackNest」(2026-10-18、利用者の決定)。参照ファイルのパスは StackNest の受け渡し用のファイルで、本の置き場所では
            // ない(MangaBook.hasBrowsableLocation)。製品名なので訳さない。
            if isRemote { location = "StackNest" }
            return PageImageInfo(
                fileName: fileName,
                formatDescription: Self.imageFormatDescription(forFileName: fileName),
                pixelWidth: header.pixelWidth,
                pixelHeight: header.pixelHeight,
                colorModel: header.colorModel,
                fileSizeBytes: Int64(byteCount),
                location: location,
                createdDate: dates.created,
                modifiedDate: dates.modified,
                colorProfileName: header.colorProfileName,
                hasAlphaChannel: header.hasAlpha
            )
        }
    }

    /// url自体(フォルダ内の画像ファイル、またはPDFファイル)の、ファイルシステム上の
    /// 作成日時・更新日時。取得できない場合はnil(pageImageInfo(at:)向け)。
    private nonisolated static func fileSystemDates(for url: URL, access: borrowing FileAccess) -> (created: Date?, modified: Date?) {
        let values = try? access.info(url, followingLinks: false, [.dates]).get()
        return (values?.created, values?.modified)
    }

    /// ファイル名の拡張子から、表示用のフォーマット名を求める。EpubExporter.imageMediaType
    /// (forExtension:)と同じ発想(拡張子ベースの簡易判定で十分)。
    private static func imageFormatDescription(forFileName fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return "JPEG"
        case "png": return "PNG"
        case "gif": return "GIF"
        case "bmp": return "BMP"
        case "webp": return "WebP"
        case "heic": return "HEIC"
        case "tif", "tiff": return "TIFF"
        case "avif": return "AVIF"
        default: return ext.uppercased()
        }
    }

    /// 画像のエクスポート機能(要望)向け: 「見開きを結合してエクスポート」で、2枚の画像を
    /// 実際に合成するために使う、ダウンサンプリングしない(ImageDecoder.exportMaxPixelSize相当の
    /// 上限のみ持つ)フルサイズのCGImage。pageImage/thumbnailと異なりimageCache/thumbnailCacheには
    /// 保存しない(rawImageDataと同じ理由: エクスポート中に一度読めば十分で、通常の表示キャッシュを
    /// 圧迫したくないため)。decodedImage(for:maxPixelSize:)をそのまま再利用することで、
    /// フォルダ・アーカイブ内画像・PDFのどのソースでも同じ経路(PDFはrenderPDFPageへの描画)で
    /// 扱える。
    func fullResolutionImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        return await decodedImage(
            for: page.source, maxPixelSize: ImageDecoder.exportMaxPixelSize, rotation: rotationOverride(for: page)
        )
    }

    /// 「原寸大」のウインドウ(ViewerView.showActualSizeWindow)向け: 表示用(4096px 上限)より大きい元の寸法で読み直した画像。
    /// **表示用と同じにしかならないときは nil**(呼ぶ側は表示用をそのまま使う)。
    ///
    /// - 画像ファイル: ヘッダーの寸法(pageSize(at:))が表示用の上限を超えるときだけ、書き出しと同じ上限(exportMaxPixelSize)で読む。
    /// - PDF: **埋め込み画像の解像度**までだけ(スキャンの PDF の「原寸」はそれ)。埋め込み画像の無いページ(ベクター・文字だけ)は nil。
    ///   2026-10-05 の監査 A3-2: 以前は fullResolutionImage で読み直していたので、PDF の表示用は長辺がちょうど 4096 になって毎回読み直しの
    ///   条件を満たし、埋め込み画像の無いページでは倍率が抑えられず(pdfRenderScale)、A4 で 14142×20000(約 1.1 GB)を
    ///   クリックのたび・ウインドウ 1 枚ごとに作っていた ―― 拡大鏡の 8000 でもメモリ逼迫で落ちたと記録のある大きさの倍以上。
    func actualSizeImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        let source = book.pages[index].source
        let rotation = rotationOverride(for: book.pages[index])
        if case .pdf(let container, let pageIndex) = source {
            guard let document = pdfDocument(for: container), let pdfPage = document.page(at: pageIndex + 1),
                  PDFImageExtractor.largestEmbeddedImagePixelSize(of: pdfPage) != nil,
                  let fullScale = pdfRenderScale(for: pdfPage, maxPixelSize: ImageDecoder.exportMaxPixelSize),
                  let displayScale = pdfRenderScale(for: pdfPage, maxPixelSize: ImageDecoder.pageMaxPixelSize),
                  fullScale > displayScale
            else { return nil }
            return await decodedImage(for: source, maxPixelSize: ImageDecoder.exportMaxPixelSize, rotation: rotation)
        }
        guard let size = await pageSize(at: index),
              CGFloat(max(size.width, size.height)) > ImageDecoder.pageMaxPixelSize
        else { return nil }
        return await decodedImage(for: source, maxPixelSize: ImageDecoder.exportMaxPixelSize, rotation: rotation)
    }

    /// 拡大して見るとき(拡大鏡=ルーペ、およびピンチイン・ピンチアウトによる拡大)向け:
    /// 通常の表示用(pageImage、4096px上限)より高解像度の
    /// ImageDecoder.highResolutionMaxPixelSize(8000px)を上限にデコードする。fullResolutionImage
    /// 同様imageCache/thumbnailCacheには保存しない(呼び出し側のViewerViewModelが、現在表示中の
    /// 見開き分だけを単発キャッシュとして保持する設計のため)。
    ///
    /// ■ 表示用と同じ解像度にしかならないページは、表示用の画像をそのまま返す
    /// 画像ファイルは、元の寸法がpageMaxPixelSize(4096)以下なら4096でも8000でもデコード結果は
    /// 同じ(ImageIOは拡大しない)。以前はそれでも8000上限で別途デコードしており、拡大鏡を
    /// 出す・ピンチ拡大を始めるたびに、いま表示している見開きと同じ画像をもう一度デコードして
    /// (2500×3600のカラーJPEGで1枚30ms)、同じピクセルを二重に(1枚34MB)抱えていた。
    /// マンガのスキャンの大半はこの上限以下なので、ほとんどの本では拡大のための待ちと
    /// メモリがまるごと無駄だった。寸法はヘッダーだけから分かる(pageSize(at:))ので先に確かめ、
    /// 表示用の経路(imageCache。無ければそこへ読み込む)を使う。PDFも同様に、描画の倍率が
    /// 表示用と同じになる場合(pdfRenderScale参照)は表示用を使う。
    ///
    /// ページは**待つ前に**取っておく(2026-10-25 のハング・クラッシュの監査 #3)。寸法を調べる await の間に `updateBook` で
    /// ページが減ると(除外・Edit Bookmarks & Layout・取り込み)、待った後の `book.pages[index]` が範囲外で trap した
    /// (actualSizeImage(at:) と同じ形にした)。
    func highResolutionImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        let source = book.pages[index].source
        let rotation = rotationOverride(for: book.pages[index])
        if await highResolutionMatchesPageImage(at: index) {
            return await pageImage(at: index)
        }
        return await decodedImage(for: source, maxPixelSize: ImageDecoder.highResolutionMaxPixelSize, rotation: rotation)
    }

    /// highResolutionImage(at:)の結果がpageImage(at:)と同じ寸法になるか(同メソッドのコメント参照)。
    /// 判断が付かない場合はfalse(従来どおり別途デコードする)。
    private func highResolutionMatchesPageImage(at index: Int) async -> Bool {
        let page = book.pages[index]
        if case .pdf(let container, let pageIndex) = page.source {
            guard let document = pdfDocument(for: container), let pdfPage = document.page(at: pageIndex + 1) else {
                return false
            }
            return pdfRenderScale(for: pdfPage, maxPixelSize: ImageDecoder.highResolutionMaxPixelSize)
                == pdfRenderScale(for: pdfPage, maxPixelSize: ImageDecoder.pageMaxPixelSize)
        }
        // EXIFの向きで幅と高さが入れ替わっても長辺は変わらないので、生の寸法で判定してよい。
        guard let size = await pageSize(at: index) else { return false }
        return CGFloat(max(size.width, size.height)) <= ImageDecoder.pageMaxPixelSize
    }

    /// index を中心に前後 radius ページ分を先読みする。
    /// 範囲外になった先読みタスクはキャンセルする。
    /// - Parameter displayedPageCount: いま画面に出ているページ数(見開きなら2)。radiusは
    ///   「画面に出ているページの前後に何ページ読み込むか」という意味なので、後ろ側の基点は
    ///   indexではなく**表示中の最後のページ**にする。以前はどちらもindex基準で数えていたため、
    ///   見開きでは後ろ10ページのうち1ページが「いま隣に表示している相方」で埋まり、未見の
    ///   ページは9枚しか先読みされていなかった(ユーザー指摘)。単ページ表示なら従来どおり。
    ///
    /// - Parameter direction: ユーザーがどちらへ読み進めているか(ViewerViewModel.loadCurrentSpreadが
    ///   直前の表示範囲との比較で決める)。7zの本では、進んでいる方向だけを先読みする(下記)。
    func prefetch(
        around index: Int, radius: Int = 3, displayedPageCount: Int = 1, direction: PrefetchDirection = .unknown
    ) {
        guard !isReleased else { return }
        // 呼び出し側の index は、この actor に届くまでの間に `updateBook` でページが減って範囲外になりうる(ページ送りの列の
        // 先読み Task・await をまたいだ loadCurrentSpread の最後)。下の `lower <= upper` は index == count などを弾かず、
        // `book.pages[index]` で trap した(2026-10-25 のハング・クラッシュの監査 #4)。
        guard book.pages.indices.contains(index) else { return }
        let lastDisplayed = index + max(displayedPageCount, 1) - 1
        let lower = max(0, index - radius)
        let upper = min(book.pages.count - 1, lastDisplayed + radius)
        guard lower <= upper else { return }

        for (existingIndex, entry) in prefetchTasks where existingIndex < lower || existingIndex > upper {
            entry.task.cancel()
            // ラッパーのTaskをキャンセルしただけでは、既に始まっている内側の読み込み
            // (アーカイブ展開+デコード)は止まらない(cancellableInFlightKeysのコメント参照)。
            // まだ実表示の要求が合流していない先読みに限り、その読み込み自体も打ち切る。
            if cancellableInFlightKeys.contains(entry.inFlightKey) {
                inFlightTasks[entry.inFlightKey]?.cancel()
            }
            prefetchTasks.removeValue(forKey: existingIndex)
        }

        // 表示中のページの直後から**前方を書庫順に**、次に**後方を昇順(遠いページから)**で始める。
        // デコードの同時実行数を絞っているので(decodeSlotsのコメント参照)、始めた順がほぼ
        // そのまま仕上がる順になる。次に表示される可能性が高いのは前方の隣なので、そこから埋める。
        //
        // 以前は「+1, -1, +2, -2, …」の前後交互だった。ソリッド7z(7-Zipの既定)は1ブロック=
        // 1本のストリームで、ライブラリは後方へは辞書の範囲(直近16〜64MB)しか戻れず、その外は
        // ブロック先頭からの伸長し直しになる(SevenZipArchiveReaderの型コメント参照)。
        //
        // さらに7zでは、**進んでいる方向だけ**を先読みする(監査 2026-09-04、実機ログで判明):
        // 前後対称に先読みすると、前方の先読みが進めたデコーダの位置から見て、後方の先読みは
        // 常に6〜20ページ後ろ(radius 3で7ページ以上)を読むことになり、16MB辞書の範囲を超えて
        // 2〜3ステップごとにブロック先頭からのやり直し(250MBの本で4〜7秒)が起きていた。前へ
        // 読んでいる間、後方のページは直前に表示したものでピクセルキャッシュにある。後ろへ
        // 向かい始めたら前方を止めて後方だけを昇順に読む。方向転換の瞬間に辞書の外へ出れば
        // 1回だけやり直しが起きるが、そこで止まる。zip/rar/フォルダはランダムアクセスできるので
        // 従来どおり両方向を読む(方向が分からない直後に戻ったときの1ページの待ちを避ける)。
        var order: [Int] = (index...lastDisplayed).filter { lower...upper ~= $0 }
        let forwardPages = lastDisplayed + 1 <= upper ? Array((lastDisplayed + 1)...upper) : []
        let backwardPages = lower <= index - 1 ? Array(lower...(index - 1)) : []
        if Self.prefersSequentialAccess(book.pages[index].source) {
            switch direction {
            case .backward: order += backwardPages
            case .forward, .unknown: order += forwardPages
            }
        } else {
            order += forwardPages + backwardPages
        }
        for pageIndex in order {
            guard prefetchTasks[pageIndex] == nil else { continue }
            let page = book.pages[pageIndex]
            guard imageCache.object(forKey: cacheID(for: page) as NSString) == nil else { continue }

            // image(at:cache:maxPixelSize:isPrefetch:)へ渡すキーの組み立て方と揃えること。
            let inFlightKey = "\(ObjectIdentifier(imageCache))#\(cacheID(for: page))"
            let token = UUID()
            let task = Task { [weak self] in
                guard let self else { return }
                _ = await self.prefetchImage(at: pageIndex)
                await self.clearPrefetchTask(for: pageIndex, token: token)
            }
            prefetchTasks[pageIndex] = PrefetchEntry(task: task, inFlightKey: inFlightKey, token: token)
        }
    }

    /// 先読みが走っているか(始めたものがまだ終わっていないか)。本全体の下調べが、最初の先読みを待つのに使う
    /// (ViewerViewModel.warmUpWideImageCacheForEntireBook(after:)のコメント)。
    var isPrefetching: Bool {
        !prefetchTasks.isEmpty
    }

    /// 走っている先読みが全部終わるまで待つ(**テストのための口**。フォルダの本のページは FileSystem の上で読むので、`Task.yield()` を
    /// 何回か回すだけでは終わりを待てない ―― 2026-10-11 の規約監査)。待つ間に始まった先読みも待つ。
    func waitForPrefetches() async {
        while !prefetchTasks.isEmpty {
            let tasks = prefetchTasks.values.map(\.task)
            for task in tasks { await task.value }
        }
    }

    /// ユーザーがどちらへ読み進めているか(prefetch(around:)のdirection)。
    enum PrefetchDirection: Sendable {
        case unknown
        case forward
        case backward
    }

    /// 後方読みが高くつく形式か: 7z(ソリッドが既定)の書庫に直接入っているページ。入れ子なら
    /// 一番内側の書庫で判定する(zipの中の7zは7z、7zの中のzipはzip=ランダムアクセス可)。
    /// rarのソリッドも同じ性質だが、WinRARの既定は非ソリッドなので対象にしていない。
    private nonisolated static func prefersSequentialAccess(_ source: PageSource) -> Bool {
        guard case .archive(let locator, _) = source else { return false }
        return archiveKind(forFileName: locator.archiveFileName) == .sevenZip
    }

    /// prefetch(around:)専用の入り口。pageImage(at:)と同じ読み込みだが、「先読みとして
    /// 始めた」ことを記録し、範囲外になった時点で打ち切れるようにする
    /// (cancellableInFlightKeysのコメント参照)。
    private func prefetchImage(at index: Int) async -> PagePixelBuffer? {
        await pixels(
            at: index, cache: imageCache, maxPixelSize: ImageDecoder.pageMaxPixelSize, isPrefetch: true
        )
    }

    /// 先読みが終わった控えを消す。**自分の控えのときだけ**(2026-10-25 の点検)。範囲外になって取り消した先読みの後に、同じページで
    /// 新しい先読みを始めると、取り消した方が終わるときに新しい方の控えを消していた ―― 新しい方は範囲から外れても取り消されず
    /// (デコード・StackNest の取り寄せが最後まで走る)、`isPrefetching` も早く false になった。
    private func clearPrefetchTask(for index: Int, token: UUID) {
        guard prefetchTasks[index]?.token == token else { return }
        prefetchTasks.removeValue(forKey: index)
    }

    /// - Parameter isPrefetch: prefetch(around:)からの先読みとして呼ばれた場合はtrue。
    ///   この場合にかぎり、先読み範囲から外れた時点で読み込みを途中で打ち切ってよいものとして
    ///   記録する(cancellableInFlightKeysのコメント参照)。
    private func pixels(
        at index: Int,
        cache: PagePixelCache,
        maxPixelSize: CGFloat,
        isPrefetch: Bool = false
    ) async -> PagePixelBuffer? {
        guard book.pages.indices.contains(index) else { return nil }
        let page = book.pages[index]
        // 向きの記録があるページは、向きを含めた鍵で(rotationOverrides のコメント)。読み込みの途中で向きが変わっても、
        // 古い向きの絵は古い鍵へ入るだけで、新しい向きの要求とは合流しない。
        let pageCacheID = cacheID(for: page)
        let rotation = rotationOverride(for: page)
        let key = pageCacheID as NSString

        if let cached = cache.object(forKey: key) {
            return cached
        }

        // cache(フルサイズ用/サムネイル用)ごとに分けて合流させるため、キーにcacheの識別子も含める
        let inFlightKey = "\(ObjectIdentifier(cache))#\(pageCacheID)"
        // 網越しの本(StackNest)のページは、待っている人(ページ一覧のセル・進捗バー・表示・先読み)が全員取り消したら取り寄せも
        // 取り消す(awaitRemote。2026-10-19 のレビュー: 以前は切り離した Task が最後まで走り、ページ一覧を流し読みしただけで全ページを
        // 取り寄せ、先読みがその後ろで何分も待った)。表示のページも同じ(2026-10-19 の実測: 表示の要求は合流した時点で打ち切れなく
        // なるので、つまみを動かすように続けて飛ぶと、通り過ぎたページの取り寄せが門の枠を握ったまま最後まで走った)。表示の要求は
        // ページを替えるたびに取り消される(reloadAsync)が、新しい先読みの範囲に入っていれば先読みが待ち続けるので、取り寄せは続く。
        let waitsRemotely = isRemoteSource(page.source)
        // **打ち切った読み込みには合流しない**(2026-10-06 のコードレビュー)。打ち切られた読み込みも終わるまで
        // `inFlightTasks` に残るので、そこへ合流すると nil を受け取り、ビューアが「このページを表示できません」と出した。読み直す。
        // 先読みも同じ(2026-10-24 のレビュー): 網越しの本では、通り過ぎたページの取り寄せを待つ人がいなくなると取り消す
        // (awaitRemote)ので、すぐ戻って来たときの先読みがその取り消し済みの読み込みに合流して nil を受け取り、そのページは表示されるまで
        // 取り寄せられなかった。
        if let existingTask = inFlightTasks[inFlightKey], !existingTask.isCancelled {
            if !isPrefetch {
                // 先読みが始めた読み込みに、実際の表示要求が合流した。もう打ち切ってはならない。
                cancellableInFlightKeys.remove(inFlightKey)
                // その読み込みがまだデコードの空き待ち(先読みの列)なら、表示要求の列へ移す
                // (promoteDecodeWaiterのコメント参照)。
                promoteDecodeWaiter(forKey: inFlightKey)
            }
            return waitsRemotely ? await awaitRemote(existingTask, key: inFlightKey) : await existingTask.value
        }

        // 呼び出し元(ViewerViewModel側)のタスクがすでにキャンセルされているなら、
        // ここから先の読み込み/デコードは無駄になるので行わない。
        // スクロールホイールなどで素早く連続してページ送りされたときに、
        // 表示されないとわかっているページのデコードでCPUを使い切ってしまい、
        // 最新のページの表示が遅れるのを防ぐための早期リターン。
        guard !Task.isCancelled else { return nil }

        let task = Task<PagePixelBuffer?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.decodedPixels(
                for: page.source, maxPixelSize: maxPixelSize, isPrefetch: isPrefetch, waiterKey: inFlightKey,
                rotation: rotation
            )
        }
        inFlightTasks[inFlightKey] = task
        if isPrefetch {
            cancellableInFlightKeys.insert(inFlightKey)
        } else {
            // 取り消し済みの先読みが同じ鍵で残っている(上で合流しなかった)とき、その印を外す。残すと、この表示の読み込みが先読みと
            // して取り消されうる(2026-10-24 のレビュー)。
            cancellableInFlightKeys.remove(inFlightKey)
        }

        let decoded = waitsRemotely ? await awaitRemote(task, key: inFlightKey) : await task.value
        // 打ち切られた自分の後に別の読み込みが同じ鍵で始まっていたら(上の合流しない場合)、そちらの控えは消さない。
        if inFlightTasks[inFlightKey] == task {
            inFlightTasks[inFlightKey] = nil
            cancellableInFlightKeys.remove(inFlightKey)
        }

        guard let decoded, !isReleased else { return nil }
        cache.store(decoded, forKey: key)
        return decoded
    }

    /// decodedImage(for:maxPixelSize:)の結果を、キャッシュに入れる形(PagePixelBuffer)へ
    /// 描き写して返す。描き写しはデコードと同じくactorの外で行う(メモリコピー相当とはいえ
    /// 36MBで十数msあり、actorを掴んだままだと他のページの要求を待たせるため)。
    /// - Parameter waiterKey: この読み込みのinFlightKey。先読みとして空き待ちに並んでいる間に
    ///   表示要求が合流したとき、その待ちを表示要求の列へ移すための突き合わせに使う
    ///   (promoteDecodeWaiter参照)。合流の仕組みが無い経路(拡大サムネイル)はnil。
    /// - Parameter asksAsDisplay: 網越しのページを、大きさに関わらず表示の列で取り寄せる(gridThumbnail の同名の引数)。
    /// - Parameter rotation: ファイルの向きの代わりに使う向き(利用者の記録。nil ならファイルの向き。rotationOverrides のコメント)。
    private func decodedPixels(
        for source: PageSource, maxPixelSize: CGFloat, isPrefetch: Bool = false, waiterKey: String? = nil,
        asksAsDisplay: Bool = false, rotation: Int? = nil
    ) async -> PagePixelBuffer? {
        // 網越しのページ(StackNest の参照ファイルの本)は、デコードの枠を取る**前に**取り寄せる。枠は CPU とメモリの
        // ための絞り(最大 2)で、網の待ちに使うと、応答しない StackNest への先読み 1〜2 件が最長 25 秒枠を握り、表示要求が
        // 待ち行列の先頭に出ても枠が空かない。取り寄せの同時数は本ごとの門(StackNestRequestGate)が絞り、その許可は
        // デコードが終わるまで持つ(2026-10-18 のレビュー: 門が無かったころは、頼まれた数だけスレッドが塞がり、取り寄せた
        // バイト列が枠の数を超えて同時にメモリに載った)。待つのは async の口なので、スレッドは塞がない。
        let isFullSize = maxPixelSize >= ImageDecoder.pageMaxPixelSize
        var remotePermit: StackNestRequestGate.Permit?
        defer { remotePermit?.release() }
        let prefetched: Data?
        if let remote = remoteReader(for: source), case .archive(_, let entryPath) = source {
            // 先読みとして始めた読み込みでも、門に並ぶ前に表示の要求が合流していれば(pixels(at:) が cancellableInFlightKeys から
            // 外している)、表示の列に並ぶ。合流の時点ではまだ門に並んでいないので、promote(key:) は何もできない ―― acquireDecodeSlot と
            // 同じ見方(2026-10-19 の実測: StackNest の本は表示の前に先読みを始めるので、表示するページは必ず先読みの読み込みへ合流し、
            // 背景の列のまま先読みの後ろに並んでいた。100 ms おきに 11 回飛んだ後、最後のページが出るまで 1.3 秒)。
            let joinedByDisplay = isPrefetch && waiterKey.map { !cancellableInFlightKeys.contains($0) } ?? false
            let priority: RemotePageReadPriority =
                isPrefetch && !joinedByDisplay ? .prefetch : (isFullSize || asksAsDisplay ? .display : .thumbnail)
            guard let permit = try? await remote.requestGate.acquire(priority.lane, key: waiterKey) else { return nil }
            remotePermit = permit
            guard let data = try? await remote.pageDataHoldingPermit(
                at: entryPath, priority: permit.lane == .display ? .display : priority)
            else { return nil }
            prefetched = data
        } else {
            prefetched = nil
        }
        guard !Task.isCancelled else { return nil }
        // フルサイズのデコードは同時実行数を絞る(decodeSlotsのコメント参照)。サムネイルは
        // 別の、より緩い枠で絞る(maxConcurrentThumbnailDecodesのコメント参照)。
        if isFullSize {
            await acquireDecodeSlot(isPrefetch: isPrefetch, waiterKey: waiterKey)
        } else {
            await acquireThumbnailDecodeSlot()
        }
        defer {
            if isFullSize {
                releaseDecodeSlot()
            } else {
                releaseThumbnailDecodeSlot()
            }
        }
        guard !Task.isCancelled else { return nil }

        // コントラスト補正が要る場合だけは、補正がCGImageを相手にするため従来どおり
        // CGImage経由(decodedImage)にする。それ以外はCGImageを経由せずバッファへ直接描く:
        // PDFはページ描画を、画像ファイルはデコード結果を、そのままバッファへ落とす
        // (ImageDecoder.decodePixelsのコメント参照。上限以下の画像でコピーが1回減る)。
        if !contrastCorrectionEnabled {
            switch source {
            case .pdf(let container, let pageIndex):
                return renderPDFPixels(
                    container: container, pageIndex: pageIndex, maxPixelSize: maxPixelSize, rotation: rotation
                )
            case .file, .archive:
                let fetched: Data?
                if let prefetched { fetched = prefetched } else { fetched = await rawData(for: source) }
                guard let data = fetched else { return nil }
                guard !Task.isCancelled else { return nil }
                // decodedImage(for:maxPixelSize:)と同じく、デコードはactorの外で行う。
                // 書庫内エントリはヘッダー情報も同じバイト列から取っておく(headerInfoCache参照)。
                let wantsHeader = Self.headerCacheKey(for: source).map { headerInfoCache[$0] == nil } ?? false
                let orientation = rotation.map(PageRotation.orientation(for:))
                let decodeTask = Task.detached(priority: .userInitiated) { () -> (PagePixelBuffer?, ImageDecoder.HeaderInfo?) in
                    (ImageDecoder.decodePixels(data, maxPixelSize: maxPixelSize, orientationOverride: orientation),
                     wantsHeader ? ImageDecoder.headerInfo(of: data) : nil)
                }
                let (pixels, header) = await decodeTask.value
                if let header { noteHeaderInfo(header, byteCount: data.count, for: source) }
                return pixels
            }
        }
        guard let decoded = await decodedImage(
            for: source, maxPixelSize: maxPixelSize, prefetched: prefetched, rotation: rotation
        ) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        return await Self.renderBuffer(from: decoded)
    }

    // MARK: - フルサイズデコードの同時実行数

    /// フルサイズ(ページ表示用)のデコードを同時に走らせてよい数。
    ///
    /// ■ なぜ絞るのか(リソースモニタの実測に基づく)
    /// 1枚のデコード中は、最終的にキャッシュへ入る`PagePixelBuffer`(幅×高さ×4)の**約3倍**の
    /// メモリを一時的に使う(ImageIOのデコード結果のビットマップ、描き写し中のバッファ、
    /// ImageIO内部の作業領域)。先読みは前後`prefetchPageCount`枚を一斉に始めるので、設定が
    /// 10なら21枚ぶんが同時に走り、2400×3400の本で起動直後のfootprintが2.4GBまで跳ねていた
    /// (定常は580MB。先読み3枚なら924MB、0枚なら459MB、と枚数に比例)。
    ///
    /// 同時数を絞れば、一時メモリは「この数 × 3倍」で頭打ちになる。先読みは直列に近くなるが
    /// 1枚数十msなので、21枚でも1秒程度で終わり体感には乗らない。
    ///
    /// ■ 表示要求は先読みより先に通す
    /// 待ち行列は2本(表示要求・先読み)で、空きが出たら表示要求を先に起こす。これが無いと、
    /// ページ送りの直後に表示したいページが、先に並んでいた先読み21枚の後ろで待つことになる。
    ///
    /// 2は「メモリの頭打ち(2×3倍≒200MB)」と「コアを遊ばせない」の折衷。コア数の半分を
    /// 上限にし、コアが少ないマシンではそれに合わせて減らす(最低1)。
    private static let maxConcurrentDecodes = max(1, min(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    private var activeDecodes = 0
    /// 空き待ち。`key`はpixels(at:)のinFlightKey(合流の突き合わせ用。無い経路はnil)。
    private struct DecodeWaiter {
        let key: String?
        let continuation: CheckedContinuation<Void, Never>
    }
    private var urgentDecodeWaiters: [DecodeWaiter] = []
    private var prefetchDecodeWaiters: [DecodeWaiter] = []

    private func acquireDecodeSlot(isPrefetch: Bool, waiterKey: String?) async {
        if activeDecodes < Self.maxConcurrentDecodes {
            activeDecodes += 1
            return
        }
        // 空きが無ければ待つ。起こされた時点でスロットは自分のものになっている
        // (releaseDecodeSlotがactiveDecodesを減らさずに次を起こす)。キャンセルされた
        // タスクも一度は起こされ、呼び出し側のisCancelledチェックで即座に
        // releaseDecodeSlotへ進むので、スロットが漏れることはない。
        await withCheckedContinuation { continuation in
            let waiter = DecodeWaiter(key: waiterKey, continuation: continuation)
            // 先読みとして始まった読み込みでも、網越しのページを取り寄せている間(decodedPixels が枠の前に取る)に表示要求が
            // 合流していれば、先読みの列には並ばない: その合流の時点では列にまだいない(promoteDecodeWaiter は何もできない)ので、
            // ここで見る。合流した表示要求は pixels(at:) が cancellableInFlightKeys から外している。
            let queuesAsPrefetch = isPrefetch && (waiterKey.map { cancellableInFlightKeys.contains($0) } ?? true)
            if queuesAsPrefetch {
                prefetchDecodeWaiters.append(waiter)
            } else {
                urgentDecodeWaiters.append(waiter)
            }
        }
    }

    /// 先読みとして空き待ちに並んでいる読み込みへ表示要求が合流したとき、その待ちを
    /// 表示要求の列の末尾へ移す(監査で指摘)。
    ///
    /// これが無いと、速いページ送りの直後に表示したいページが、先に並んでいた他の先読み
    /// (最大で先読み数ぶん)の後ろで待たされる。合流の時点ではまだデコードが始まっていない
    /// (=まだ列にいる)ことも多く、その場合に効く。既に走っていれば何もしない。
    ///
    /// 網越しのページの先読みは、枠を取る前にバイト列を取り寄せている最中で、列にも走ってもいない。
    /// この関数は何もできないので、その読み込みが後で枠を待つとき、acquireDecodeSlot が合流済みかを見て表示要求の列へ並べる。
    private func promoteDecodeWaiter(forKey key: String) {
        // 網越しのページの先読みがまだ取り寄せの門で待っていれば、表示の列へ移す(StackNestRequestGate.promote)。
        cachedStackNestReader?.requestGate.promote(key: key)
        // 同じ鍵の待ちが 2 つあるときは新しい方(後ろ)を移す。取り消した先読みが鍵に残ったまま、同じ鍵で新しい読み込みを始めることが
        // ある(上の inFlight の合流の決まり。2026-10-24 のレビュー)ので、前の方は取り消し済みの古い待ちでありうる。
        guard let index = prefetchDecodeWaiters.lastIndex(where: { $0.key == key }) else { return }
        urgentDecodeWaiters.append(prefetchDecodeWaiters.remove(at: index))
    }

    /// テスト用: デコードの枠を、空いているぶんすべて塞ぐ(塞いだ数を返す)。待ち行列の順序を、デコードの速さに頼らずに見るため。
    func occupyDecodeSlotsForTesting() -> Int {
        let free = max(Self.maxConcurrentDecodes - activeDecodes, 0)
        activeDecodes += free
        return free
    }

    /// テスト用: `occupyDecodeSlotsForTesting` で塞いだ枠を返す。
    func releaseOccupiedDecodeSlotsForTesting(_ count: Int) {
        for _ in 0..<count { releaseDecodeSlot() }
    }

    /// テスト用: デコードの空き待ちの数(表示要求の列・先読みの列)。
    var decodeWaiterCountsForTesting: (urgent: Int, prefetch: Int) {
        (urgentDecodeWaiters.count, prefetchDecodeWaiters.count)
    }

    /// テスト用: まだ表示要求が合流していない読み込み(先読みだけが握っているもの)の数。表示要求が先読みの読み込みへ
    /// 合流すると、その鍵が外れて数が減る(合流した瞬間をテストが見るため)。
    var cancellableInFlightCountForTesting: Int { cancellableInFlightKeys.count }

    private func releaseDecodeSlot() {
        if !urgentDecodeWaiters.isEmpty {
            urgentDecodeWaiters.removeFirst().continuation.resume()
        } else if !prefetchDecodeWaiters.isEmpty {
            prefetchDecodeWaiters.removeFirst().continuation.resume()
        } else {
            activeDecodes -= 1
        }
    }

    // MARK: - サムネイルデコードの同時実行数

    /// サムネイル(進捗バー用・拡大サムネイル・ホバープレビュー)のデコードを同時に走らせて
    /// よい数。フルサイズとは別の枠で、互いに待たせない。
    ///
    /// ■ なぜサムネイルも絞るのか(監査で指摘)
    /// 以前は「サムネイルは1枚の一時メモリが小さい」として絞っていなかった。しかし
    /// `CGImageSourceCreateThumbnailAtIndex`はJPEG以外(PNG/WebP/GIF/BMP/TIFF)では元画像を
    /// フル解像度で展開してから縮小するため、一時メモリは出力の大きさではなく**元画像の
    /// 大きさ**で決まる(4000×6000のPNGなら1枚あたり約96MB)。ページ一覧は表示中のセルの数だけ
    /// 一斉にデコードを始める ―― セルを小さくした大型ディスプレイでは100を超え、拡大
    /// プレビューの先読みをONにするとさらに1600px版が重なる。PNG中心の本では数GBの一時
    /// メモリが一瞬で積み上がっていた。
    ///
    /// ■ 速度は落とさない
    /// デコードはCPU負荷なので、コア数を超えて同時に走らせても速くはならない。コア数
    /// (上限8・下限2)で頭打ちにすれば、体感の読み込み時間は変わらずに一時メモリだけが
    /// 「この数 × 元画像1枚」で止まる。ディスクキャッシュから戻る経路(renderBuffer)は
    /// デコードを伴わないのでこの枠を通らない。
    private static let maxConcurrentThumbnailDecodes = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
    private var activeThumbnailDecodes = 0
    private var thumbnailDecodeWaiters: [CheckedContinuation<Void, Never>] = []

    private func acquireThumbnailDecodeSlot() async {
        if activeThumbnailDecodes < Self.maxConcurrentThumbnailDecodes {
            activeThumbnailDecodes += 1
            return
        }
        // acquireDecodeSlotと同じ規約: 起こされた時点でスロットは自分のもの
        // (releaseThumbnailDecodeSlotがactiveThumbnailDecodesを減らさずに次を起こす)。
        await withCheckedContinuation { continuation in
            thumbnailDecodeWaiters.append(continuation)
        }
    }

    private func releaseThumbnailDecodeSlot() {
        if !thumbnailDecodeWaiters.isEmpty {
            thumbnailDecodeWaiters.removeFirst().resume()
        } else {
            activeThumbnailDecodes -= 1
        }
    }

    /// CGImage → PagePixelBufferの描き写しをバックグラウンドタスクで行う。
    /// `nonisolated static`: actorの状態に触らないことを型で示す(actorの外で走らせるため)。
    private nonisolated static func renderBuffer(from image: CGImage) async -> PagePixelBuffer? {
        let task = Task.detached(priority: .userInitiated) { () -> PagePixelBuffer? in
            PagePixelBuffer(rendering: image)
        }
        return await task.value
    }

    /// ページ1枚分の実際の取得+デコード(またはPDFの場合は描画)を行う。このメソッド自体は
    /// actorに分離されているため、readers/pdfDocumentsなどのactor隔離プロパティへ安全に
    /// アクセスできる(image(at:)内のTaskクロージャは静的にはこのactorに分離されているとは
    /// 保証されないため、`await self.decodedImage(...)`という形でここへ入ってくる)。
    ///
    /// フォルダ内画像・アーカイブ内画像は、rawDataでバイト列を取り出したうえで、デコード自体
    /// (CPU負荷が高い)をactorの外のバックグラウンドタスクで行う。一方PDFのページ描画は、
    /// CGPDFDocument/CGPDFPageというCore Graphicsの参照型をactorの外(Task.detached、
    /// @Sendableクロージャ)へ持ち出さずに使うため、actor内で直接CGImageまで作る
    /// (1ページ分の描画は画像デコードほど重くなく、actorを長時間ブロックする心配は小さい)。
    /// - Parameter prefetched: 呼び出し側が先に取り寄せたバイト列(網越しのページ。decodedPixels がデコードの枠を取る前に取る)。
    ///   nil ならここで読む。
    /// - Parameter rotation: ファイルの向きの代わりに使う向き(decodedPixels の同名の引数)。
    private func decodedImage(
        for source: PageSource, maxPixelSize: CGFloat, prefetched: Data? = nil, rotation: Int? = nil
    ) async -> CGImage? {
        let decoded: CGImage?
        switch source {
        case .pdf(let container, let pageIndex):
            guard !Task.isCancelled else { return nil }
            decoded = renderPDFPage(container: container, pageIndex: pageIndex, maxPixelSize: maxPixelSize, rotation: rotation)
        case .file, .archive:
            let fetched: Data?
            if let prefetched { fetched = prefetched } else { fetched = await rawData(for: source) }
            guard let data = fetched else { return nil }
            guard !Task.isCancelled else { return nil }
            // デコードはactorの外(バックグラウンドタスク)で行い、
            // 他のページのリクエストをここで足止めしないようにする。
            // (Task.detachedのトレーリングクロージャに対する戻り値の型推論がXcodeのバージョンによって
            //  不安定なことがあるため、クロージャの戻り値の型を明示し、Taskの生成とvalueの待ち受けを
            //  分けて書くことで確実に型が決まるようにしている)
            let wantsHeader = Self.headerCacheKey(for: source).map { headerInfoCache[$0] == nil } ?? false
            let orientation = rotation.map(PageRotation.orientation(for:))
            let decodeTask = Task.detached(priority: .userInitiated) { () -> (CGImage?, ImageDecoder.HeaderInfo?) in
                (ImageDecoder.decode(data, maxPixelSize: maxPixelSize, orientationOverride: orientation),
                 wantsHeader ? ImageDecoder.headerInfo(of: data) : nil)
            }
            let (image, header) = await decodeTask.value
            if let header { noteHeaderInfo(header, byteCount: data.count, for: source) }
            decoded = image
        }

        guard let decoded else { return nil }
        guard contrastCorrectionEnabled else { return decoded }
        guard !Task.isCancelled else { return decoded }
        // 補正自体(ダウンサンプルでの分析+GPUでのレベル補正)も相応にCPU/GPU負荷があるため、
        // decodeTaskと同じくactorの外(バックグラウンドタスク)へ逃がし、他のページの
        // リクエストをここで足止めしないようにする。ContrastCorrector.applyはカラーページの
        // 判定・除外も内部で行うため、ここでは常に呼ぶだけでよい。
        let correctionTask = Task.detached(priority: .userInitiated) { () -> CGImage in
            ContrastCorrector.apply(to: decoded)
        }
        return await correctionTask.value
    }

    /// この本が持っている`ComicInfo.xml`を解析して返す(無ければnil)。
    ///
    /// CBZ書き出しが、元ファイルのComicInfo.xmlを引き継ぐために使う。
    ///
    /// 書庫の場合にComicInfoResolver.resolve(bookAt:)を直接呼ぶと、既にこのPageLoaderが
    /// 開いているのと同じ書庫をもう一度開き直すことになる(7zは一覧を得るだけでも重い)。
    /// ここに置くことで、開いてあるReaderをそのまま使い回せる。**Reader自体はこのactorの外へ
    /// 出さない**(CLAUDE.mdの「archive/PDFのハンドルはactor隔離のまま保つ」という制約に従い、
    /// 解析までをこの中で完結させる)。
    ///
    /// フォルダの本はこのPageLoaderが書庫を持たないため、パスから直接探す経路へ振り分ける。
    /// 「書庫だがComicInfo.xmlが無い」と「そもそも書庫ではない」を呼び出し側で区別せずに
    /// 済むよう、振り分けまでをこの1つのメソッドに閉じてある。
    ///
    /// - Parameter bookSourceURL: MangaBook.sourceURL(フォルダの本を探す場合にだけ使う)。
    func sourceComicInfo(bookSourceURL: URL) async -> ComicInfo? {
        switch book.pages.first?.source {
        case .archive(let locator, _):
            guard let reader = reader(for: locator) else { return nil }
            // 網越しの reader はページしか返さない(ComicInfo.xml は無い)。探すと一覧(manifest)の往復をこの actor の上で
            // 待つことになるので、探さない。
            guard !(reader is any RemoteArchiveReading) else { return nil }
            return ComicInfoResolver.resolve(reader: reader)
        case .file:
            // 画像フォルダ。reader を使わないので `FileSystem` の上で読む(2026-10-25 の監査 A2-4。以前は actor の上 = 協調スレッド
            // プールでフォルダのファイルを読んでいた。フォルダはネットワーク上にありうる)。
            return await FileSystem.run { access in ComicInfoResolver.resolve(bookAt: bookSourceURL, access: access) }
        case .pdf, nil:
            // PDFはComicInfo.xmlを持たない形式。
            return nil
        }
    }

    /// 本を開いたときの ComicInfo.xml の取り込み(ViewerViewModel.importComicInfoIfNeeded)のための解析。
    ///
    /// `ComicInfoResolver.resolve(bookAt:)` と同じものを探すが、**本そのものが書庫なら、このPageLoaderが既に開いている
    /// 書庫の reader で読む**。以前は取り込みのたびに書庫を開き直していたため、1 冊を開くあいだに同じ書庫の一覧を
    /// もう 1 回取っていた(ブックマークの無い本では開くたびに。ZIPFoundation の一覧はエントリごとにローカルヘッダーを
    /// 読むので、ネットワークボリューム上では「エントリ数 × 往復」になる。2026-09-24。docs/plans/network-volume-study.md)。
    ///
    /// 探すのは**本そのものの書庫の直下**(`resolve(bookAt:)` と同じ)。`sourceComicInfo(bookSourceURL:)` は先頭ページの
    /// 書庫を見るので、先頭ページが入れ子の書庫の中にある本では答えが違う ―― こちらを取り込みに使う。
    /// 本が書庫でなければ(フォルダ)呼び出し側がフォルダを直接探す(actor の外で)。
    ///
    /// 無いのか読めなかったのかも答える(`ComicInfoResolver.Lookup`、2026-09-26)。**解放した後・書庫を開けなかったときは
    /// `.unreadable`** ―― 「無い」と答えると、本を開いてすぐ閉じただけで「ComicInfo.xml が無い本」と構造キャッシュに覚えられ、
    /// ファイルが変わるまで取り込みが試されなくなる(ViewerViewModel.importComicInfoIfNeeded)。
    func bookArchiveComicInfo() -> ComicInfoResolver.Lookup {
        guard !isReleased else { return .unreadable }
        let url = book.sourceURL
        guard isArchiveFile(url.lastPathComponent), let reader = reader(for: ArchiveLocator(rootURL: url)) else { return .unreadable }
        return ComicInfoResolver.lookup(reader: reader)
    }

    /// フォルダの本の 1 ページを読む(`rawData(for:)`。**ブロッキングする**ので `FileSystem` の上で呼ぶ)。
    ///
    /// 書庫内エントリと同じ上限(maxDecodableEntryBytes)をフォルダの本にも掛ける
    /// (監査で指摘: 以前はこちらだけ上限が無く、画像フォルダに置かれた巨大な
    /// ファイルを丸ごとメモリへ読んでいた)。サイズの問い合わせはstat 1回で、
    /// 読み込み本体に比べれば無視できる。
    nonisolated private static func readPageFile(at url: URL, access: borrowing FileAccess) -> Data? {
        if let fileSize = (try? access.info(url, followingLinks: false, [.fileSize]).get())?.fileSize,
           Int64(fileSize) > maxDecodableEntryBytes {
            return nil
        }
        return try? access.read(url)
    }

    /// 網越しの reader(StackNest の参照ファイルの本)のページなら、その reader。ほかの本では書庫の reader に触れずに nil
    /// (2026-10-18 のレビュー: 以前は `reader(for:)` を通していて、ふつうの書庫の本でも、デコードの枠を取る前に毎回 reader を
    /// 引き、LRU から追い出された入れ子の書庫をここで展開し直しえた)。
    /// 網越しのページか(`remoteReader(for:)` と同じ判定。reader は作らない)。
    private func isRemoteSource(_ source: PageSource) -> Bool {
        guard book.stackNestReference != nil, case .archive(let locator, _) = source else { return false }
        return locator.nestedPath.isEmpty
    }

    /// 網越しの読み込みを待つ。待っている人が**全員**取り消したら、読み込みそのもの(`task`)を取り消す ―― 門の待ち
    /// (StackNestRequestGate)からも部品の要求からも抜ける。1 人でも待っていれば続ける。読み込みは切り離した Task なので、
    /// 呼び出し側の取り消しはそのままでは届かない(2026-10-19 のレビュー)。
    ///
    /// 札は**読み込みごと**に数える(鍵に Task を足す。2026-10-24 のレビュー: 取り消し済みの読み込みが鍵に残っている間に同じ鍵で
    /// 新しい読み込みを始めるようになったので、鍵だけで数えると古い読み込みの待ち人の札が新しい方の札と混ざり、最後に抜けた古い
    /// 札が古い方だけを取り消して、待つ人のいない新しい読み込みが門の枠を握ったまま残りえた)。
    private func awaitRemote<Value: Sendable>(_ task: Task<Value?, Never>, key inFlightKey: String) async -> Value? {
        let key = "\(inFlightKey)#\(task.hashValue)"
        let token = UUID()
        let waiters = remoteWaiters
        waiters.enter(key: key, token: token)
        let value = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            // 取り消しで返した最後の 1 人なら、その場で読み込みを取り消す(`remoteWaiters` のコメント)。
            if waiters.leave(key: key, token: token) { task.cancel() }
        }
        // 終わって返す札(取り消しで返していれば、もう無いので何もしない)。
        _ = waiters.leave(key: key, token: token)
        return value
    }

    private func remoteReader(for source: PageSource) -> (any RemoteArchiveReading)? {
        guard let reference = book.stackNestReference, case .archive(let locator, _) = source, locator.nestedPath.isEmpty
        else { return nil }
        return stackNestReader(for: reference, at: locator.rootURL)
    }

    /// 1 ページぶんの元のバイト列。
    ///
    /// フォルダの本(`.file`)は **`FileSystem` の上で読む**(2026-10-11 の規約監査)。以前は actor の上、つまり協調スレッドプールで
    /// 同期に読んでいたので、応答しない共有の上のフォルダの本ではページ送り・先読みのたびにプールのスレッドが塞がった(SMB は 30 秒)。
    /// フォルダの本は actor が守る共有状態(書庫の reader)に触らないので、actor の上で読む理由が無い。書庫のエントリは reader が
    /// スレッド安全でないので、これまでどおり actor の上(このプロジェクトの約束。CLAUDE.md の PageLoader の項)。
    private func rawData(for source: PageSource) async -> Data? {
        switch source {
        case .file(let url):
            return await FileSystem.run { access in Self.readPageFile(at: url, access: access) }
        case .archive(let locator, let entryPath):
            // 網越しの reader は async の口で待つ(表示の列。スレッドも actor も塞がない。StackNestRequestGate)。ほかの reader は
            // 今までどおり actor の中で、待ちを挟まずに読む(この case の残り)。
            if let remote = remoteReader(for: source) { return try? await remote.pageData(at: entryPath, priority: .display) }
            guard let reader = reader(for: locator) else { return nil }
            // 解凍爆弾よけ: 展開後サイズが上限を超えるエントリは読み込まない
            // (maxDecodableEntryBytesのコメント参照)。申告サイズを取れない形式でも、
            // reader 側が事前確保を抑えているためトラップ/過大確保にはならない(zip・rar とも上限 64MB)。
            if let size = reader.entryUncompressedSize(at: entryPath), size > Self.maxDecodableEntryBytes {
                return nil
            }
            return try? reader.data(at: entryPath)
        case .pdf:
            // PDFはdecodedImage(for:maxPixelSize:)側で直接renderPDFPageに振り分けられるため、
            // ここが実際に呼ばれることはない(switchを網羅させるためのプレースホルダー)。
            return nil
        }
    }

    /// PDFファイルごとにCGPDFDocumentを使い回す。アーカイブのreader(for:)と同様の考え方。
    ///
    /// 書庫の中のPDF(ユーザー要望による、フォルダ/書庫の中のPDF・EPUBの統合。
    /// BookLoader.collectPages参照)は、書庫からバイト列を取り出してCGDataProviderから作る。
    /// この場合CoreGraphicsが中身を丸ごと抱えたままになるため、ディスク上のPDF(mmapで
    /// 必要なところだけ読む)と違って常駐する ―― 章ごとにPDFが並んだ本で溜め込まないよう、
    /// メモリ上のPDFだけは持っておく本数に上限を設けて古いものから手放す。
    private func pdfDocument(for container: PDFContainer) -> CGPDFDocument? {
        let key = container.cacheKey
        if let cached = pdfDocuments[key] {
            // 使用順を更新するのはメモリ上のPDF(書庫の中のPDF)だけ。ディスク上のPDFは
            // 追い出しの対象ではないので、順序の列にも入れない。
            if case .entry = container { touchInMemoryPDF(key) }
            return cached
        }
        let document: CGPDFDocument?
        switch container {
        case .file(let url):
            // 窓口の読み手で読む。ネットワークボリューム上なら読み込み層を通し、残りを裏で取り寄せる(openPDFDocument のコメント)。
            document = openPDFDocument(at: url, stagesWholeFile: stagesWholeFile)
        case .entry(let locator, let entryPath):
            guard let reader = reader(for: locator) else { return nil }
            document = BookLoader.pdfDocument(atEntry: entryPath, in: reader)
        }
        guard let document else { return nil }
        pdfDocuments[key] = document
        if case .entry = container {
            touchInMemoryPDF(key)
            evictInMemoryPDFsIfNeeded()
        }
        return document
    }

    /// メモリ上に載っているPDF(書庫の中のPDF)の使用順を更新する。
    private func touchInMemoryPDF(_ key: String) {
        guard let index = inMemoryPDFKeys.firstIndex(of: key) else {
            inMemoryPDFKeys.append(key)
            return
        }
        inMemoryPDFKeys.append(inMemoryPDFKeys.remove(at: index))
    }

    /// 上限を超えたぶんを、使っていないものから手放す。次にそのページへ戻ってきたときに
    /// 取り出し直されるだけで、動作は変わらない(NestedArchiveResolverのLRUと同じ考え方)。
    private func evictInMemoryPDFsIfNeeded() {
        while inMemoryPDFKeys.count > Self.maxInMemoryPDFDocuments {
            let key = inMemoryPDFKeys.removeFirst()
            pdfDocuments[key] = nil
        }
    }

    /// PDFの指定ページ(0始まり)を、長辺がmaxPixelSizeに収まる解像度でCGImageとして描画する。
    /// 透過を持つPDFページ(白紙部分が透明になっている場合など)でも、他の画像ページと同様に
    /// 不透明な画像として扱えるよう、白背景の上に描画する。
    private func renderPDFPage(
        container: PDFContainer, pageIndex: Int, maxPixelSize: CGFloat, rotation: Int? = nil
    ) -> CGImage? {
        renderPDFPixels(container: container, pageIndex: pageIndex, maxPixelSize: maxPixelSize, rotation: rotation)?.makeImage()
    }

    /// renderPDFPageの本体。描画先はPagePixelBufferが確保したmmap領域で、CGImageを経由しない
    /// (PagePixelBuffer.init(width:height:grayscale:colorSpace:draw:)のコメント参照)。
    /// - Parameter rotation: ページの `/Rotate` の代わりに使う回転(利用者の記録。PDFPageGeometry.overridingRotation)。
    private func renderPDFPixels(
        container: PDFContainer, pageIndex: Int, maxPixelSize: CGFloat, rotation: Int? = nil
    ) -> PagePixelBuffer? {
        guard let document = pdfDocument(for: container) else { return nil }
        // CGPDFDocumentのページ番号は1始まり(pageIndexは0始まり)。
        guard let page = document.page(at: pageIndex + 1) else { return nil }

        // 向き(`/Rotate`)と範囲(CropBox)は Finder(PDFKit)で見たとおりに(PDFPageGeometry のコメント。2026-11-23 まで
        // MediaBox をそのまま描いていて、`/Rotate 180` のページが天地逆に出ていた)。
        guard let geometry = PDFPageGeometry(page: page)?.overridingRotation(rotation),
              let scale = pdfRenderScale(for: page, maxPixelSize: maxPixelSize)
        else { return nil }
        let (pixelWidth, pixelHeight) = geometry.pixelSize(scale: scale)

        return PagePixelBuffer(
            width: pixelWidth, height: pixelHeight, grayscale: false,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        ) { context in
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(pixelWidth), height: CGFloat(pixelHeight)))

            geometry.prepare(context, scale: scale)
            context.drawPDFPage(page)
        }
    }

    /// PDFのページを描くときの倍率(pt→px)。寸法が取れないページはnil。
    /// renderPDFPixelsと、highResolutionImage(at:)の「表示用と同じ倍率になるか」の判定が共用する。
    private func pdfRenderScale(for page: CGPDFPage, maxPixelSize: CGFloat) -> CGFloat? {
        guard let geometry = PDFPageGeometry(page: page) else { return nil }
        // 回転前の枠で計算してよい: 長辺で決まる倍率(下の min)は 90° 回しても変わらない。
        let box = geometry.box
        // 埋め込み画像の解像度と比べるのは MediaBox(スキャンの画像はふつう紙全体 = MediaBox を覆う。CropBox で比べると、
        // 切り取ったぶん要らない高さの倍率になる)。画像はページの回転前の座標に置かれるので、画像の幅は箱の幅に対応する。
        let mediaBox = page.getBoxRect(.mediaBox)
        let imageFrame = mediaBox.hasUsablePDFPageSize ? mediaBox : box

        // PDFのページ寸法はpt(72dpi基準)でしか分からないため、要求された最大ピクセル数まで
        // 無条件に引き伸ばすと、中身より高い解像度で描くことになる。画像ファイルの側は
        // ImageDecoder.decodeがCGImageSourceCreateThumbnailAtIndexで**拡大はしない**ため、
        // PDFだけが「元の解像度に関わらず常に上限いっぱいまで拡大する」という非対称な扱いに
        // なっていた。拡大鏡・ピンチ拡大用のhighResolutionMaxPixelSize(8000)では、A5相当の
        // ページ1枚で5650×8000≈181MBに達し、見開き2枚とその結合画像まで同時に抱えると
        // 1GB近くを一度に確保することになる(実機でメモリ逼迫によるプロセス終了を確認)。
        //
        // 埋め込み画像の実解像度(=このPDFが実際に持っている情報量)を上限にする。
        // ただし通常表示ぶん(pageMaxPixelSize相当)は下回らせない。ベクター描画主体の
        // ページで、たまたま小さな画像(ロゴ等)しか埋め込まれていない場合に、その小ささへ
        // 引きずられて粗くなるのを防ぐため。画像を1枚も持たないページでは従来どおり
        // 要求どおりの解像度で描く。
        let requestedScale = min(maxPixelSize / box.width, maxPixelSize / box.height)
        let baselineScale = min(
            ImageDecoder.pageMaxPixelSize / box.width,
            ImageDecoder.pageMaxPixelSize / box.height
        )
        var scale = requestedScale
        if let embedded = PDFImageExtractor.largestEmbeddedImagePixelSize(of: page) {
            let naturalScale = max(
                CGFloat(embedded.width) / imageFrame.width,
                CGFloat(embedded.height) / imageFrame.height
            )
            if naturalScale > 0 {
                scale = min(requestedScale, max(naturalScale, baselineScale))
            }
        }
        return scale
    }

    /// この本の書庫のreaderを得る。入れ子の書庫は、ここで初めて必要になった時点で
    /// 親から取り出される(NestedArchiveResolver参照)。
    ///
    /// Readerは常にactor隔離されたメソッドの中で同期的に使い切られる(rawData/pageSize/
    /// pageImageInfoのいずれも、これで受け取ってからawaitを挟まずに読み終える)ため、
    /// Resolver側のLRUが途中で追い出しても「今まさに誰かが使っているReader」が
    /// 無効になることはない(追い出しは参照を外すだけで、実体はARCが保つ)。
    ///
    /// 失敗(壊れた書庫、上限超え、親からの取り出し失敗)はnilを返す。呼び出し側は
    /// 従来どおり「そのページは読めなかった」として扱えばよい。
    private func reader(for locator: ArchiveLocator) -> ArchiveReading? {
        if let reference = book.stackNestReference, locator.nestedPath.isEmpty {
            return stackNestReader(for: reference, at: locator.rootURL)
        }
        return try? resolver.reader(for: locator)
    }

    /// StackNest の参照ファイルの本の reader(作ったら控える)。`book` が持つ、開いたときに読んだ参照から作る ―― resolver を
    /// 通すと `makeArchiveReader(for:)` が参照ファイルをこの actor の上で読み直す(応答しないボリュームの上では協調スレッドを
    /// 塞ぐ。FileSystem の型コメント)。開いた後で StackNest が書き直したファイルを読むと、ビューア(ViewerViewModel.stackNestBook)と
    /// 別のセッションになり、ページの読み出しで記録した恒久的な失敗がビューアに見えなかった。
    private func stackNestReader(for reference: StackNestBookReference, at url: URL) -> StackNestReferenceReader? {
        if let cachedStackNestReader { return cachedStackNestReader }
        // 手放した後は作り直さない(2026-10-18 のレビュー: 手放した後に届いた寸法・情報・書き出しの要求が reader を作り直し、
        // 手放したはずのセッションを PageLoader がまた握っていた)。
        guard !isReleased else { return nil }
        let reader = try? StackNestReferenceReader(reference: reference, at: url)
        cachedStackNestReader = reader
        return reader
    }

    /// 入れ子の書庫のためにいま使っている資源(リソースモニタ用)。
    func nestedArchiveStatistics() -> NestedArchiveResolver.Statistics {
        resolver.statistics()
    }

    /// 環境設定「入れ子書庫をメモリに置く上限」の変更を反映する。
    func setNestedArchiveMemoryLimit(bytes: Int) {
        resolver.setLimits(.standard(inMemoryBytes: bytes))
    }
}

/// `PageLoader.cacheStatistics()`が返す、ある時点のメモリキャッシュと先読みの状態。
/// リソースモニタ(ResourceMonitorSnapshot)の材料で、PageLoaderの外へはこの値型だけを出す。
nonisolated struct PageCacheStatistics: Equatable, Sendable {
    /// ページ画像。`keys`は`PageRef.id`。
    var pageImages: PagePixelCache.Snapshot
    var pageImageLimitBytes: Int
    /// 進捗バー用サムネイル。`keys`は`PageRef.id`。
    var thumbnails: PagePixelCache.Snapshot
    var thumbnailLimitBytes: Int
    /// 拡大サムネイル。`keys`は`"\(PageRef.id)|\(px)"`。
    var gridThumbnails: PagePixelCache.Snapshot
    var gridThumbnailLimitBytes: Int
    /// 入れ子の書庫のためにいま確保しているもの(NestedArchiveResolver.Statistics)。
    /// メモリ上の書庫はページ画像と並ぶ「説明のつくメモリ」で、一時ファイルは
    /// リソースモニタの「一時ファイル」の中身そのもの。
    var nestedArchives: NestedArchiveResolver.Statistics
    /// いま先読みのタスクが走っている(まだ終わっていない)ページのインデックス。
    /// 「設定より広く先読みしていないか」の判定に使う。残留しているページとは別物
    /// (残留は上限内ならいくらあっても正常)。
    var prefetchingIndices: Set<Int>
}

/// 網越しの読み込みを待っている人の札(`PageLoader.remoteWaiters`)。取り消しの閉包からその場で触れるよう、actor の外でロックで守る。
nonisolated final class RemoteWaitBook: Sendable {
    private let waiters = OSAllocatedUnfairLock(initialState: [String: Set<UUID>]())

    func enter(key: String, token: UUID) {
        waiters.withLock { _ = $0[key, default: []].insert(token) }
    }

    /// 札を返す。返したのがその鍵の最後の 1 枚なら true(返す札が無かったら false)。
    func leave(key: String, token: UUID) -> Bool {
        waiters.withLock { table in
            guard var tokens = table[key], tokens.remove(token) != nil else { return false }
            table[key] = tokens.isEmpty ? nil : tokens
            return tokens.isEmpty
        }
    }
}
