import AppKit
import Combine
import UniformTypeIdentifiers

/// ビューアで開いている本からの書き出し(ページの画像・本 1 冊)。流れと、画面に出す状態(待ち・失敗・シート)を持つ。
///
/// **ビューアのモデルやストアは持たない**(呼ばれるたびに受け取る)。書き出したあとの動作(次の本へ・タブを閉じるなど)は
/// 画面の操作なので ViewerView にある。
@MainActor
final class ViewerExport: ObservableObject {
    /// 画像の書き出しの対象。ページ番号は呼ぶ側(メニューバー・右クリック・ページ一覧)が決めて渡す。
    /// leftIndex/rightIndexは常に画面上の左右(読み方向を反映済み)を表す。
    enum ImageRequest {
        case singlePage(index: Int)
        case mergedSpread(leftIndex: Int, rightIndex: Int)
    }

    /// 画像の書き出しに失敗した理由。nilなら出さない(ViewerView.applyLayoutAlerts)。
    @Published var imageErrorMessage: String?
    /// 保存パネルの前に、StackNest の本のページを取り寄せている間(待ちの回転表示を出す)。
    @Published private(set) var isPreparingImage = false
    private var isFetchingImage = false
    /// 進行中の「本の書き出し」(OpenBookExportSheetの表示状態を兼ねる)。nilなら何も出ていない。
    @Published var bookExport: BookExportRequest?
    /// 環境設定「書き出したあとの動作」が「毎回確認」のときに、書き出しを終えた直後に出すシートの表示状態。
    @Published var isShowingCompletionPrompt = false
    /// 画像の書き出しの最中か(保存パネルが出る前の隙に、もう 1 つ始めないため)。
    private(set) var isExportingImage = false

    // MARK: - 画像の書き出し

    private struct UnreadableImage: Error {}

    /// 保存先を選んでもらってから、画像を読み込み、書く。パネルをキャンセルしたら何もしない。
    func exportImage(
        _ request: ImageRequest, from viewModel: ViewerViewModel, preferences: AppPreferences, window: WeakWindowBox
    ) {
        let pages = viewModel.book.pages
        switch request {
        case .singlePage(let index):
            guard pages.indices.contains(index) else { return }
        case .mergedSpread(let left, let right):
            guard pages.indices.contains(left), pages.indices.contains(right), left != right else { return }
        }
        // 保存パネルを二重に開かない。パネルが出るまでに`await`を挟むため、その隙にもう一度この操作を起動できてしまう
        // (パネルが出た後は WindowSheet が 2 つ目を断るが、出る前の隙はこの判定で塞ぐ)。
        guard !isExportingImage else { return UserFeedback.beep() }
        isExportingImage = true
        Task {
            defer {
                isExportingImage = false
                isPreparingImage = false
            }
            do {
                try await writeImage(request, pages: pages, from: viewModel, preferences: preferences, window: window)
            } catch is UnreadableImage {
                imageErrorMessage = preferences.effectiveLocale.text("Couldn't read the image to export.")
            } catch {
                imageErrorMessage = error.localizedDescription
            }
        }
    }

    private func writeImage(
        _ request: ImageRequest, pages: [PageRef], from viewModel: ViewerViewModel, preferences: AppPreferences,
        window: WeakWindowBox
    ) async throws {
        // 形式(拡張子)は保存パネルを出す**前に**決める。PDFのページは中の画像の形式を読むまでjpg/pngが決まらず、決め打ちにすると
        // 中身と名前が食い違う(ViewerViewModel.exportableImageFileExtension(at:))。画像の本体はまだ読まないので待ちはごく短い。
        //
        // ページの名前が形式を表さない本(StackNest の本 ―― `MangaBook.pageNamesShowFormat`)だけは、形式は中身からでないと決まらないので、パネルの前にページを
        // 取り寄せ、1 ページの書き出しはそのバイト列をそのまま書く(2026-10-18 のレビュー: 以前は形式のためとパネルの後の 2 回取り、
        // 見開きは名前の jpg のまま PNG のページも JPEG で書き出していた)。
        let formatFromContent = !viewModel.book.pageNamesShowFormat
        WaitIndicator.afterDelay { [weak self] in self?.isPreparingImage = self?.isFetchingImage == true }
        isFetchingImage = formatFromContent
        defer { isFetchingImage = false }
        let fileName: String
        let fileExtension: String
        var fetched: Data?
        switch request {
        case .singlePage(let index):
            if formatFromContent {
                guard let image = try await viewModel.exportableImage(at: index) else { throw UnreadableImage() }
                fetched = image.data
                fileExtension = image.fileExtension
            } else {
                guard let ext = try await viewModel.exportableImageFileExtension(at: index) else { return }
                fileExtension = ext
            }
            fileName = ImageExporter.defaultFileName(for: pages[index], fileExtension: fileExtension)
        case .mergedSpread(let left, let right):
            // 「前・後」(ファイル名の決定・形式が異なる場合の優先側)は画面上の左右ではなく、
            // 常に読み順(ページ番号が若い方)を基準にする(ImageExporterのコメント参照)。
            let leading = min(left, right), trailing = max(left, right)
            if formatFromContent {
                guard let source = try? await viewModel.exportableImageFileExtension(at: leading) else { throw UnreadableImage() }
                fileExtension = ImageExporter.mergedFileExtension(leadingSourceExtension: source)
            } else {
                fileExtension = ImageExporter.mergedFileExtension(leadingPage: pages[leading], trailingPage: pages[trailing])
            }
            fileName = ImageExporter.defaultMergedFileName(
                leadingPage: pages[leading], trailingPage: pages[trailing], fileExtension: fileExtension)
        }
        isFetchingImage = false
        isPreparingImage = false

        let panel = ChoosingPanel.save(
            [ImageExporter.contentType(forExtension: fileExtension)], name: fileName,
            message: preferences.effectiveLocale.text("Choose where to save the exported image.")
        )
        guard let url = await WindowSheet.chooseURLs(panel, for: window.window)?.first else { return }

        // パネルを待つ間に別のウインドウでページの並びが変わっていれば、番号は別のページを指す。控えた鍵から番号を
        // 引き直し、並びから消えていれば書き出さない(2026-10-04、監査 V-12。以前は別のページを元の名前で保存した)。
        func currentIndex(of index: Int) throws -> Int {
            guard let current = viewModel.pageIndex(forPageKey: pages[index].sortKey) else { throw UnreadableImage() }
            return current
        }
        let data: Data
        switch request {
        case .singlePage(let index):
            if let fetched {
                data = fetched
            } else {
                // PDFの本でも書き出せるよう、生データではなくexportableImage(at:)を使う(そちらのコメント参照)。
                guard let image = try await viewModel.exportableImage(at: currentIndex(of: index)) else { throw UnreadableImage() }
                data = image.data
            }
        case .mergedSpread(let left, let right):
            let leftIndex = try currentIndex(of: left), rightIndex = try currentIndex(of: right)
            guard let leftImage = await viewModel.fullResolutionImage(at: leftIndex),
                  let rightImage = await viewModel.fullResolutionImage(at: rightIndex)
            else { throw UnreadableImage() }
            data = try await ImageExporter.combine(leftImage: leftImage, rightImage: rightImage, outputExtension: fileExtension)
        }
        try await ImageExporter.write(data, to: url, placingWith: .shared)
    }

