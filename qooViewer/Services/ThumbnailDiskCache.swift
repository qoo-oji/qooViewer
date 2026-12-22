import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// ページサムネイル(ImageDecoder.progressBarThumbnailMaxPixelSize = 240px)を、アプリの
/// キャッシュディレクトリへ永続化しておくための保管庫。
///
/// なぜ必要か: PageLoaderのthumbnailCache(NSCache)は開いている本ごと・メモリ上だけのもので、
/// 本を閉じるかウインドウを閉じると失われる。「ブックマーク・レイアウトの編集」ウインドウは
/// 左ペインで本を選ぶたびにBookLoader.load()とPageLoaderの生成をやり直すため、同じ本を
/// 行き来するだけで毎回アーカイブを開き直してサムネイルをデコードし直していた。本体が
/// 未接続の外付け/ネットワークボリューム上にあると、これがそのまま描画待ちになる。
///
/// サムネイルはローカルの~/Library/Caches配下へ置くため、本体が低速なボリュームにあっても
/// 2回目以降はローカルディスクから読める。キャッシュディレクトリなので、容量が逼迫すれば
/// OSに削除されうるし、Time Machineのバックアップ対象にもならない(消えても再生成できる
/// 情報しか置かない)。
///
/// ただし、これは**既定では無効**である(環境設定「キャッシュ」でONにする)。
/// 速くなるぶんディスクを確実に消費する機能であり、黙って数百MBを使ってよいものではない
/// ―― 導入当初は黙って作り続けていて、ユーザーから「数日で数百MBになっていて驚いた」という
/// 報告を受けた。ON/OFFと合計上限はConfigurationとしてAppPreferencesから押し込まれる。
///
/// actorそのものは(このプロジェクトの既定のMainActor隔離とは無関係に)固有の隔離を持つため、
/// `nonisolated`の指定は不要かつ書けない。複数の本・複数のウインドウから同時に触っても安全。
actor ThumbnailDiskCache: DiskCache {
    static let shared = ThumbnailDiskCache()

    /// 設定と刈り込みの帳簿(DiskCacheBudget)。configure が届くまでは無効 ―― 起動直後に 1 枚でも書いてしまうことを防ぐ。
    ///
    /// ■ なぜON/OFFできるようにしたか
    /// ユーザー報告: 数日使っただけでキャッシュフォルダが数百MBに膨れていて驚いた。
    /// 以前はこのキャッシュを黙って作り続けており(上限200MB固定、ユーザーには存在も
    /// 止める手段も見えない)、ディスクを食っていることに気づく機会が無かった。
    /// 上限の初期値(200MB)は置き値で、正典はAppPreferences側(defaultThumbnailDiskCacheLimitMB)。
    var budget = DiskCacheBudget(.init(isEnabled: false, maxTotalBytes: 200 * 1024 * 1024))

    /// 保存先(~/Library/Caches/<bundle id>/PageThumbnails)。
    nonisolated let folder: DocumentFolder?

    private init() {
        folder = Self.creating(.pageThumbnails)
    }

    /// 置き場を指定して作る。**テストのための口**で、通常は`shared`だけを使う ――
    /// テストが実物のキャッシュ(利用者のサムネイル/ページ一覧)へ書き込まないようにするため。
    init(folder: DocumentFolder?) {
        self.folder = folder
    }

    // MARK: - キー

    /// 1冊分の識別子。サムネイルの中身が変わりうる要素をすべて含める。
    ///
    /// - bookID: 本のパス
    /// - modificationDate / fileSize: 本体が差し替えられたら別物として扱うための指紋
    ///   (BookReadingStateのrecordedSourceModificationDate/recordedSourceFileSizeと同じ考え方)
    /// - contrastCorrectionEnabled: 補正の有無でデコード結果が変わる
    ///   (PageLoader.setContrastCorrectionEnabledがNSCacheを捨てるのと同じ理由)
    /// - maxPixelSize: サムネイルの寸法
    /// PDF のページの描き方の世代。描いた絵が変わる直し方をしたら上げる(PDF を含む本の鍵だけが変わり、古い絵は使われずに
    /// 容量の上限で追い出される)。
    /// - 1(指紋に何も足さない): MediaBox をそのまま描き、`/Rotate` を見ていなかった
    /// - 2: `/Rotate` と CropBox を反映(PDFPageGeometry、2026-11-23)
    static let pdfRenderingGeneration = 2

    struct BookKey: Hashable, Sendable {
        let bookID: String
        let modificationDate: Date?
        let fileSize: Int64?
        let contrastCorrectionEnabled: Bool
        let maxPixelSize: CGFloat
        /// PDF のページを含む本か。含む本だけ、指紋に PDF の描き方の世代(`pdfRenderingGeneration`)が入る。
        var containsPDFPages = false

        var fingerprint: String {
            let date = modificationDate.map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
            let size = fileSize.map(String.init) ?? "-"
            let base = "\(bookID)|\(date)|\(size)|\(contrastCorrectionEnabled)|\(maxPixelSize)"
            // PDF を含まない本の指紋は変えない(画像の本のサムネイルを作り直させない)。
            return containsPDFPages ? base + "|pdf\(ThumbnailDiskCache.pdfRenderingGeneration)" : base
        }
    }

    /// 置き場の中の名前を求めるだけの純粋な計算(ディスクには触れない)。PageRef.idは本の中でのパス相当で、そのままではファイル名に
    /// できないため、本の指紋と合わせてハッシュ化する。
    private nonisolated static func entryName(bookKey: BookKey, pageID: String) -> String {
        DiskCacheBudget.entryName(hashing: "\(bookKey.fingerprint)\u{0}\(pageID)", extension: "png", sharded: true)
    }

    // MARK: - 読み書き

    /// キャッシュ済みのサムネイルを返す。無ければnil。
    ///
    /// `nonisolated`: ファイルの読み出しとデコードをactorの上で行わないため(folderの
    /// コメント参照)。`async`のまま残してあるのは、呼び出し側の`await`をそのまま有効に
    /// しておくためと、将来actorの状態が要るようになったときに呼び出し側を変えずに済むため。
    ///
    /// **`@concurrent`が要る**(監査で指摘 2026-09-09)。このプロジェクトはApproachable
    /// Concurrency(`NonisolatedNonsendingByDefault`)が有効で、`nonisolated async`関数は
    /// **呼び出し側のアクタを引き継いで**走る。`nonisolated`だけでは「actorの外」にはならず、
    /// PageLoader(actor)から呼べばそのactorの上で、画面(MainActor)から呼べばメインスレッドで
    /// ファイルI/Oが走っていた。`@concurrent`を付けて初めてグローバルエグゼキュータへ移る。
    /// この型の他の`nonisolated async`も同じ理由で付けてある。
    /// 読み出しとデコードは FileSystem の決まった実行先の上で(`FileSystem.run(touching: .appContainerOnly)`。段 10 ―― 以前は協調スレッドプールの上で読んでいた。遅いディスクで詰まると
    /// アプリ中の非同期の仕事が止まる。.claude/rules/concurrency-io-sandbox-localization.md)。
    @concurrent nonisolated func thumbnail(bookKey: BookKey, pageID: String) async -> PagePixelBuffer? {
        // 無効のあいだはディスクに何も残っていないので読んでも無駄だが、それ以上に、
        // 読むだけでもヒットしたファイルの更新日時を触ってしまう(下記)ため、必ず先に弾く。
        guard await isEnabled, let folder else { return nil }
        let name = Self.entryName(bookKey: bookKey, pageID: pageID)
        return await FileSystem.run(touching: .appContainerOnly) { (access: borrowing FileAccess) -> PagePixelBuffer? in
            guard let source = folder.imageSource(name),
                  let pixels = ImageDecoder.decodePixels(source: source, maxPixelSize: ImageDecoder.pageMaxPixelSize)
            else { return nil }
            // 最終アクセス日時を更新しておく(刈り込み `trim` がこれを基準に捨てる)。書き込みに
            // 失敗しても実害は無いので結果は見ない。触るのは古くなったときだけ(窓口の `touchIfStale`)。
            folder.touchIfStale(name, using: access)
            return pixels
        }
    }

    /// キャッシュ済みかどうかだけを答える(読み込まず、更新日時も触らない)。
    /// 本全体の下調べ(PageLoader.scanPage)が「まだ無いページだけ作る」ために使う。
    @concurrent nonisolated func hasThumbnail(bookKey: BookKey, pageID: String) async -> Bool {
        guard await isEnabled, let folder else { return false }
        let name = Self.entryName(bookKey: bookKey, pageID: pageID)
        return await FileSystem.run(touching: .appContainerOnly) { access in folder.exists(name, using: access) }
    }

    /// デコード済みのサムネイルを保存する。失敗しても呼び出し側には影響しない
    /// (次回もキャッシュミスになるだけ)。`nonisolated`の理由はthumbnail(bookKey:pageID:)と同じ。
    /// `recording` が `.discarded` なら何もしない(PNG にもしない)。
    @concurrent nonisolated func store(_ image: CGImage, bookKey: BookKey, pageID: String, recording: Recording) async {
        guard recording == .kept, await isEnabled, let folder else { return }
        let name = Self.entryName(bookKey: bookKey, pageID: pageID)
        // 一度メモリ上でPNGにしてから、窓口の `write`(原子的)で書き出す。
        // CGImageDestinationCreateWithURLは対象のファイルへ直接書き込むため、読み書きを
        // actorの外へ出した今は、書き込み途中のファイルを他のタスクが読んでしまいうる。
        // .atomicは一時ファイルへ書いてからリネームするので、読み手は常に「以前の内容」か
        // 「完成した内容」のどちらかしか見ない。
        guard let data = ImageDecoder.pngData(from: image) else { return }
        // 書き込みは FileSystem の上で(段 10 ―― 以前は協調スレッドプールの上で書いていた)。
        let written = await FileSystem.run(urgency: .soon) { access in (try? folder.write(data, as: name, recording: recording, using: access)) != nil }
        guard written else { return }
        await trimIfNeeded(afterWriting: data.count)
    }
}

nonisolated extension ThumbnailDiskCache.BookKey {
    /// 本体の更新日時・サイズを実際に読み取ってキーを組み立てる。ファイル1つに対する
    /// 属性の問い合わせ1回だけなので、本を開く時点で1度呼ぶぶんには軽い。
    init(
        sourceURL: URL, bookID: String, contrastCorrectionEnabled: Bool, maxPixelSize: CGFloat,
        containsPDFPages: Bool = false, access: borrowing FileAccess
    ) {
        let values = try? access.info(sourceURL, followingLinks: false, [.dates, .fileSize]).get()
        self.init(bookID: bookID, modificationDate: values?.modified,
                  fileSize: values?.fileSize.map(Int64.init),
                  contrastCorrectionEnabled: contrastCorrectionEnabled, maxPixelSize: maxPixelSize,
                  containsPDFPages: containsPDFPages)
    }
}
