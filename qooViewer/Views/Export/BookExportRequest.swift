import SwiftUI
import AppKit

/// 1 冊の「本の書き出し」のシート(OpenBookExportSheet)の頼み。ビューア・ファイルブラウザ・ホームの右クリックが同じものを使う。
///
/// 書き出し用の ViewModel は書き出しのたびに作って捨てる(書き出しウインドウの対象一覧は組み立てないので軽い ―― BookExportViewModel.init の loadsEligibleRows)。
struct BookExportRequest: Identifiable {
    let id = UUID()
    let format: BookExportFormat
    let viewModel: BookExportViewModel
    let book: MangaBook
    /// 書き出し先。シートを出す前に必ず決まっている(`make`)。
    let destination: OpenBookExportSheet.Destination
    /// falseなら、シートは何も尋ねずに開いた瞬間から書き出しを始める。
    let asksBeforeExporting: Bool

    /// 本を開かずに書き出すときの `book`。**ページは読まない**(`pages` は空): シートが使うのは id と場所だけで、書き出しは
    /// `BookLoader.load` で読み直す(BookExportViewModel.runExport)。先に読むと大きな書庫を 2 回読むことになる。
    /// - Parameters:
    ///   - url: 本の実体(コレクションの本ならブックマークから解決した URL ―― 書き出しがスコープを開けて読む)。
    ///   - bookID: 保存データの鍵(本のパス)。
    static func unopenedBook(at url: URL, bookID: String) -> MangaBook {
        MangaBook(id: bookID, title: BookFileName.displayName(forBookID: url.path), sourceURL: url, pages: [])
    }

    /// 保存先を**シートを出すより先に**決めて、頼みを作る(ユーザー要望)。
    /// - 環境設定「レイアウト」でこの形式の保存先を決めてあれば、それを使って何も尋ねない。決めてあってもブックマークがもう
    ///   解決できない(フォルダが消された・外付けが外れている)ことはあるので、そのときは下のパネルへ落とす ―― 黙って何もしないよりよい。
    /// - そうでなければ、その場でフォルダ選択パネルを開く。**キャンセルされたら nil**(保存先が決まっていないのにタイトルや
    ///   カバーを尋ねる画面だけが残るのはおかしいため)。
    ///
    /// 解決もパネル(ウインドウのシート。WindowSheet)も待つので、その間にほかのウインドウやメニューは動く。**呼ぶ側は戻ったあとに、
    /// 別の頼みが先に出ていないかを確かめること。**
    /// - Parameter usesPageListCache: ページ一覧のディスクキャッシュを読み書きするか。**シークレットウインドウ・記録を残さない本では
    ///   false**(BookExportViewModel.usesPageListCache)。既定値を置かない ―― 呼ぶ側に必ず決めさせる。
    @MainActor
    static func make(
        book: MangaBook, format: BookExportFormat, preferences: AppPreferences,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore,
        usesPageListCache: Bool, window: NSWindow? = nil, in opening: @autoclosure () -> BookOpening?
    ) async -> BookExportRequest? {
        let destination: OpenBookExportSheet.Destination
        let asks: Bool
        var fixed: URL?
        if preferences.bookExportDestinationMode(for: format) == .fixedFolder {
            guard let found = await BookOpening.waitToOpen(in: opening(), .checking, {
                await format.fixedFolder.lastFolder(records: metadataStore.records)
            }) else { return nil }
            fixed = found
        }
        if let fixed {
            // 保存済みのブックマークから解決したフォルダなので、書き出しのあいだセキュリティスコープを開く必要がある。
            destination = .init(url: fixed, isSecurityScoped: true)
            asks = false
        } else {
            guard let chosen = await ExportDestinationPanel.present(
                for: format, startingAt: nil, locale: preferences.effectiveLocale, window: window
            ) else { return nil }
            destination = .init(url: chosen, isSecurityScoped: false)
            asks = true
        }
        let viewModel = BookExportViewModel(
            format: format, bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
            preferences: preferences, loadsEligibleRows: false
        )
        viewModel.usesPageListCache = usesPageListCache
        return BookExportRequest(
            format: format, viewModel: viewModel, book: book, destination: destination, asksBeforeExporting: asks
        )
    }

    /// 本を開いていない画面(コレクション・スマートライブラリ・ファイルブラウザ)の右クリックから 1 冊を書き出す。待つ間に別の頼みが出ていたら重ねない。
    @MainActor
    static func present(
        _ shown: Binding<BookExportRequest?>, at url: URL, bookID: String, format: BookExportFormat, preferences: AppPreferences,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore, in appState: AppState
    ) {
        guard shown.wrappedValue == nil else { return }
        Task { [weak appState, usesPageListCache = !appState.isPrivateWindow] in
            guard let request = await make(
                book: unopenedBook(at: url, bookID: bookID), format: format, preferences: preferences,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
                usesPageListCache: usesPageListCache, in: appState?.opening
            ), shown.wrappedValue == nil else { return }
            // ウインドウを閉じたら取り消す(TW-6。AppState.trackHomeBookExport)。
            appState?.trackHomeBookExport(request.viewModel)
            shown.wrappedValue = request
        }
    }
}

extension View {
    /// 本を開いていない画面(ファイルブラウザ・ホーム)の「本の書き出し」のシート。
    /// - Parameter allowsCoverSelection: カバーの指定はDBに残るので、シークレットウインドウでは false(ビューアの右クリックと同じ)。
    func bookExportSheet(_ request: Binding<BookExportRequest?>, allowsCoverSelection: Bool) -> some View {
        sheet(item: request) { shown in
            OpenBookExportSheet(
                viewModel: shown.viewModel,
                format: shown.format,
                book: shown.book,
                // 画面の状態が無い(本を開いていない)。DBに無い項目は3つの書き出しウインドウと同じく既定値。
                displayState: nil,
                initialDestination: shown.destination,
                asksBeforeExporting: shown.asksBeforeExporting,
                allowsCoverSelection: allowsCoverSelection
            ) { _ in
                request.wrappedValue = nil
            }
            // シートが畳まれたら(本を開いてホームが外れた・ファイルブラウザの機能を切った)書き出しも止め、頼みも下ろす
            // (2026-10-04 の監査 TW-6、2026-10-05 の監査 A5-1)。頼みを残すと(ファイルブラウザの頼みは窓ごとの状態にあって
            // ホームが外れても残る)、戻ったときにシートが出直し、何も尋ねない設定では同じ ViewModel で 2 本目の書き出しが始まった。
            // 止めないと、同名の確認を待つ書き出しは誰にも答えられないまま残り、終了のたびに「作業の途中」と尋ねた。書き終えて
            // 閉じたときに呼んでも何もしない。ウインドウごと閉じたときはここが来ないことがあるので、ウインドウの willClose からも
            // 取り消す(`AppState.trackHomeBookExport` / `FileBrowserState.releaseResources`)。
            .onDisappear {
                shown.viewModel.cancel()
                if request.wrappedValue?.id == shown.id { request.wrappedValue = nil }
            }
        }
    }
}
