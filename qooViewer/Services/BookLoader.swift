import Foundation
import CoreGraphics
import StackNestViewerKit

/// 指定された1つのフォルダ、またはアーカイブファイルから、1冊の本(MangaBook)を読み込む。
///
/// フォルダの再帰スキャンやアーカイブの展開はファイルの数によっては時間がかかることがある。
/// 以前はAppState(MainActor)から同期的に直接呼んでいたため、その間メインスレッドが
/// 完全にブロックされ、操作不能な状態(レインボーカーソル)になってしまっていた。
/// そのため実際の読み込み処理はメインスレッド外(FileSystem の上。2026-10-06 までは Task.detached)に逃がし、`load`自体は
/// async化して呼び出し側(AppState)がawaitで待てるようにしている。
/// nonisolated: Xcode 26既定のMainActor自動分離の対象外にして、どのコンテキストからでも
/// 呼べるようにしている(詳細はArchiveReading.swift冒頭のコメント参照)。
nonisolated enum BookLoader {
    /// - Parameter cachesPageList: falseならページ一覧のディスクキャッシュ(BookPageListCache)へ
    ///   書き戻さない。シークレットウインドウ(AppState.isPrivateWindow)で開く本に使う。
    /// - Parameter nestedArchiveMemoryLimitBytes: 入れ子の書庫を列挙するあいだ、メモリ上に
    ///   載せてよい合計バイト数(環境設定「キャッシュ」の値。NestedArchiveResolver.Limits参照)。
    /// - Parameter onProgress: 読み込みの進み具合。**メインアクター外から呼ばれる**ため、
    ///   UIへ反映するなら呼び出し側でホップすること。読み込みは外付け/ネットワークボリューム上の
    ///   本では長く待つため、ここで自分を強参照で捕まえないよう注意する(BookOpening.open参照)。
    /// - Parameter caches: ページ一覧のキャッシュの置き場所(BookDiskCaches 参照。テストは一時フォルダのものを渡す)。
    ///   `cachesPageList` が false ならどれを渡しても触らない。
    /// - Parameter onPageListStored: ページ一覧をキャッシュへ書き終えたとき(書かなかったときは呼ばない)。書き込みは
    ///   待たずに裏で行うので、書けたことを確かめたいテストが使う。
    static func load(
        from url: URL,
        cachesPageList: Bool = true,
        caches: BookDiskCaches = .shared,
        nestedArchiveMemoryLimitBytes: Int = AppPreferences.defaultNestedArchiveMemoryLimitBytes,
        onProgress: (@Sendable (BookLoadProgress) -> Void)? = nil,
        onPageListStored: (@Sendable () -> Void)? = nil
    ) async throws -> MangaBook {
        // シークレットフォルダの本(SecretFolderStore)は、どの経路から読んでもページ一覧のキャッシュを読み書きしない
        // (本のパスとページ名が残る。保存データの書き出し・取り込み・表紙の抽出など、呼び出し元ごとに足すと漏れるのでここで)。
        // 判定は書き込みの可否と同じ `Recording.of` で(要求 Q38。呼び出し元はシークレットフォルダを確かめない)。
        let pageListRecording = Recording.of(bookID: url.path, leavesNoRecord: !cachesPageList)
        let cachesPageList = pageListRecording == .kept
        // StackNest の本の参照ファイル。構造キャッシュの復元と書き戻しより前に分ける: ページ一覧の正は StackNest の
        // manifest で、参照ファイルは開くたびに書き直される(鍵・期限)ので、ページ一覧のキャッシュは読みも書きもしない。
        // 実ファイルだけ(同じ名前のフォルダは、従来どおりフォルダの本)。無いパスは参照ファイルとして進み、読み込みが notFound を返す。
        // 実ファイルかどうかの確かめ(stat)は FileSystem の上で行う: この関数は呼び出し側の actor(MainActor のことがある)で走るので、
        // 応答しないボリュームの上の参照ファイルで stat が長く待つと、メインが塞がる。
        if isHandoffFile(url.lastPathComponent), !url.hasDirectoryPath,
           await FileSystem.run({ access in
               // ブロックしうる(stat)ので `FileSystem` の上で呼ぶこと。
               let probe: (@Sendable (URL) -> Void)? = routingProbeLock.withLock {
                   guard !routingProbes.isEmpty else { return nil }
                   let key = PlaceKey(url)
                   return routingProbes.first { key.isAtOrUnder($0.key) }?.value
               }
               probe?(url)
               return access.kind(of: url, followingLinks: true) != .folder
           })
        {
            // StackNest の参照ファイルの本を開く。manifest を問い合わせ、そのページ数ぶんの仮の名前でページを作る(ページはまだ取らない)。
            // 通信は `FileSystem` で待つ ―― `Task.detached` は協調スレッドで、応答しない StackNest がスレッドを塞ぐ(FileSystem の型コメント)。
            // 期限切れ・つないでよい宛先でないときは、通信せずに投げる(StackNestViewerKit)。
            let book = try await FileSystem.run { access in
                guard access.exists(url, followingLinks: true) else { throw BookLoaderError.notFound }
                let started = ContinuousClock.now
                do {
                    // 本の開く位置・題名は、**いま読んだ参照ファイル**から取る(2026-10-25)。reader の `reference` はセッションが持つ参照で、
                    // 同じ参照ファイルのセッションがまだ生きていて接続先・鍵・版が同じなら使い回される(StackNestSessions.book(for:at:))ので、
                    // 開く位置・題名だけを書き直した参照ファイルでは古い値になる。今の StackNest は渡すたびに新しい鍵を出すので本番では
                    // 起きないが、試験が同じ鍵で書き直し、閉じたビューアの解放が遅れた CI で古い開始ページから開いた(v1.85 のリリースの CI)。
                    let reference = try StackNestBookReference.loadThroughFileSystem(url)
                    let reader = try StackNestReferenceReader(reference: reference, at: url)
                    // manifest がページ数と読み方向の正(参照ファイルの値は開いた時点のもの)。開くたびに問い合わせる: 覚えた manifest を
                    // 使うと要求が出ず、StackNest が「読み込まれた」と知る合図にならない。
                    let manifest = try reader.manifest(refresh: true)
                    // ページの名前は StackNest が返した本の中の名前(書庫の中のパス・フォルダの本のファイル名。2026-12-21)、返さない本(PDF・画像の
                    // EPUB・古い StackNest、崩れた一覧)は番号の仮の名前。名前は信頼できない文字列で、ページの鍵と表示だけに使い、ファイルの
                    // パスにしない(部品の約束)。StackNest の番号は名前から引く(StackNestSessions.Book.pageNumber(ofEntry:))。
                    let names = manifest.pageNames ?? StackNestPageNaming.entryNames(pageCount: manifest.pageCount)
                    guard !names.isEmpty else { throw BookLoaderError.noPages }
                    let locator = ArchiveLocator(rootURL: url)
                    // id・sortKey の組み立ては書庫の本(collectPages の最上位)と同じ式。sortKey はブックマーク・レイアウト・読書位置の鍵。
                    let pages = names.map { name in
                        PageRef(id: "\(url.path)#\(name)", sortKey: name, source: .archive(locator: locator, entryPath: name))
                    }
                    let title = reference.title
                    return MangaBook(
                        // 記録の鍵: StackNest が本の同一性を付けたら `stacknest:<同一性>`(改題・移動・再起動・中継を通して同じ。値の形は部品が
                        // 確かめている ―― 英数字と `-._~:` だけで `/` を含まないので、ファイルを指す鍵と重ならない)。付かない本(古い StackNest)は
                        // 参照ファイルのパスのまま、記録を残さない(MangaBook.hasRecordKey)。
                        id: manifest.bookIdentity.map { "stacknest:\($0)" } ?? url.path,
                        title: title.isEmpty ? url.deletingPathExtension().lastPathComponent : title,
                        sourceURL: url,
                        pages: pages,
                        // 並びは StackNest の番号順のまま(名前順に並べ直さない。本の中の名前になると、名前順は StackNest の順とずれうる)。
                        pageOrderSource: .document,
                        // StackNest の読み方向。初めて開いたときに取り込み、以後は qooViewer で切り替えた向きを覚える(記録を残す本。EPUB・PDF と
                        // 同じ ―― ViewerViewModel の importSourceLayoutIfNeeded)。記録を残さない本は DB へは取り込まず、開くたびにこの向きで始める
                        // (ViewerViewModel の unimportedSourceHint)。
                        sourceLayoutHint: layoutHint(forStackNestDirection: manifest.direction ?? reference.direction),
                        stackNestReference: reference,
                        stackNestPageNames: manifest.pageNames
                    )
                } catch let error as StackNestViewerError {
                    // アラートは errorDescription を出す。部品のエラーのままだと qooViewer の表示言語にならない(StackNestOpenError)。
                    // つながらないときはすぐ(拒否)に返り、応答しないときは部品の待ちの上限まで待ってから同じ `.cannotConnect` で返る。
                    // 長く待った失敗は「応答しない」として伝える(StackNestOpenError.notResponding)。
                    let waited = ContinuousClock.now - started
                    throw StackNestOpenError(error: error, notResponding: error.code == .cannotConnect && waited >= stackNestNotRespondingAfter)
                }
            }
            // 中止が間に合わなかった場合も本を返さない(load(from:) と同じ)。
            try Task.checkCancellation()
            return book
        }
        // 入れ子の書庫を含む本は、ページを数え上げるだけでも中の書庫を1つずつ取り出す必要が
        // ある。2回目以降はその走査ごと飛ばす(BookPageListCache.Entryの構造キャッシュの
        // コメント参照)。シークレットウインドウでは書かないだけでなく**読みもしない** ――
        // 通常ウインドウで作られたキャッシュを読むと痕跡こそ残らないが、同じ本でも開き方に
        // よって挙動が変わることになるため、安全側に倒して常にフルの読み込みにする。
        if cachesPageList, let restored = await restoredFromStructureCache(url: url, cache: caches.pageLists) {
            return restored
        }

        let limits = NestedArchiveResolver.Limits.standard(inMemoryBytes: nestedArchiveMemoryLimitBytes)
        // 走査はブロッキングする I/O なので FileSystem の上で(CLAUDE.md「Blocking file I/O goes through FileSystem」。2026-10-06 の応答性の点検
        // R7 ―― 以前は `Task.detached` で、応答しない共有の本を開くと協調スレッドプールのスレッドを 1 本塞いだ。プールが尽きると
        // 無関係な Task まで止まり、読み込み中の札の時限(`Task.sleep`)も発火しなくなる)。呼び出し側の Task(BookOpening.openTask)の
        // 中止は FileSystem が中の `Cancellation` へ橋渡しし、走査は区切りごとに `checkLoadCancellation()` で見る(以前の `Task.detached` は
        // 中止を継承しないので、手で中へ伝えていた)。
        let book = try await FileSystem.run { access in
            var loadSync: MangaBook
            do {
                guard let info = try? access.info(url, followingLinks: true, [.kind]).get() else {
                    throw BookLoaderError.notFound
                }
                let context = LoadContext(
                    resolver: NestedArchiveResolver(limits: limits),
                    progress: LoadProgressReporter(callback: onProgress)
                )
                // 失敗しても中止されても、この読み込みが作った一時ファイルはここで消える。
                defer { context.resolver.purgeAll() }
                if info.kind == .folder {
                    // フォルダの場合は、直下だけでなくサブフォルダ(章分けなど)の画像も
                    // 再帰的にすべて集めて1冊のページ一覧にする。
                    //
                    // ユーザー要望: フォルダの中(サブフォルダを含むどの階層でも)に、画像ファイルだけでなく
                    // zip/cbz・rar/cbr・7z/cb7形式の書庫ファイルが直接置かれているケース(章ごとに書庫化されて
                    // いる、書庫の中に書庫が入っているなど)も、1冊の本として画像と同じページ一覧に統合して
                    // 開けるようにする。実際の統合処理はcollectPages(fromArchiveURL:...)に委譲する
                    // (書庫の中の書庫、そのまた中の書庫…という再帰にも対応する。maxNestedArchiveDepth参照)。
                    // loadの実処理。フォルダを再帰的に辿り、画像ファイルはそのままページ化し、
                    // 書庫ファイルが見つかった場合はcollectPages(at:...)でその中身も統合する。
                    // ここで見つかる書庫はディスク上に実在するファイルなので、そのままArchiveLocatorの
                    // ルートになる(取り出しは一切要らない)。
                    //
                    // ユーザー報告 2026-09-06: PDF/EPUBの入ったフォルダをドロップしても中身を認識しない
                    // (zip/rar/7zはまとめて1冊になるのに、という指摘)。PDFとEPUBも同じように統合する。
                    // 1ファイルの中に複数ページを持つ形式なので、書庫のように「中のエントリを名前順に
                    // 並べる」のではなく、そのファイル自身が決めた順(PDFはページ番号、EPUBはspine)を
                    // ゼロ埋めの連番にしたsortKeyで、そのファイルが置かれていた位置へそのまま差し込む
                    // (pdfPages/epubPages参照)。
                    var pages: [PageRef] = []
                    // パッケージ(.app・.rtfd など)の中へは降りない(2026-09-22 の監査。中の画像がページに混ざり、スマートライブラリや
                    // ファイルブラウザ ―― どちらもパッケージを 1 つのファイルとして扱う ―― と食い違った)。既定の ListOptions がそれ。
                    do {
                        try access.forEachItem(
                            in: url, ListOptions(descends: true), [.kind], childFailed: { context.tally.hasUnreadablePart = true }
                        ) { item in
                            guard item.info.kind != .folder else { return .continue }
                            // フォルダの中の 1 項目をページ一覧へ足す(画像はそのまま、書庫・PDF・EPUB はその中身)。
                            let fileURL = item.url
                            let name = item.name
                            if isImageFile(name) {
                                pages.append(PageRef(id: fileURL.path, sortKey: fileURL.path, source: .file(fileURL)))
                            } else if isArchiveFile(name) {
                                try checkLoadCancellation()
                                context.progress.didDiscoverArchive()
                                // 開けない・壊れている書庫は読み飛ばす(その書庫のページが無いだけで本は開く)。
                                // ただし**中止(CancellationError)だけは飲み込まずに投げ直す** ―― 以前は
                                // `try?`でまとめて握り潰していたため、入れ子の列挙の途中で中止しても、
                                // その書庫の残りを最後まで処理してから次のcheckCancellationで止まっていた
                                // (監査で指摘)。
                                let nestedPages: [PageRef]
                                do {
                                    nestedPages = try Self.collectPages(
                                        at: ArchiveLocator(rootURL: fileURL),
                                        archive: NestedArchiveResolver.openRootArchive(at: fileURL),
                                        idPrefix: fileURL.path,
                                        sortKeyPrefix: fileURL.path,
                                        context: context
                                    )
                                } catch is CancellationError {
                                    throw CancellationError()
                                } catch {
                                    context.tally.hasUnreadablePart = true
                                    nestedPages = []
                                }
                                pages.append(contentsOf: nestedPages)
                            } else if isPDFFile(name) {
                                try checkLoadCancellation()
                                // 開けないPDFは読み飛ばす(書庫と同じ扱い。そのぶんのページが無いだけ)。
                                let document = openPDFDocument(at: fileURL)
                                if document == nil { context.tally.hasUnreadablePart = true }
                                pages.append(contentsOf: pdfPages(
                                    of: document,
                                    container: .file(fileURL),
                                    idPrefix: fileURL.path,
                                    sortKeyPrefix: fileURL.path
                                ))
                            } else if isEpubFile(name) {
                                try checkLoadCancellation()
                                context.progress.didDiscoverArchive()
                                // EPUBはzipコンテナなので、ディスク上のファイルをそのまま開ける
                                // (フォルダの中の書庫と同じく取り出しは要らない)。固定レイアウトの
                                // 画像ベースでないEPUB(リフロー型の小説など)はページを1枚も返さず、
                                // 結果として一覧に現れないだけになる。
                                if let reader = try? makeArchiveReader(for: fileURL),
                                   let structure = try? EpubStructureResolver.resolve(reader: reader) {
                                    pages.append(contentsOf: epubPages(
                                        of: structure,
                                        locator: ArchiveLocator(rootURL: fileURL),
                                        idPrefix: fileURL.path,
                                        sortKeyPrefix: fileURL.path
                                    ))
                                } else {
                                    context.tally.hasUnreadablePart = true
                                }
                                context.progress.didFinishArchive(named: name)
                            }
                            return .continue
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // 根が読めない(以前の列挙器も何も返さなかった)。途中まで読めたページがあれば、それだけの欠けた本。
                        context.tally.hasUnreadablePart = true
                    }
                    guard !pages.isEmpty else { throw BookLoaderError.noPages }
                    // 保存物は常に正準順。並べ替え・除外の適用は表示直前にEffectivePageOrderが行う
                    // (PageOrder.swift冒頭の「並び順の全体設計」参照)。
                    loadSync = Self.book(at: url, pages: PageOrder.canonicallySorted(pages))
                } else {
                    if isPDFFile(url.lastPathComponent) {
                        // PDFファイルを1冊の本として読み込む。zip/7z/rarのような「中身を展開するアーカイブ」とは
                        // 違い、PDFは1ファイルの中に複数ページを直接持つ形式のため、専用の読み込み経路になる。
                        // ページ数の取得だけを行い(軽量)、実際に各ページを画像として描画する処理は
                        // PageLoader.decodedImageで、表示に必要になったタイミングで都度行う。
                        //
                        // 併せて、Document Catalogから読み方向/見開き強制のヒント(EPUBのpage-progression-direction/
                        // rendition:spreadに相当)を読み取り、sourceLayoutHintとして持たせる(詳細は
                        // PDFStructureResolver.resolveLayoutHintのコメント参照)。目次(アウトライン)の読み取りは
                        // ここでは行わない。EPUBの目次と同じく、ブックマークが1件も無い場合にのみ意味を持つ処理の
                        // ため、本を開くたびに毎回コストをかける必要が無く、ViewerViewModelが必要になったタイミングで
                        // 都度読み込む(ViewerViewModel.init参照)。
                        // 窓口の読み手で読む(ネットワークボリューム上なら読み込み層。openPDFDocument のコメント)。
                        guard let document = openPDFDocument(at: url) else { throw BookLoaderError.notFound }
                        let pageCount = document.numberOfPages
                        guard pageCount > 0 else { throw BookLoaderError.noPages }
                        let pages = pdfPages(
                            of: document, container: .file(url), idPrefix: url.path, sortKeyPrefix: nil
                        )
                        loadSync = Self.book(
                            at: url,
                            pages: pages,
                            // PDFのページ順はファイル自身のもの。名前順ではないので並べ替えない。
                            pageOrderSource: .document,
                            sourceLayoutHint: PDFStructureResolver.resolveLayoutHint(document: document)
                        )
                    } else {
                        if isEpubFile(url.lastPathComponent) {
                            // EPUBファイルを1冊の本として読み込む。EPUB自体はzipコンテナのため、内部の読み出しは
                            // zip の reader(`makeArchiveReader` が選ぶ `CentralDirectoryZipReader`)をそのまま使う。ただしcbz(load)のように「zip内の画像を名前順に
                            // 並べる」のではなく、container.xml/package documentが定義する正しい読み順(spine)を
                            // 解決してからページを組み立てる必要があるため、専用の読み込み経路にしている
                            // (詳細はEpubStructureResolver.swift参照)。
                            //
                            // 対象は「固定レイアウトの画像ベースのコミックEPUB」のみで、文章主体のリフロー型EPUBの
                            // 本文レンダリングやDRM付きEPUBには対応していない。spineのどの項目からも画像を
                            // 1枚も特定できなかった場合は、通常のnoPagesとは区別してepubNotPictureBookを返し、
                            // ユーザーに理由が伝わるようにする。
                            // EPUB は zip コンテナ。makeArchiveReader を通す(ネットワークボリューム上なら読み込み層を通る)。
                            let reader = try makeArchiveReader(kind: .zip, url: url)
                            let structure: EpubStructure
                            do {
                                structure = try EpubStructureResolver.resolve(reader: reader)
                            } catch {
                                throw BookLoaderError.epubNotPictureBook
                            }
                            guard !structure.pages.isEmpty else { throw BookLoaderError.epubNotPictureBook }
                            let pages = epubPages(
                                of: structure, locator: ArchiveLocator(rootURL: url), idPrefix: url.path, sortKeyPrefix: nil
                            )
                            loadSync = Self.book(
                                at: url,
                                pages: pages,
                                // EPUBのページ順はspineが決める。名前順ではないので並べ替えない。
                                pageOrderSource: .document,
                                sourceLayoutHint: SourceLayoutHint(
                                    pageProgressionDirection: structure.pageProgressionDirection,
                                    forcedDisplayMode: structure.forcedDisplayMode
                                )
                            )
                        } else {
                            // 画像ファイル1枚。書庫として開こうとすると必ず失敗するため、loadより先に分岐する。
                            if isImageFile(url.lastPathComponent) {
                                loadSync = loadSingleImage(url)
                            } else {
                                // ユーザー要望: アーカイブの直下(またはその中でさらに見つかった、入れ子になった
                                // アーカイブの中)に画像が無く、書庫ファイルしか無いケースでも開けるようにする。
                                // 書庫の直下に見つかった書庫ファイルは、その中身(画像・さらに入れ子の書庫)も
                                // 再帰的に統合して1冊の本のページ一覧に含める。
                                context.progress.didDiscoverArchive()
                                let pages = try collectPages(
                                    at: ArchiveLocator(rootURL: url), archive: NestedArchiveResolver.openRootArchive(at: url),
                                    idPrefix: url.path, sortKeyPrefix: nil, context: context
                                )
                                guard !pages.isEmpty else { throw BookLoaderError.noPages }
                                // 保存物は常に正準順。並べ替え・除外の適用は表示直前にEffectivePageOrderが行う
                                // (PageOrder.swift冒頭の「並び順の全体設計」参照)。
                                loadSync = Self.book(at: url, pages: PageOrder.canonicallySorted(pages))
                            }
                        }
                    }
                }
                loadSync.isIncomplete = context.tally.hasUnreadablePart
            }
            return loadSync
        }
        // 中止が**間に合わなかった**場合も、結果は返さず中止として扱う。走査は投入した瞬間に別のスレッドで走り出すので、
        // 小さな本なら中止が届く前に読み終わりうる。中止した読み込みが本を返すと、呼び出し側は「中止したのに開いた」形になる。
        // CIの並行実行で実際に踏んだ(BookLoaderBehaviorTests の中止のテストが、走査が走り切って本を返してしまい落ちた。
        // 2026-09-09。当時は Task.detached)。
        try Task.checkCancellation()
        // 欠けた本の一覧は控えない(控えると、読めるようになった後もファイルが変わるまで欠けたまま開く)。
        guard cachesPageList, !book.isIncomplete else { return book }
        // 読み込みに成功したページ一覧は、ここで一括してキャッシュへ書き戻す。
        //
        // この読み込み自体は書庫の全走査を伴い、本体が未接続の外付け/ネットワークボリューム上に
        // あると相応に時間がかかる。一方で、ページの並び順とファイル名しか要らない画面
        // (「ブックマーク・レイアウトの編集」ウインドウの右ペイン、EPUB出力ウインドウの
        // カバー名列)がいくつかあり、そうした画面はこのキャッシュだけで描画できる。
        // 経路ごとに書き戻すのではなくこの1か所に置くことで、どの経路で1度読み込んでも
        // 他の画面がその恩恵を受けられるようにしている(詳細はBookPageListCacheの型コメント参照)。
        //
        // **書き込みは待たない。** ここはあらゆる経路の「本を開く」処理が必ず通る場所で、
        // 待つとJSONへの変換・ディスクへの書き込み・(起動後1回目は)キャッシュ全体の容量点検が
        // そのまま本の表示までの待ち時間に乗る。このキャッシュは次に同じ本を開くときまでに
        // 書けていればよく、失敗しても次回また読み込むだけ
        // (PageLoader.thumbnail(at:)がサムネイルの保存を待たないのと同じ考え方)。
        //
        // 畳むのも裏で(全ページの文字列処理と、指紋のための stat。2026-10-05 の効率の監査 C4)。この関数は `nonisolated async` で
        // 呼び出し側のアクタ ―― 本を開く経路ではメイン ―― で走るので、以前はページ数ぶんの処理と stat がメインに乗っていた。
        let bookID = book.id
        let pageListCache = caches.pageLists
        Task.detached(priority: .utility) {
            // 指紋の stat を含むので FileSystem の上で(R7)。
            let entry = await FileSystem.run(urgency: .soon) { access in
                // 読み込んだ本を、次回の高速経路のために保存できる形へ畳む
                // (BookPageListCache.Entryの構造キャッシュのコメント参照)。
                //
                // ページの並び順とファイル名しか要らない画面(レイアウト編集ウインドウの右ペイン等)は
                // 従来どおりsortKey/displayNameだけを見るので、この追加項目には影響されない。
                let rootPath = book.sourceURL.path
                var hasNestedArchives = false
                let pages = book.pages.map { page -> BookPageListCache.Entry.Page in
                    var idSuffix: String?
                    var nestedPath: [String]?
                    var entryPath: String?
                    // 本そのものの書庫を起点とするページだけを復元可能な形で残す。フォルダの本
                    // (locator.rootURLが章の書庫ファイルで、本のパスとは別)はここで弾かれ、
                    // 結果としてhasNestedArchivesもfalseのまま=高速経路の対象外になる。
                    // フォルダの更新日時は孫ファイルの変更を拾わず、指紋として信用できないため。
                    //
                    // 書庫の中のPDFのページ(.pdf)もここを通らないので、復元に要るページ番号を持たない。
                    // そのため、そうしたページを含む本はrestoredFromStructureCacheが丸ごと諦めて
                    // 通常の読み込みへ落ちる(中途半端な本を作らないための、あちらのguardがそのまま効く)。
                    // ページの並びとファイル名しか要らない画面(レイアウト編集ウインドウの右ペイン等)は
                    // このEntryをそのまま使えるので、書き戻し自体は続ける。
                    if case .archive(let locator, let path) = page.source,
                       locator.rootURL.path == rootPath,
                       page.id.hasPrefix(rootPath) {
                        idSuffix = String(page.id.dropFirst(rootPath.count))
                        nestedPath = locator.nestedPath
                        entryPath = path
                        if locator.isNested { hasNestedArchives = true }
                    }
                    return BookPageListCache.Entry.Page(
                        sortKey: page.sortKey,
                        displayName: page.displayName,
                        folderPath: page.location(inBookAt: book.sourceURL).folderPath,
                        idSuffix: idSuffix,
                        nestedPath: nestedPath,
                        entryPath: entryPath,
                        spreadPosition: page.epubSpreadPosition
                    )
                }
                let structureCacheEntry = BookPageListCache.Entry(
                    pages: pages,
                    schemaVersion: BookPageListCache.Entry.currentSchemaVersion,
                    rootPath: rootPath,
                    fingerprint: BookPageListCache.Entry.Fingerprint.current(for: book.sourceURL, access: access),
                    hasNestedArchives: hasNestedArchives
                )
                return structureCacheEntry
            }
            await pageListCache.store(entry, forBookID: bookID, recording: pageListRecording)
            onPageListStored?()
        }
        return book
    }

    /// 走査の区切りごとの中止の確かめ。FileSystem の上(`load` の走査)では呼び出し側から橋渡しした旗を、外では `Task.isCancelled` を見る
    /// (`Cancellation.isRequestedInCurrentScope`。FileSystem の借りたスレッドには Task の文脈が無く、`Task.checkCancellation()` は
    /// 常に通ってしまう ―― 2026-10-06 の応答性の点検 R7 で走査を FileSystem へ移したため)。
    static func checkLoadCancellation() throws {
        if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
    }

    // 参照ファイルの経路へ振り分ける確かめが走ったことを、テストが見るための覗き窓(どのスレッドで走ったかを見る)。
    // 自分の作業フォルダの下の参照ファイルにだけ効く登録で、鍵で守る(StackNestSessions.useConfigurationForTesting と同じ形)。
    // 並行して走るほかのテストにも、データ競合にも影響しない。
    static let routingProbeLock = NSLock()
    nonisolated(unsafe) static var routingProbes: [PlaceKey: @Sendable (URL) -> Void] = [:]

    /// これより長く待ってから `.cannotConnect` で失敗したら「応答しない」とみなす。拒否(StackNest が動いていない)は数 ms で返り、
    /// 部品の待ちの上限(`StackNestBookSession.Configuration.waitLimit`、既定 25 秒。実機では約 22 秒で返った)で返るものが応答しない。
    /// 補助プロセスの起動や門(StackNestRequestGate)の待ちで拒否が遅れても取り違えないよう、上限寄りで切る。部品が時間切れを
    /// 別のコードで返すようになれば、この見積もりは要らない(部品は StackNest の作者のもの ―― docs/10「StackNest の本と通信」)。
    static let stackNestNotRespondingAfter: Duration = .seconds(15)

    /// StackNest の読み方向を、本のソースのヒントにする。知らない値は使わない(既定の向きのまま)。
    static func layoutHint(forStackNestDirection direction: StackNestReadingDirection?) -> SourceLayoutHint? {
        switch direction {
        case .rightToLeft?: return SourceLayoutHint(pageProgressionDirection: .rightToLeft, forcedDisplayMode: nil)
        case .leftToRight?: return SourceLayoutHint(pageProgressionDirection: .leftToRight, forcedDisplayMode: nil)
        default: return nil
        }
    }

    /// 1回の読み込みのあいだだけ共有する道具一式。
    ///
    /// **この読み込みが終われば丸ごと捨てる。** Resolverが抱えている一時ファイルとファイル
    /// ハンドルも、そのタイミングで確実に手放したいので、loadSyncがdeferでpurgeAll()する。
    /// ページを実際に読むときの展開はPageLoaderが持つ別のResolverが行うため、ここで
    /// 温めたものを引き継ぐ必要は無い(引き継ごうとすると、隔離ドメインをまたいで
    /// スレッド安全でないReaderを受け渡すことになる)。
    private struct LoadContext {
        let resolver: NestedArchiveResolver
        let progress: LoadProgressReporter
        /// この読み込みで数えたもの。読み込みは 1 本のスレッドで進むので鍵は要らない。
        let tally = Tally()

        final class Tally {
            /// 開いた入れ子の書庫の数(`maxNestedArchivesPerLoad`)。
            var nestedArchives = 0
            /// 読めずに飛ばしたものがある(`MangaBook.isIncomplete`)。
            var hasUnreadablePart = false
        }
    }

    /// 構造キャッシュから本を組み立て直す。使えない条件が1つでもあればnilを返し、
    /// 呼び出し側は従来どおりの完全な読み込みへ落ちる。
    ///
    /// 適用するのは**入れ子の書庫を含む単一の書庫ファイルの本**だけ。平なcbz・PDF・EPUBは
    /// 元々列挙が速く、フォルダの本は指紋(更新日時)が孫ファイルの変更を拾わないため、
    /// いずれも「古い一覧のまま開いてしまう」危険に見合う利得が無い。
    ///
    /// `@concurrent`: 指紋の stat と全ページの組み立てをメインで行わない(呼び出し側の `load` は本を開く経路ではメインで走る。
    /// 2026-10-05 の効率の監査 C4)。
    @concurrent private static func restoredFromStructureCache(url: URL, cache: BookPageListCache) async -> MangaBook? {
        guard isArchiveFile(url.lastPathComponent) else { return nil }
        guard let entry = await cache.pageList(forBookID: url.path),
              entry.schemaVersion == BookPageListCache.Entry.currentSchemaVersion,
              entry.hasNestedArchives == true,
              entry.rootPath == url.path,
              !entry.pages.isEmpty
        else { return nil }
        // 保存時に指紋が取れていなかった場合(nil)は照合しようがないので使わない。
        // 指紋の stat は FileSystem の上で(応答しない共有で協調スレッドを塞がない。R7)。
        guard let saved = entry.fingerprint,
              let current = await FileSystem.run({ access in BookPageListCache.Entry.Fingerprint.current(for: url, access: access) }),
              saved == current
        else { return nil }

        var pages: [PageRef] = []
        pages.reserveCapacity(entry.pages.count)
        for page in entry.pages {
            // 1ページでも欠けていたら、中途半端な本を作らずに丸ごとやり直す。
            guard let idSuffix = page.idSuffix, let entryPath = page.entryPath else { return nil }
            pages.append(PageRef(
                id: url.path + idSuffix,
                sortKey: page.sortKey,
                source: .archive(
                    locator: ArchiveLocator(rootURL: url, nestedPath: page.nestedPath ?? []),
                    entryPath: entryPath
                ),
                epubSpreadPosition: page.spreadPosition
            ))
        }
        // 並べ替えはしない。保存されているのは読み込み時に並べ替え済みの順そのもの。
        return book(at: url, pages: pages)
    }

    /// 進み具合を数えて、間引きながら呼び出し側へ知らせる。
    ///
    /// 読み込みは1本のタスクの中で同期的に進むため、排他制御は要らない。
    /// 間引くのは、章ごとに書庫化された本では数百〜数千回この経路を通るため ―― 毎回
    /// メインアクターへホップさせると、進捗の表示そのものが読み込みを遅くする。
    private final class LoadProgressReporter {
        private let callback: (@Sendable (BookLoadProgress) -> Void)?
        private var state = BookLoadProgress()
        private var lastReportedAt: TimeInterval = 0
        /// 通知の最短間隔。人間が読める更新頻度の下限(10Hz)であればよく、
        /// これ以上細かく出しても意味が無い。
        private static let minimumInterval: TimeInterval = 0.1

        init(callback: (@Sendable (BookLoadProgress) -> Void)?) {
            self.callback = callback
        }

        /// 中に書庫が入っているのを見つけた(まだ開いていない)。
        func didDiscoverArchive() {
            state.discoveredArchiveCount += 1
            report()
        }

        /// 1つの書庫の中身を数え上げ終えた。
        func didFinishArchive(named name: String) {
            state.completedArchiveCount += 1
            state.currentArchiveName = name
            report()
        }

        private func report() {
            guard let callback else { return }
            let now = Date.timeIntervalSinceReferenceDate
            guard now - lastReportedAt >= Self.minimumInterval else { return }
            lastReportedAt = now
            callback(state)
        }
    }

    /// 書庫の中に書庫が何重に入れ子になっていても壊れたアーカイブなどで無限に再帰しないための
    /// 安全装置(通常のマンガでこの深さに達することは無い)。
    private static let maxNestedArchiveDepth = 8

    /// 1 回の読み込みで開く入れ子の書庫の数の上限(2026-10-25 のハング・クラッシュの監査 A1-7)。深さは上で止まるが幅に上限が
    /// 無く、16 本ずつ 5 段に入れ子にした書庫で約 100 万回の取り出しになった(本を開く読み込みは中止できるが、表紙・書き出しなど
    /// 利用者が止められない呼び出しでは走り続けた)。実在の本はこれに遠く及ばない。超えた分の入れ子は読み飛ばす(壊れた入れ子と同じ)。
    private static let maxNestedArchivesPerLoad = 10_000

    /// locatorが指す書庫の中身を列挙し、画像はそのままページ化、さらに入れ子になった書庫が
    /// 見つかった場合は再帰的に統合する。
    ///
    /// ■ ここでは展開結果を持ち帰らない
    /// 以前は、入れ子の書庫をreader.data(at:)で取り出して一時ファイルへ書き出し、そのURLを
    /// PageRef.sourceへ埋め込んでいた。つまり本を開いた時点で入れ子の書庫が**全部**ディスクに
    /// 展開され、本を閉じるまで残り続けていた。今はページの出所をArchiveLocator(実ファイル+
    /// 潜る道順)で表すため、ここで必要なのは「中に何が入っているかを数え上げること」だけで、
    /// 展開したものを保持しておく必要が無い。実際に読むときの展開はPageLoaderが持つ
    /// 自分のNestedArchiveResolverが行う。
    ///
    /// ■ それでも列挙のためには一度開く必要がある
    /// zipの中央ディレクトリはファイル末尾にあり、rar/7zも索引を読むには本体が要るため、
    /// 「中身を数え上げる」だけでも入れ子の書庫は一度取り出さなければならない。ただし
    /// 取り出したものはその場で捨てる(openTransient)ので、同時にディスクへ載るのは
    /// いま潜っている枝の祖先ぶんだけ ―― 通常の本(章ごとに書庫化されたもの)なら1本。
    ///
    /// idPrefix/sortKeyPrefixは、この階層のPageRef.id/sortKeyを組み立てるための接頭辞。
    /// sortKeyPrefixがnilの場合は最上位(本そのものの書庫)を表し、既存の挙動(sortKey =
    /// エントリのパスそのもの)をそのまま維持する。非nilの場合は入れ子の書庫を表し、
    /// "\(prefix)/\(path)"の形にすることで、その書庫ファイル自身が兄弟ファイルと並んでいた
    /// 位置に、中身がそのまま展開されたかのように自然順ソートされる。
    ///
    /// **この2つの組み立て式は変更してはならない。** sortKeyはページ単位のレイアウト設定
    /// (PageLayoutOverride)・ブックマーク・並べ替え(BookLayoutSettings.pageOrderOverride)の
    /// DB上のキーであり、idは画像キャッシュとページ一覧キャッシュのキーでもある。
    /// サイドパネルの本の中身ブラウザ(BookInternalBrowsing.matchKey)も同じ式で組み立てている。
    private static func collectPages(
        at locator: ArchiveLocator,
        archive: OpenArchive,
        idPrefix: String,
        sortKeyPrefix: String?,
        context: LoadContext
    ) throws -> [PageRef] {
        guard locator.depth <= maxNestedArchiveDepth else { return [] }
        try checkLoadCancellation()

        let allPaths = try archive.reader.listFilePaths()
        context.progress.didFinishArchive(named: locator.archiveFileName)

        var pages: [PageRef] = []
        for path in allPaths {
            // macOSが書庫へ混ぜ込むリソースフォーク(`__MACOSX/._page01.jpg`)は、拡張子だけ
            // 見ると画像に見えるがページではない(isAppleDoubleEntryのコメント参照)。
            // 隠しファイル・隠しフォルダ(`.hidden/001.jpg`)も、フォルダの本では
            // `.skipsHiddenFiles`で最初から見えないので、書庫でも同じように外す
            // (isHiddenArchiveEntry参照)。入れ子の書庫として`._chapter.cbz`や
            // `.old/chapter.cbz`を開こうとするのも無駄なので、まとめて弾く。
            if isExcludedArchiveEntry(path) { continue }
            if isImageFile(path) {
                pages.append(PageRef(
                    id: "\(idPrefix)#\(path)",
                    sortKey: sortKeyPrefix.map { "\($0)/\(path)" } ?? path,
                    source: .archive(locator: locator, entryPath: path)
                ))
            } else if isArchiveFile(path), locator.depth < maxNestedArchiveDepth {
                guard context.tally.nestedArchives < maxNestedArchivesPerLoad else { continue }
                context.tally.nestedArchives += 1
                context.progress.didDiscoverArchive()
                // 壊れた入れ子・上限超え(NestedArchiveResolver.ResolveError.archiveTooLarge)は
                // その1本を飛ばすだけで、本全体の読み込みは続ける(従来と同じ扱い)。
                // ただしキャンセルだけは伝播させる ―― ここで握り潰すと、中止したはずの
                // 読み込みが最後まで走り切ってしまう。
                do {
                    let nested = locator.appending(path)
                    // 取り出した子書庫は、この`do`ブロックを抜けた時点で解放される
                    // (=予算超過で作った一時ファイルもそこで消える)。列挙は深さ優先で一度ずつ
                    // 舐めるだけで同じ書庫へ二度と戻らないため、抱え続ける理由が無い
                    // (NestedArchiveResolver.openTransient参照)。ディスクに載るのは
                    // 「いま潜っている枝の祖先ぶん」だけになる。
                    let child = try context.resolver.openTransient(nested, parentReader: archive.reader)
                    pages.append(contentsOf: try collectPages(
                        at: nested,
                        archive: child,
                        idPrefix: "\(idPrefix)#\(path)",
                        sortKeyPrefix: sortKeyPrefix.map { "\($0)/\(path)" } ?? path,
                        context: context
                    ))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    context.tally.hasUnreadablePart = true
                }
            } else if isPDFFile(path) {
                // 書庫の中のPDF(ユーザー要望。collectPages(inFolder:)のコメント参照)。
                // ページ数を数えるだけでもPDF全体のバイト列が要るため、入れ子の書庫と同じく
                // 「取り出す→数える→捨てる」を1回だけ行う(CGPDFDocumentはここでは持ち帰らず、
                // 実際に読むときにPageLoaderが自分で開き直す)。
                try checkLoadCancellation()
                context.progress.didDiscoverArchive()
                let document = Self.pdfDocument(atEntry: path, in: archive.reader)
                if document == nil { context.tally.hasUnreadablePart = true }
                context.progress.didFinishArchive(named: (path as NSString).lastPathComponent)
                pages.append(contentsOf: pdfPages(
                    of: document,
                    container: .entry(locator: locator, entryPath: path),
                    idPrefix: "\(idPrefix)#\(path)",
                    sortKeyPrefix: sortKeyPrefix.map { "\($0)/\(path)" } ?? path
                ))
            } else if isEpubFile(path), locator.depth < maxNestedArchiveDepth {
                // 書庫の中のEPUB。EPUB自体がzipコンテナなので、取り出し方は入れ子の書庫と
                // 全く同じ(archiveKind(forFileName:)がepubをzipとして返す)。違うのは
                // 中の並べ方だけで、spineが決めた順にページを組み立てる。
                try checkLoadCancellation()
                context.progress.didDiscoverArchive()
                do {
                    let nested = locator.appending(path)
                    let child = try context.resolver.openTransient(nested, parentReader: archive.reader)
                    context.progress.didFinishArchive(named: (path as NSString).lastPathComponent)
                    let structure = try EpubStructureResolver.resolve(reader: child.reader)
                    pages.append(contentsOf: epubPages(
                        of: structure,
                        locator: nested,
                        idPrefix: "\(idPrefix)#\(path)",
                        sortKeyPrefix: sortKeyPrefix.map { "\($0)/\(path)" } ?? path
                    ))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    context.tally.hasUnreadablePart = true
                }
            }
        }
        return pages
    }

    /// 書庫の中のPDFエントリを取り出してCGPDFDocumentを作る。取り出せない・大きすぎる・
    /// PDFとして開けない場合はnil(呼び出し側はそのPDFのページが無いものとして続ける)。
    ///
    /// 上限はPageLoaderが書庫内エントリへ掛けているものと同じ(maxDecodableEntryBytes)。
    /// 書庫の中のPDFはメモリ上のバイト列としてしか開けない ―― CGPDFDocumentはData
    /// (CGDataProvider)から作ると、そのバイト列を丸ごと抱えたままになるため、ディスク上の
    /// PDF(CoreGraphicsがmmapで必要なところだけ読む)と違って中身のぶんだけ常駐する。
    static func pdfDocument(atEntry path: String, in reader: ArchiveReading) -> CGPDFDocument? {
        // 上限は申告と、伸長した量の両方で見る(ArchiveReading.data(at:limit:))。
        guard let data = try? reader.data(at: path, limit: maxInMemoryPDFBytes),
              let provider = CGDataProvider(data: data as CFData)
        else { return nil }
        return CGPDFDocument(provider)
    }

    /// 書庫の中のPDF1本としてメモリに載せてよい大きさ。PageLoaderが書庫内エントリへ
    /// 掛けている上限(maxDecodableEntryBytes)と同じ値。
    static let maxInMemoryPDFBytes: Int64 = 512 * 1024 * 1024

    /// PDFのページ一覧を組み立てる。`sortKeyPrefix`がnilなら本そのものがPDFで、sortKeyは
    /// 従来どおりゼロ埋めの連番そのもの。非nilならフォルダ/書庫の中で見つかったPDFで、
    /// そのPDFファイルが兄弟ファイルと並んでいた位置へ中身が展開されたかのように並ぶよう、
    /// 書庫の入れ子と同じ形("\(prefix)/\(連番)")にする。
    ///
    /// **この組み立て式は変更してはならない**(理由はcollectPages(at:...)のコメント参照)。
    private static func pdfPages(
        of document: CGPDFDocument?, container: PDFContainer, idPrefix: String, sortKeyPrefix: String?
    ) -> [PageRef] {
        guard let document else { return [] }
        return (0..<document.numberOfPages).map { index in
            PageRef(
                id: "\(idPrefix)#pdf#\(index)",
                sortKey: documentPageSortKey(index: index, prefix: sortKeyPrefix),
                source: .pdf(container: container, pageIndex: index)
            )
        }
    }

    /// PDF/EPUBのページのsortKey。**この式は変更してはならない**(DBのページキーであり、
    /// サイドパネル下段の本の中身ブラウザも同じ式で行のmatchKeyを組み立てる。
    /// 食い違うとダブルクリックでそのページへ飛べなくなる)。
    static func documentPageSortKey(index: Int, prefix: String?) -> String {
        let number = String(format: "%06d", index)
        return prefix.map { "\($0)/\(number)" } ?? number
    }

    /// EPUBのページ一覧を組み立てる(sortKey/idの考え方はpdfPagesと同じ)。
    private static func epubPages(
        of structure: EpubStructure, locator: ArchiveLocator, idPrefix: String, sortKeyPrefix: String?
    ) -> [PageRef] {
        structure.pages.enumerated().map { index, page in
            PageRef(
                id: "\(idPrefix)#\(page.entryPath)",
                sortKey: documentPageSortKey(index: index, prefix: sortKeyPrefix),
                source: .archive(locator: locator, entryPath: page.entryPath),
                epubSpreadPosition: page.spreadPosition
            )
        }
    }

    /// ユーザーが直接渡した画像ファイルを、1冊の「その場限りの本」として読み込む
    /// (ユーザー要望: 画像をウェルカム画面やDockアイコンへドロップして開けるようにする)。
    ///
    /// **同じフォルダにある他の画像へは意図的に展開しない。** 渡されたものがそのまま本になる、
    /// という一貫したルールにしてある。理由:
    /// - サンドボックス上、画像1枚のドロップで得られるアクセス権は**その1枚だけ**であり、
    ///   フォルダへ展開しようとすると一番手軽な操作のたびにフォルダのアクセス許可パネル
    ///   (FolderAccessStore)を挟むことになる
    /// - フォルダ全体を開きたい場合は、フォルダ自体をドロップする導線が既にある
    ///   (Info.plistのpublic.folder宣言。そちらの方が操作としても簡単)
    ///
    /// 出来上がる本は`origin: .imageFiles`、つまりDB・ディスクキャッシュ・履歴のいずれにも
    /// 何も残さない本になる(枚数によって記録される/されないが変わらないよう、1枚のときも同じ。
    /// 詳細はMangaBook.BookOriginのコメント参照)。
    ///
    /// そのためページ一覧のディスクキャッシュ(BookPageListCache)へも書き戻さず、
    /// load(from:cachesPageList:)と違ってcachesPageListに相当する引数を持たない。
    /// 複数枚の本のbookIDは開くたびに変わるランダム値なので、仮に書いても二度とヒットせず
    /// ゴミが増えるだけでもある(キャッシュのキーはSHA256(bookID)のみ)。
    static func load(imageFiles urls: [URL]) async throws -> MangaBook {
        // 実在確認(stat)を含むので FileSystem の上で(R7)。
        try await FileSystem.run { access in
            // 重複除去はBookOpenRequestが済ませているが、このメソッドは公開APIなので単体でも
            // 破綻しないよう自前でも行う(重複したままだとPageRef.idが衝突する)。
            // 実在確認はここで行う。メインスレッド外で走るこのメソッドが担うべき仕事で、
            // 未接続のボリューム上のファイルが混ざっていてもUIを止めずに済む。
            let existingImageURLs = urls.filter { isImageFile($0.lastPathComponent) }.uniqued(by: \.path)
                .filter { access.exists($0, followingLinks: true) }
            guard let firstURL = existingImageURLs.first else { throw BookLoaderError.notFound }
            // 1枚だけ(重複や存在しないファイルを除いた結果を含む)ならloadSingleImageへ。
            // どちらもその場限りの本だが、1枚なら実在パスをidに使えるほうが、ウインドウタイトルの
            // 拡張子表示や「Finderで表示」が自然に動く。
            guard existingImageURLs.count > 1 else { return loadSingleImage(firstURL) }

            let sortedURLs = naturalOrderSortedByPath(existingImageURLs)
            let pages = sortedURLs.map { PageRef(id: $0.path, sortKey: $0.path, source: .file($0)) }
            return MangaBook(
                // 複数枚をまとめた1冊に対応する実在パスは存在しないため、毎回新しいUUIDにする。
                // 安定した内容ハッシュ等にしてはいけない理由(ページ一覧・サムネイルのキャッシュ衝突)、
                // および空文字列やドットを含めてはいけない理由は、MangaBook.BookOriginのコメント参照。
                id: "qooviewer-image-files:\(UUID().uuidString)",
                // 先頭ページのファイル名。枚数を添えた表示名の組み立ては、アプリ内の表示言語設定を
                // 参照できる表示層が行う(MangaBook.displayName(locale:)参照)。
                title: BookFileName.displayName(forBookID: sortedURLs[0].path),
                // 「Finderで表示」やサイドパネルのフォルダアンカーが自然に動くよう、先頭ページの
                // URLを入れておく。これが実在ファイルを指すため、本を開くときのiノードによる移動追従
                // (BookOpening.open内のreconcileBookIDIfMoved)を通すと**既存のDB行のbookIDが破壊される**。
                // 同メソッドのskipsPersistenceガードが唯一の防御になっている点に注意。
                sourceURL: sortedURLs[0],
                pages: pages,
                origin: .imageFiles
            )
        }
    }

    /// 画像ファイル1枚を、1ページのその場限りの本として読み込む(load(imageFiles:)のコメント参照)。
    /// idには実在パスをそのまま使えるが、**それでもDBには一切書かない**(origin: .imageFiles)。
    /// 存在確認はloadSyncが済ませているためthrowしない。
    private static func loadSingleImage(_ url: URL) -> MangaBook {
        book(
            at: url,
            // sortKeyにフルパスを使うのはloadと同じ(collectPages(inFolder:)参照)。
            pages: [PageRef(id: url.path, sortKey: url.path, source: .file(url))],
            origin: .imageFiles
        )
    }

    /// ファイル・フォルダ 1 つの本を組む。id はパス、題は本の名前の規則(`BookFileName`)。フォルダ・書庫・PDF・EPUB・画像 1 枚・
    /// ページ一覧のキャッシュがそれぞれ同じ組み立てを写していたものをまとめた(2026-12-18。
    /// .claude/plans/duplicate-implementations-audit-2026-12-18.md の E12)。並べ替えは呼び出し側(名前順の本は `PageOrder.canonicallySorted`)。
    private static func book(
        at url: URL,
        pages: [PageRef],
        pageOrderSource: PageOrderSource = .fileName,
        sourceLayoutHint: SourceLayoutHint? = nil,
        origin: BookOrigin = .fileSystem
    ) -> MangaBook {
        MangaBook(
            id: url.path,
            title: BookFileName.displayName(forBookID: url.path),
            sourceURL: url,
            pages: pages,
            pageOrderSource: pageOrderSource,
            sourceLayoutHint: sourceLayoutHint,
            origin: origin
        )
    }
}

enum BookLoaderError: LocalizedError {
    case notFound
    case noPages
    /// EPUBとしては開けたが、画像ベースの固定レイアウトコミックとしてページを1枚も
    /// 特定できなかった場合(リフロー型の小説EPUB、DRM付きEPUBなど)。
    case epubNotPictureBook

    // BookLoaderはAppPreferencesを持たないstatic enumなので、表示言語はUserDefaultsから
    // 直接読む(AppLanguage.currentLocale)。以前はデフォルトのLocale解決(OSの言語)のままで、
    // アプリ内の表示言語をOSと別にしているとエラーメッセージだけOSの言語で出ていた。
    var errorDescription: String? {
        switch self {
        case .notFound:
            return AppLanguage.currentLocale.text("The file or folder could not be found.")
        case .noPages:
            return AppLanguage.currentLocale.text("No supported images were found.")
        case .epubNotPictureBook:
            return AppLanguage.currentLocale.text("This EPUB can’t be opened because it isn’t an image-based (fixed-layout) book.")
        }
    }
}