    // MARK: - 本の書き出し

    /// 右クリック →「本の書き出し」→ 形式を選んだとき。保存先を決めて(BookExportRequest.make)、シートを出す。
    func startBookExport(
        format: BookExportFormat, of viewModel: ViewerViewModel, preferences: AppPreferences,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore, window: NSWindow?, in opening: BookOpening
    ) {
        guard bookExport == nil else { return }
        let book = viewModel.book
        Task { [weak opening] in
            guard let request = await BookExportRequest.make(
                book: book, format: format, preferences: preferences,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
                usesPageListCache: !viewModel.skipsPersistence, window: window, in: opening
            ) else { return }
            // 待つ間に別の頼みが出ていたり、メニューバーから別の本へ移っていたら、シートは出さない。
            guard bookExport == nil, viewModel.book.id == book.id else { return }
            bookExport = request
        }
    }

    /// 進行中の「本の書き出し」があれば止めて、シートを畳む。
    ///
    /// ビューアが消えるとき(本の切り替え・ウインドウを閉じる)に呼ぶ(監査で指摘)。「タブを閉じる」(closeTab)と赤い閉じるボタン
    /// (forceCloseWindow)はシートやその上の同名確認のアラートを素通りしてウインドウを閉じられるため、何もしないと書き出しのTaskが
    /// 同名確認の答えを永久に待ち続け、書き出し用のPageLoaderと読み込んだ本を抱えたまま残る。BookExportViewModel.cancel()が
    /// その待ちを「スキップ」で解く。書き出し中でなければ何もしない。
    func cancelBookExport() {
        bookExport?.viewModel.cancel()
        if bookExport != nil { bookExport = nil }
    }

    /// 書き出した本についてアプリが保存しているものを、環境設定「レイアウト」に従って片付ける。
    /// DBへ書かない本(シークレットウインドウ・その場限りの本)では、そもそも消すものが無いので何もしない。
    func cleanUpExportedBook(
        format: BookExportFormat, of viewModel: ViewerViewModel, preferences: AppPreferences,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore, recentFilesStore: RecentFilesStore
    ) {
        guard !viewModel.skipsPersistence else { return }
        let book = viewModel.book

        if preferences.bookExportDataCleanup(for: format) == .delete {
            // レイアウトは狭義のものだけ。コレクション表紙・切り出し位置は残す(コレクションの所属を残すのと揃える。2026-10-04 の
            // 監査 BE-2 / §3 の決定 7。以前は行ごと消していた。BookDataDeletion)。
            BookDataDeletion.deleteAfterExport(
                forBookID: book.id, bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore
            )
            // 読書位置(BookReadingState)の行はビューアに消させる(以後そのビューアが書かないように。
            // ViewerViewModel.discardReadingState()参照)。
            viewModel.discardReadingState()
        }

        if preferences.bookExportHistoryCleanup(for: format) == .delete {
            // 履歴の項目はブックマークとパスで照合する(RecentFilesStore.remove(_:)参照)。
            // 同じ実体を指す項目が複数入っていることがあるので、一致するものをまとめて渡す。
            // 比べるのは窓口 A の鍵(文字列だけ。`standardizedFileURL` は `/private` の扱いが実在に依り、ファイルに触る ―― 2026-12-13 の
            // レビューの L6a。それより前は、`URL(fileURLWithPath:)` が項目ごとに lstat して応答しない共有の項目で止まった ―― 2026-10-06 の
            // 応答性の点検 R3-8)。
            let key = PlaceKey(book.sourceURL)
            let matches = recentFilesStore.entries.filter { PlaceKey(path: $0.path) == key }
            recentFilesStore.remove(matches)
        }
    }
}
