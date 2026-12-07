import Foundation
import CryptoKit

/// 1冊分の「ページ一覧」(並び順・ファイル名)を、アプリのキャッシュディレクトリへ
/// 永続化しておくための保管庫。
///
/// なぜ必要か: 「ブックマーク・レイアウトの編集」ウインドウの右ペインは、左ペインで本を
/// 選び直すたびにBookLoader.load(from:)の完了を待ってから描画を始めていた。この読み込みは
/// 書庫の全走査(入れ子書庫があれば展開まで)を伴うため、本を行き来するだけで毎回そのぶん
/// 待たされる。本体が未接続の外付け/ネットワークボリューム上にあるとなおさら顕著になる。
///
/// 右ペインの行が必要とするのはページの並び順とファイル名だけで、レイアウト状態や
/// ブックマークはDB(SwiftData)から即座に引ける。そこでページ一覧をここへ覚えておき、
/// 2回目以降は本体の読み込みを待たずに行を描画し、サムネイルだけを後追いで埋める。
///
/// ThumbnailDiskCacheと違い、キーはbookIDだけにしてある。本体の更新日時・サイズをキーに
/// 含めてしまうと、キャッシュを引くために先に本体のURLを解決してファイル属性を読む必要があり
/// (=まさに避けたい待ち時間)、本末転倒になるため。
///
/// actorそのものは(このプロジェクトの既定のMainActor隔離とは無関係に)固有の隔離を持つため、
/// `nonisolated`の指定は不要かつ書けない(ThumbnailDiskCacheと同じ)。
actor BookPageListCache {
    static let shared = BookPageListCache()

    /// 1冊分のキャッシュ。
    ///
    /// 本体が差し替えられていないかは、更新日時などの指紋ではなく、読み込み完了後に
    /// ページ一覧そのものを突き合わせて判断する(指紋より確実で、かつファイル属性を
    /// 読むための待ち時間も要らない)。
    struct Entry: Codable, Sendable {
        let pages: [Page]

        // MARK: - 構造キャッシュ(本そのものを組み立て直すための情報)
        //
        // ■ なぜ同じキャッシュに相乗りさせるのか
        // 入れ子の書庫を含む本は、ページを数え上げるだけでも中の書庫を1つずつ取り出す必要が
        // あり(zipの中央ディレクトリはファイル末尾にあり、rar/7zも索引を読むには本体が要る)、
        // 開くたびに本1冊ぶんの伸長を払っていた。2回目以降はその走査ごと飛ばしたい。
        //
        // 新しいキャッシュを別に作らないのは、**シークレットウインドウで書かないためのガードを
        // 1箇所に保つため**(AppState.isPrivateWindowのコメントに列挙されている「書かないもの」に、
        // 保管庫が2つ並ぶ状態にしたくない)。書き込みの入口はBookLoader.load(from:cachesPageList:)
        // ただ1つのままになる。
        //
        // すべてオプショナルにしてあるので、この仕組みを入れる前に保存されたJSONもそのまま
        // 復号でき(欠けている項目はnilになる)、移行処理は要らない。復元に必要な項目が1つでも
        // 欠けていれば、単に従来どおりの完全な読み込みに落ちる。
        //
        /// このJSONを書いた時点の構造キャッシュの版。組み立て方を変えたら上げること
        /// (古い版は復元に使わず、フルの読み込みに落ちる)。
        var schemaVersion: Int?
        /// 本そのもののパス(ArchiveLocator.rootURL)。各ページのidを組み立て直すのに使う。
        var rootPath: String?
        /// 保存した時点の本体の指紋。合わなければ中身が差し替わったとみなして使わない。
        var fingerprint: Fingerprint?
        /// この本が入れ子の書庫を含んでいたか。**含んでいた本にだけ**高速経路を使う ――
        /// 平なcbzは元々列挙が一瞬で終わるので、キャッシュの整合性に賭ける理由が無い。
        var hasNestedArchives: Bool?

        /// 各ページの画像の寸法(ピクセル)。キーはsortKey、値は[幅, 高さ]。
        ///
        /// ■ なぜここに持つのか(監査 2026-09-04)
        /// 本を開くたびに全ページの横長判定(ViewerViewModel.warmUpWideImageCacheForEntireBook)が
        /// 走り、書庫の本ではそのために全ページの先頭を読んでいた。ソリッド7zではこれが本1冊ぶんの
        /// 伸長になるうえ、下調べの後に表示用のデコーダが本の末尾に居座り、以後のページ読みが
        /// すべて「後方読み=ブロック先頭からのやり直し」になっていた。寸法は本体が変わらない限り
        /// 不変なので、一度分かったら覚えておき、2回目以降は書庫に触らない。
        ///
        /// 書き手は2つある(BookLoaderの読み込み後のstoreと、PageLoader.persistPageSizesIfNeeded)。
        /// storeは読み込みでは寸法が分からないので、同じ本体(指紋一致)なら前回の寸法を引き継ぐ。
        /// 対象は本体が書庫ファイル1つの本だけ(フォルダの本は画像ファイルを直接開けるので
        /// 要らず、フォルダの更新日時は指紋として信用できない)。
        var pageSizes: [String: [Int]]?
        /// `pageSizes` を書いた時点の寸法の測り方の版(`Entry.currentPageSizesVersion`)。違えば読まない・引き継がない。
        var pageSizesVersion: Int?

        /// ページ寸法の測り方の版。測り方を変えたら上げる(古い寸法は捨てて測り直す)。
        /// - nil(1): ヘッダーの幅・高さそのまま
        /// - 2: EXIF の向きの指定 5〜8 で幅と高さを入れ替える(ImageDecoder.HeaderInfo、2026-11-23)
        static let currentPageSizesVersion = 2

        /// 本のファイルに**取り込むものが無かった**ことの記録(2026-09-25 の監査)。同じ本体(指紋一致)の間だけ使う。
        ///
        /// ComicInfo.xml・EPUB の目次・PDF のアウトライン・EPUB/PDF の書誌情報の取り込み(ViewerViewModel)は「初めて開いたとき
        /// 1 度だけ」だが、ファイルに何も無かったときは取り込んだ印が付かないので、開くたびに探し直していた(PDF は 2〜3 回
        /// 開き直して解析、EPUB は全ページの XHTML を読み直し、フォルダの本は中の一覧を取り直す)。無かったことだけを覚え、
        /// 本体が変われば(指紋が変われば)また探す。**あったものは覚えない**(取り込みそのものは今までどおり DB の印で 1 度だけ)。
        var sourceProbe: SourceProbe?

        struct SourceProbe: Codable, Sendable, Equatable {
            /// ComicInfo.xml が無い(書庫の本・フォルダの本)。
            var comicInfoIsAbsent: Bool?
            /// ComicInfo.xml はあるが、書誌情報・読み方向・ブックマークのそれぞれを持っていない。
            var comicInfoLacksMetadata: Bool?
            var comicInfoLacksReadingDirection: Bool?
            var comicInfoLacksBookmarks: Bool?
            /// EPUB の目次・PDF のアウトラインが空。
            var tableOfContentsIsEmpty: Bool?
            /// EPUB / PDF の書誌情報が空。
            var sourceMetadataIsEmpty: Bool?

            /// `other` の分かっている項目で上書きする。
            mutating func merge(_ other: SourceProbe) {
                if let value = other.comicInfoIsAbsent { comicInfoIsAbsent = value }
                if let value = other.comicInfoLacksMetadata { comicInfoLacksMetadata = value }
                if let value = other.comicInfoLacksReadingDirection { comicInfoLacksReadingDirection = value }
                if let value = other.comicInfoLacksBookmarks { comicInfoLacksBookmarks = value }
                if let value = other.tableOfContentsIsEmpty { tableOfContentsIsEmpty = value }
                if let value = other.sourceMetadataIsEmpty { sourceMetadataIsEmpty = value }
            }
        }

        /// 現在の版。
        /// 2: ページの並びを**正準順**(compareCanonicalPageOrder。Finderと同じ照合)で持つように
        ///    変更。版1は`.numeric`順で保存されているため、正準順として使うと並びが狂う。
        ///    捨てて読み直すこと。
        ///    なお、環境設定「並び順をFinderに揃える」(2026-09-13に撤去)の値はここには
        ///    入らなかった。あの設定は表示直前にEffectivePageOrderが適用するもので、保存物には
        ///    影響しなかった(PageOrder.swift冒頭の「並び順の全体設計」参照)。
        /// 3: 書庫の中のリソースフォーク(`__MACOSX/._*.jpg`)をページとして数えるのを
        ///    やめた(isAppleDoubleEntry参照)。版2のJSONにはそのページが残っているため、
        ///    構造キャッシュから本を組み立て直すと、除外したはずのページが復活する。
        /// 4: 書庫の中の隠しファイル・隠しフォルダ(`.hidden/001.jpg`、`.001.jpg`)を
        ///    ページとして数えるのをやめた(isHiddenArchiveEntry参照)。版3までのJSONには
        ///    そのページが残っているため、版3と同じ理由で捨てて読み直すこと。
        /// 5: zip のエントリ名に Info-ZIP Unicode Path 拡張欄(0x7075)を使うようにした(CentralDirectoryZipReader の
        ///    「違い」の 3 つ目、2026-11-13)。版4までの JSON には推定で化けた名前の entryPath が残りうるため、構造キャッシュから
        ///    組み立て直すと、今の reader の一覧に無い名前でページを引いて読めなくなる。捨てて読み直すこと。
        static let currentSchemaVersion = 5

        /// 本体が差し替わっていないかを見るための軽い指紋(ContentFingerprintと同じ考え方で、
        /// フルハッシュは取らない)。ページ数は`pages.count`が持っているので含めない。
        struct Fingerprint: Codable, Sendable, Equatable {
            var modificationDate: Date?
            var fileSize: Int64?

            /// 実ファイルから今の指紋を読む。属性が1つも取れなければnil(=照合しない)。
            ///
            /// **URL.resourceValues(forKeys:)を使ってはいけない。** あちらは一度読んだ値を
            /// そのURLインスタンスに**キャッシュする**ため、同じURLを持ち回っている経路では
            /// ファイルが差し替わっても古い更新日時が返り続ける。実際、この照合を
            /// resourceValuesで書いたところ、ファイルの更新日時を変えた直後でも
            /// 「変わっていない」と判定してキャッシュを使ってしまった(検証で確認)。
            /// FileManager.attributesOfItemは毎回ファイルシステムに問い合わせる。
            static func current(for url: URL) -> Fingerprint? {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                    return nil
                }
                let modificationDate = attributes[.modificationDate] as? Date
                let fileSize = (attributes[.size] as? NSNumber)?.int64Value
                guard modificationDate != nil || fileSize != nil else { return nil }
                return Fingerprint(modificationDate: modificationDate, fileSize: fileSize)
            }
        }

        struct Page: Codable, Sendable, Equatable {
            /// PageRef.sortKey。行の安定した識別子であり、レイアウト設定(PageLayoutOverride)や
            /// 並べ替え(BookLayoutSettings.pageOrderOverride)のキーでもある。
            let sortKey: String
            /// PageRef.displayName。一覧のファイル名列に出す。
            let displayName: String
            /// この画像が入っているフォルダ/書庫の、本の直下からの相対パス
            /// (PageLocation.folderPath)。ファイル名と一緒に表示して、書庫の中のフォルダ・
            /// 入れ子の書庫のどこにある画像なのかが分かるようにするためのもの。
            /// 本の直下にある画像ではnil。この項目を入れる前に保存されたJSONでもnilになり、
            /// その場合は従来どおりファイル名だけの表示に戻るだけ(本体を読み込み終えた
            /// 時点で行が組み立て直され、そこで埋まる)。
            var folderPath: String?

            // 以下は構造キャッシュ用(上のMARK参照)。
            //
            /// PageRef.idのうち、`Entry.rootPath`より後ろの部分。
            /// **idそのものを持たない**のは、ページごとに本のフルパスを繰り返すと
            /// 1冊ぶんのJSONが倍以上に膨らむため。
            var idSuffix: String?
            /// この画像が入っている書庫の、rootPathからの道順(ArchiveLocator.nestedPath)。
            /// 本そのものの書庫に直接入っている画像なら空配列。
            var nestedPath: [String]?
            /// その書庫の中でのエントリパス(PageSource.archiveのentryPath)。
            var entryPath: String?
            /// EPUBが指定していた見開き内の配置(PageRef.epubSpreadPosition)。
            /// 高速経路はEPUBを対象にしないので実際には常にnilだが、
            /// PageRefを完全に組み立て直せる形にしておくために持たせてある。
            var spreadPosition: PageSpreadPosition?
        }
    }

    /// キャッシュ全体の上限。1冊あたり500ページで24KB程度(ページ寸法込みで36KB程度)のため、
    /// 50MBで1400〜2000冊分に相当する。リソースモニタと環境設定「キャッシュ」が分母として表示する。
    nonisolated static let maxTotalBytes: Int = 50 * 1024 * 1024

    /// 保存先(~/Library/Caches/<bundle id>/BookPageLists)。作成に失敗した場合はnilになり、
    /// このキャッシュは「常にミスする」だけの無害な存在になる。
    ///
    /// `nonisolated let`にしてあるのは、読み書きの本体(JSONの変換とファイルI/O)をこのactorの
    /// **外**で実行するため。actor上で実行すると、1冊分の書き込みや容量点検のあいだ、他の本の
    /// ページ一覧の読み出しがすべて待たされる。読み出しは「ブックマーク・レイアウトの編集」
    /// ウインドウで本を選び直したときの表示速度に直結するため、待たせたくない
    /// (ThumbnailDiskCacheのdirectoryと同じ理由・同じ形)。
    private nonisolated let directory: URL?
    /// 保存先(容量の走査用。StorageUsageScanner参照)。作れなかった場合はnil。
    nonisolated var directoryURL: URL? { directory }
    /// 起動後に容量の刈り込みを行ったか。実際にactorの隔離が要るのはこれと下の帳簿だけなので、ここだけをactor上に残す。
    private var hasTrimmed = false
    /// 前回の点検から書き足した量。上限の 1 割を超えたらもう一度点検する(2026-10-25 のリークの点検。以前は起動後の最初の
    /// 書き込みで 1 回だけで、長く起動したままだと上限の 50MB を超えて溜まり、次の起動まで刈られなかった ――
    /// ThumbnailDiskCache は書いた量ごとに点検している)。
    private var bytesWrittenSinceTrim = 0

    private init() {
        directory = Self.makeDefaultDirectory()
    }

    /// 保存先を指定して作る。**テストのための口**で、通常は`shared`だけを使う ――
    /// テストが実物のキャッシュ(利用者のサムネイル/ページ一覧)へ書き込まないようにするため。
    init(directory: URL?) {
        self.directory = directory
    }

    /// 既定の置き場所(作らずに場所だけ)。すべてのデータの削除の一覧(`QooViewerApp.fullResetDirectories`)も読む。
    nonisolated static func defaultDirectoryURL() -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let bundleID = Bundle.main.bundleIdentifier ?? "qooViewer"
        return base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("BookPageLists", isDirectory: true)
    }

    private static func makeDefaultDirectory() -> URL? {
        guard let url = defaultDirectoryURL() else { return nil }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        } catch {
            return nil
        }
    }

    /// bookIDはファイルのパスなので、そのままではファイル名にできない。ハッシュ化して使う。
    /// ファイルの置き場所を求めるだけの純粋な計算(ディスクには触れない)。
    private nonisolated func fileURL(forBookID bookID: String) -> URL? {
        guard let directory else { return nil }
        let digest = SHA256.hash(data: Data(bookID.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    /// `nonisolated`: ファイルの読み出しとJSONの復元をactorの上で行わないため
    /// (directoryのコメント参照)。`async`のまま残してあるのは、呼び出し側の`await`を
    /// そのまま有効にしておくためと、将来actorの状態が要るようになったときに
    /// 呼び出し側を変えずに済むため。
    ///
    /// **`@concurrent`が要る**(監査で指摘 2026-09-09)。このプロジェクトはApproachable
    /// Concurrency(`NonisolatedNonsendingByDefault`)が有効で、`nonisolated async`関数は
    /// **呼び出し側のアクタを引き継いで**走る。`nonisolated`だけでは「actorの外」にはならず、
    /// PageLoader(actor)から呼べばそのactorの上で、画面やViewModel(MainActor)から呼べばメインスレッドで
    /// ファイルI/Oが走っていた。`@concurrent`を付けて初めてグローバルエグゼキュータへ移る。
    /// この型の他の`nonisolated async`も同じ理由で付けてある。
    @concurrent nonisolated func pageList(forBookID bookID: String) async -> Entry? {
        guard let url = fileURL(forBookID: bookID),
              let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data)
        else { return nil }
        return entry
    }

    /// `nonisolated`の理由はpageList(forBookID:)と同じ。
    ///
    /// 書き込みは`.atomic`(一時ファイルへ書いてからリネーム)で行う。読み書きをactorの外へ
    /// 出した以上、書き込み途中のファイルを他のタスクが読みうるため、読み手が常に
    /// 「以前の内容」か「完成した内容」のどちらかしか見ないようにしておく必要がある。
    @concurrent nonisolated func store(_ entry: Entry, forBookID bookID: String) async {
        guard let url = fileURL(forBookID: bookID) else { return }
        var entry = entry
        let previousData = try? Data(contentsOf: url)
        // 本を開くたびに書き直すが、ページ寸法は読み込みでは分からない(Entry.pageSizesの
        // コメント参照)。同じ本体なら前回のぶんを引き継ぐ。
        if entry.fingerprint != nil, entry.pageSizes == nil || entry.sourceProbe == nil, let previousData,
           let previous = try? JSONDecoder().decode(Entry.self, from: previousData),
           previous.fingerprint == entry.fingerprint {
            if entry.pageSizes == nil, previous.pageSizesVersion == Entry.currentPageSizesVersion {
                entry.pageSizes = previous.pageSizes
                entry.pageSizesVersion = previous.pageSizesVersion
            }
            // 取り込むものが無かった記録も同じ本体のあいだ引き継ぐ(Entry.sourceProbe)。
            if entry.sourceProbe == nil { entry.sourceProbe = previous.sourceProbe }
        }
        guard let data = try? Self.encode(entry) else { return }
        // 中身が前と同じなら書き直さない(2026-09-25 の監査。本を開くたび・隣の本へ移るたびに、同じ中身の数十 KB を
        // 書き直していた)。刈り込み(trimIfNeeded)は更新日時で古いものから捨てるので、触った印だけ付ける(古いときだけ ――
        // DiskCacheAccessStamp)。
        var written = 0
        if data == previousData {
            DiskCacheAccessStamp.touchIfStale(url.path)
        } else {
            try? data.write(to: url, options: .atomic)
            written = data.count
        }

        // 起動後の最初の書き込みと、その後は一定量書き足すたびに容量を点検する(ThumbnailDiskCacheと同じ考え方)。
        // 1冊あたり数十KB程度と小さいが、二度と開かない本のぶんが際限なく積もらないようにしておく。
        // 判定はhasTrimmedと帳簿の読み書きを伴うのでactor上で行い、実際の走査はその外で行う(走査中に他のページ一覧の
        // 読み出しを待たせないため)。
        guard await claimTrim(afterWriting: written), let directory else { return }
        Self.trimIfNeeded(in: directory)
    }

    /// 保存済みのページ寸法(Entry.pageSizes)。本体の指紋が一致するときだけ返す。
    @concurrent nonisolated func pageSizes(
        forBookID bookID: String, fingerprint: Entry.Fingerprint
    ) async -> [String: [Int]]? {
        guard let entry = await pageList(forBookID: bookID), entry.fingerprint == fingerprint,
              entry.pageSizesVersion == Entry.currentPageSizesVersion
        else { return nil }
        return entry.pageSizes
    }

    /// ページ寸法だけを書き足す(PageLoader.persistPageSizesIfNeeded参照)。本体の指紋が
    /// 一致するEntryが既にあるときだけ書く(Entryそのものは本の読み込みが作る)。
    /// `nonisolated`の理由はstore(_:forBookID:)と同じ。storeと同時に走ると片方の書き込みが
    /// 負けることはありうるが、寸法は次に開いたときの下調べで埋め直されるので実害は無い。
    @concurrent nonisolated func storePageSizes(
        _ sizes: [String: [Int]], forBookID bookID: String, fingerprint: Entry.Fingerprint
    ) async {
        guard !sizes.isEmpty,
              let url = fileURL(forBookID: bookID),
              let data = try? Data(contentsOf: url),
              var entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.fingerprint == fingerprint
        else { return }
        // 測り方の版が違う古い寸法は混ぜない(捨てて、今の測り方の寸法だけにする)。
        let isCurrent = entry.pageSizesVersion == Entry.currentPageSizesVersion
        var merged = isCurrent ? entry.pageSizes ?? [:] : [:]
        for (key, value) in sizes { merged[key] = value }
        guard !isCurrent || merged != entry.pageSizes else { return }
        entry.pageSizes = merged
        entry.pageSizesVersion = Entry.currentPageSizesVersion
        guard let encoded = try? Self.encode(entry) else { return }
        try? encoded.write(to: url, options: .atomic)
    }

    /// 書き出す形。**鍵を並べて**書く(`pageSizes` は辞書なので、並べないと書くたびに順が変わり、中身が同じでもバイト列が
    /// 違って「同じなら書かない」(store)が効かない)。
    private nonisolated static func encode(_ entry: Entry) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(entry)
    }

    /// 本のファイルに取り込むものが無かった記録(Entry.sourceProbe)。本体の今の指紋が保存時と一致するときだけ返す
    /// (指紋はここで読む ―― 呼び出し側のメインアクターでファイルに触らない)。
    ///
    /// 指紋(本のファイルの stat)は `FileIO` で読む(2026-10-25 のハング・クラッシュの監査 #11)。本はネットワーク上にありうるので、
    /// 協調スレッドの上で直に読むと、応答しない共有で取り込みの経路(ViewerViewModel から 4 か所)ぶんのスレッドが塞がった。
    @concurrent nonisolated func sourceProbe(forBookID bookID: String, sourceURL: URL) async -> Entry.SourceProbe? {
        guard let fingerprint = await FileIO.perform(qos: .utility, { Entry.Fingerprint.current(for: sourceURL) }),
              let entry = await pageList(forBookID: bookID), entry.fingerprint == fingerprint
        else { return nil }
        return entry.sourceProbe
    }

    /// 取り込むものが無かったことを書き足す(分かっている項目だけ上書き)。本体の今の指紋が保存時と一致する Entry があるときだけ
    /// 書く(Entry そのものは本の読み込みが作る。storePageSizes と同じ)。
    @concurrent nonisolated func storeSourceProbe(_ probe: Entry.SourceProbe, forBookID bookID: String, sourceURL: URL) async {
        // 指紋は FileIO で(sourceProbe と同じ理由)。
        guard let fingerprint = await FileIO.perform(qos: .utility, { Entry.Fingerprint.current(for: sourceURL) }),
              let url = fileURL(forBookID: bookID),
              let data = try? Data(contentsOf: url),
              var entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.fingerprint == fingerprint
        else { return }
        var merged = entry.sourceProbe ?? Entry.SourceProbe()
        merged.merge(probe)
        guard merged != entry.sourceProbe else { return }
        entry.sourceProbe = merged
        guard let encoded = try? Self.encode(entry) else { return }
        try? encoded.write(to: url, options: .atomic)
    }

    /// 起動後まだ容量点検を行っていないか、前回から上限の 1 割を書き足していれば、行う権利を1つだけ取得する。
    private func claimTrim(afterWriting bytes: Int) -> Bool {
        bytesWrittenSinceTrim += bytes
        guard !hasTrimmed || bytesWrittenSinceTrim >= Self.maxTotalBytes / 10 else { return false }
        hasTrimmed = true
        bytesWrittenSinceTrim = 0
        return true
    }

    /// 上限を超えていたら、最終アクセスが古いものから削除する。
    /// `nonisolated static`: ディレクトリ全走査をactorの上で行わないため。
    private nonisolated static func trimIfNeeded(in directory: URL) {
        // 大きさはディスクの上で確保されている量で数える(DiskFootprint)。
        let keys: [URLResourceKey] = Array(DiskFootprint.resourceKeys) + [.contentModificationDateKey, .isRegularFileKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys
        ) else { return }

        var files: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for url in contents {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true
            else { continue }
            let size = DiskFootprint.bytes(values)
            files.append((url, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > Self.maxTotalBytes else { return }

        // 上限の8割まで落とす(削除のたびにすぐ上限へ戻らないようにするため)。
        let target = Self.maxTotalBytes * 8 / 10
        for file in files.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    /// いまディスク上で占めている合計バイト数(環境設定「キャッシュ」の表示用)。
    /// `nonisolated`: ディレクトリの走査をactorの上で行わないため(directoryのコメント参照)。
    /// `@concurrent`が無いと、環境設定の画面から呼んだときにメインスレッドで走査になる
    /// (pageList(forBookID:)のコメント参照)。
    @concurrent nonisolated func totalBytes() async -> Int {
        guard let directory,
              let contents = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(DiskFootprint.resourceKeys) + [.isRegularFileKey]
              )
        else { return 0 }
        return contents.reduce(0) { total, url in
            guard let values = try? url.resourceValues(forKeys: DiskFootprint.resourceKeys.union([.isRegularFileKey])),
                  values.isRegularFile == true
            else { return total }
            return total + DiskFootprint.bytes(values)
        }
    }

    /// 1 冊ぶんを捨てる(本ごとの保存データの削除。中身は本のパスとページ名なので、保存データを消したのに残すと消え残りになる。
    /// 2026-09-22 の監査)。
    @concurrent nonisolated func remove(forBookIDs bookIDs: [String]) async {
        for bookID in bookIDs {
            guard let url = fileURL(forBookID: bookID) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// キャッシュを丸ごと捨てる(環境設定「リセット」タブの一括削除、および「キャッシュ」タブの
    /// 「ページ一覧のキャッシュを今すぐ削除」から呼ばれる)。
    func removeAll() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        hasTrimmed = false
        bytesWrittenSinceTrim = 0
    }
}
