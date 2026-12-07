import AppKit
import SwiftUI

// ある機能の画面から別の機能を操作する項目の共通部品(2026-09-23、利用者の指示「機能間の横串」)。
//
// ■ 相手の機能が OFF のとき
// 項目は**出さない**(淡色で残さない ―― 機能そのものが無い。ファイルブラウザの右クリックのコレクションの群と同じ)。出すかどうかは
// 呼び出し側が環境設定で決め、ここの入り口も同じ設定を見て断る。await を挟むものは、戻ってからもう一度見る
// (待っている間に OFF にされたら何もしない。docs/plans/feature-toggle-audit.md の 2026-09-23 の表)。

// MARK: - 知らせ(ウインドウごと)

/// ビューアの外(サイドパネル・メニューバー)からの操作の結果を、そのウインドウのビューアのトーストに出す口。ContentView が入れる。
/// **AppState は weak で持つ**(RevealInFileBrowserAction と同じ理由)。
struct WindowNoticeAction {
    weak var appState: AppState?

    @MainActor
    func callAsFunction(_ message: String) {
        appState?.postViewerNotice(message)
    }
}

extension EnvironmentValues {
    @Entry var windowNotice = WindowNoticeAction()
}

/// ビューアのトーストに出す知らせ(AppState.viewerNotice)。同じ文を続けて出しても変化として届くよう、id を持つ。
struct ViewerNotice: Equatable {
    let id = UUID()
    let message: String
    /// 出した時刻。知らせの後で画面が替わる(ドロップで本を開いた・開けずにホームのまま)ことがあるので、後から現れた画面が
    /// 出したばかりの知らせを拾えるようにする(`isFresh`)。
    let postedAt = Date()

    /// 作った知らせは、テストの記録先(`UserFeedback.recorder`)があればそこへも残す(2026-12-07、知らせの記録の口 ――
    /// docs/plans/db-access-plan-2026-12-07.md §3。トーストはビューが出すので、テストからは「出したか」が見えなかった)。
    init(message: String) {
        self.message = message
        UserFeedback.recorder?.record(notice: message)
    }

    /// 後から現れた画面が拾ってよい新しさか。
    var isFresh: Bool { Date().timeIntervalSince(postedAt) < 5 }
}

// MARK: - 「コレクションに登録」をホームの外から(ビューア・サイドパネル・メニューバー・メタデータの編集)

/// 登録に要るもの。アプリで 1 つのストアを**購読せずに**持つ(CollectionStore は表紙の抽出のたびに知らせるので、
/// `@EnvironmentObject` で持つと、サイドパネルの行やビューアがそのたびに組み直される)。QooViewerApp がシーンに入れる。
struct CollectionAddingContext {
    weak var collectionStore: CollectionStore?
    weak var coverExtractor: CollectionCoverExtractor?
    weak var preferences: AppPreferences?

    /// ライブラリ機能が ON か。
    @MainActor
    var isLibraryFeatureEnabled: Bool { preferences?.libraryFeatureEnabled ?? false }

    /// 本(1 冊ずつの本の URL)をコレクションへ登録し、結果の文を `report` へ渡す。
    ///
    /// - Returns: 登録の Task(テストのための口)。ライブラリ機能が OFF なら nil。
    /// - Parameter decidedNotSecret: 開いた時点でシークレットフォルダの外と決まっている本のパス(ビューアに表示中の本。
    ///   CollectionStore.makePendingItems のコメント。監査 X-8)。
    @MainActor
    @discardableResult
    func add(
        _ books: [URL], to collectionID: UUID, decidedNotSecret: Set<String> = [],
        report: @escaping @MainActor @Sendable (String) -> Void
    ) -> Task<Void, Never>? {
        guard isLibraryFeatureEnabled, !books.isEmpty else { return nil }
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let context = self
        return Task { @MainActor in
            guard let result = await CollectionBookAdding.add(
                books, to: collectionID, collectionStore: context.collectionStore, coverExtractor: context.coverExtractor,
                decidedNotSecret: decidedNotSecret,
                isStillEnabled: { context.isLibraryFeatureEnabled }
            ) else { return }
            report(FileBrowserActions.addedToCollectionMessage(
                addedTitles: result.addedTitles, requestedCount: result.requestedCount,
                collectionName: result.collectionName, locale: locale, skippedSecretCount: result.skippedSecretCount,
                refusedAsSynced: result.refusedAsSynced, refusedRegistrations: result.refusedRegistrations
            ))
        }
    }
}

extension EnvironmentValues {
    @Entry var collectionAdding = CollectionAddingContext()
}

extension CollectionMenuLibrary {
    /// 「ホーム」メニューの名前の写し(HomeMenuDirectoryStore。名前・並び・中身が変わったときだけ知らせる)から。
    /// ライブラリ機能が OFF の間は空。
    static func libraries(from directory: HomeMenuDirectory, locale: Locale) -> [CollectionMenuLibrary] {
        directory.libraries.map { library in
            CollectionMenuLibrary(
                id: library.id, name: library.displayName(language: locale),
                collections: library.collections.map { ($0.id, $0.name) },
                syncedCollectionIDs: Set(library.collections.filter(\.isSynced).map(\.id))
            )
        }
    }
}

/// 「コレクションに登録」のサブメニュー(SwiftUI の右クリック用)。名前は `HomeMenuDirectoryStore` から引き、CollectionStore は
/// 購読しない(CollectionAddingContext の型コメント)。出すかどうか(ライブラリ機能・シークレットウインドウ)は呼び出し側が決める。
///
/// **閉包は本の URL と `report` だけを持つ**(ビューアの右クリックでも ViewerView を捕まえない。CLAUDE.md の ViewerActionRelay の件)。
struct AddToCollectionMenu: View {
    let books: [URL]
    var isEnabled = true
    /// 本がビューアに表示中の本で、シークレットフォルダかどうかが開いた時点で決まっている(外と決まった)とき true
    /// (CollectionStore.makePendingItems の decidedNotSecret。2026-10-04 の監査 X-8)。
    var booksAreDecidedNotSecret = false
    let report: @MainActor @Sendable (String) -> Void

    @EnvironmentObject private var directory: HomeMenuDirectoryStore
    @Environment(\.collectionAdding) private var adding
    @Environment(\.locale) private var locale

    var body: some View {
        let title = String(localized: "Add to Collection", language: locale)
        if isEnabled, !books.isEmpty {
            let adding = adding
            let books = books
            let decidedNotSecret: Set<String> = booksAreDecidedNotSecret ? Set(books.map(\.path)) : []
            let report: @MainActor @Sendable (String) -> Void = report
            Menu(title) {
                FileBrowserMenuNodeItems(nodes: CollectionMenuLibrary.addMenuNodes(
                    for: CollectionMenuLibrary.libraries(from: directory.directory, locale: locale), locale: locale
                ) { collectionID in
                    adding.add(books, to: collectionID, decidedNotSecret: decidedNotSecret, report: report)
                })
            }
        } else {
            // `.contextMenu` の中の `Menu` には `.disabled` が効かない(FileBrowserDisabledSubmenu の型コメント)。
            FileBrowserDisabledSubmenu(title: title)
        }
    }
}

// MARK: - 「スマートライブラリの対象に追加」(ファイルブラウザ・サイドパネル・スマートライブラリへのドロップ)

@MainActor
enum SmartLibraryTargetAdding {
    struct Result {
        /// 足したフォルダ。
        let added: [URL]
        /// 1 冊の本になるフォルダだったので足さなかったもの。
        let refusedBooks: [URL]
        /// シークレットフォルダそのもの・その中だったので足さなかったもの(`isRefusedAsSecret`)。
        var refusedSecret: [URL] = []
        /// リンク・エイリアスそのもの・ゴミ箱の中だったので足さなかったもの(段 5。登録の確かめ ―― 仕様 §2)。
        var refusedRegistrations: [FileRegistration.Refusal] = []

        /// 足さなかった理由の文(シークレットフォルダ・リンクなど。本のフォルダは呼ぶ側が名前つきで言う)。
        func refusalNotice(locale: Locale) -> String? {
            var parts: [String] = []
            if !refusedSecret.isEmpty { parts.append(SmartLibraryTargetAdding.secretRefusedMessage(refusedSecret, locale: locale)) }
            if let message = CollectionStore.refusedRegistrationMessage(refusedRegistrations, locale: locale) {
                parts.append(message)
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
    }

    /// シークレットフォルダそのもの・その中のフォルダは対象にしない(2026-10-04 の監査 X-7)。足してもカタログが中の本を全部外す
    /// (SmartLibraryCatalog。シークレットフォルダの本は記録しない)ので、以前は「追加しました」と出るのに一冊も並ばなかった。
    /// 親フォルダを足して中のシークレットフォルダの本だけが外れるのは決定 9 どおりなので、ここでは断らない。判定はパスだけ。
    static func isRefusedAsSecret(_ folder: URL) -> Bool {
        SecretFolderStore.isSecretAppWide(folder)
    }

    /// シークレットフォルダなので足さなかったときの知らせの文。
    static func secretRefusedMessage(_ refused: [URL], locale: Locale) -> String {
        refused.count == 1
            ? String(format: String(localized: "“%@” is in a secret folder, so it wasn’t added to the smart library.", language: locale),
                     // 名前はパスの文字列から(`displayName(atPath:)` はファイルに触る ―― メインで、応答しない共有の上の
                     // シークレットフォルダなら止まる。2026-10-05 の監査 A1-5。フォルダの名前なので拡張子を隠す違いも無い)。
                     refused[0].lastPathComponent)
            : String(format: String(localized: "%lld folders are in secret folders, so they weren’t added to the smart library.",
                                    language: locale), refused.count)
    }

    /// 本(画像フォルダ・章のフォルダ)でないフォルダだけを対象フォルダに足す。本かどうかは `FileIO` の上で調べる
    /// (ShelfFolderResolver.isSingleBookFolder)。調べている間にスマートライブラリ機能を OFF にされたら足さない(nil)。
    /// 読む権限は FolderAccessStore に一本化(スマートライブラリの「フォルダを追加…」と同じ)。
    static func add(
        _ folders: [URL], store: SmartLibraryStore, folderAccess: FolderAccessStore?,
        isFeatureEnabled: @escaping @MainActor () -> Bool
    ) async -> Result? {
        // 登録の確かめ(段 5): 実体のパスにし、リンク・エイリアス・ゴミ箱の中は断る。以下の照合は実体のパスで。
        let prepared = await FileRecordStore.prepareFolderSettings(folders, registeringIn: store.fileRecords)
        let unlisted = prepared.accepted.filter { !store.containsFolder(path: $0.path) }
        let refusedSecret = unlisted.filter { SecretFolderStore.isSecretAppWide(path: $0.path) }.map(\.url)
        let candidates = unlisted.filter { !SecretFolderStore.isSecretAppWide(path: $0.path) }
        let isBook = await FileIO.perform {
            candidates.map { ShelfFolderResolver.isSingleBookFolder(URL(filePath: $0.path, directoryHint: .isDirectory)) }
        }
        guard isFeatureEnabled() else { return nil }
        var added: [URL] = []
        var refused: [URL] = []
        for (candidate, book) in zip(candidates, isBook) {
            if book {
                refused.append(candidate.url)
            } else {
                // 読む許可は渡された URL で(パネル・ドロップの許可はその URL に付く)。
                // 登録の確かめは上の `prepareFolderSettings` で通っている(断られた物は `candidates` に無い)。
                _ = await folderAccess?.add(url: candidate.url)
                // 許可の確かめを待つ間に機能が切られたら、もう書かない(CLAUDE.md「await の後で旗を確かめ直す」)。
                guard isFeatureEnabled() else { break }
                store.addFolder(path: candidate.path)
                added.append(candidate.url)
            }
        }
        return Result(added: added, refusedBooks: refused, refusedSecret: refusedSecret,
                      refusedRegistrations: prepared.refused)
    }

    /// 足したときの知らせの文。
    static func addedMessage(_ added: [URL], locale: Locale) -> String {
        added.count == 1
            ? String(format: String(localized: "Added “%@” to the smart library’s target folders", language: locale),
                     // 名前はパスの文字列から(`displayName(atPath:)` はファイルに触る ―― 上の `secretRefusedMessage` と同じ理由。
                     // 2026-10-11 の規約監査)。違いは、「書類」「ピクチャ」など Finder の訳した名前ではなくフォルダの実名を出すこと。
                     added[0].lastPathComponent)
            : String(format: String(localized: "Added %lld folders to the smart library’s target folders", language: locale),
                     added.count)
    }
}

// MARK: - このアプリケーションで開く(ホームの本)

@MainActor
enum HomeBookOpenWith {
    /// 選んだアプリで本を開く。`scoped` なら(コレクションの本はブックマークで許可を持つ)スコープを開けたまま渡し、
    /// アプリが受け取り終えてから閉じる。失敗はアラートで知らせる(アプリの起動を待つ間に画面が消えていてもよいように、
    /// ビューの状態は使わない)。
    static func open(_ url: URL, withApplicationAt application: URL, scoped: Bool, locale: Locale) {
        let didStartAccessing = scoped && url.startAccessingSecurityScopedResource()
        Task { @MainActor in
            defer { if didStartAccessing { url.stopAccessingSecurityScopedResource() } }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: configuration)
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = OpenWithApplications.failureTitle(application: application, locale: locale)
                alert.informativeText = error.localizedDescription
                // ボタンを足さないと AppKit が OS の言語の「OK」を付ける(表示言語の設定に従わない)。
                alert.addButton(withTitle: String(localized: "OK", language: locale))
                WindowSheet.begin(alert, for: NSApp.keyWindow ?? NSApp.mainWindow) { _ in }
            }
        }
    }

    /// 本のパスの名前だけで候補を引く(ディスクに触らない。本は書庫・PDF・EPUB のファイルか、画像のフォルダ)。
    static func applications(forBookAt path: String) -> [OpenWithApplications.Application] {
        let name = (path as NSString).lastPathComponent
        let isFile = isArchiveFile(name) || isPDFFile(name) || isEpubFile(name)
        // `URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する(2026-10-11 の規約監査)。向きは名前で決めたものを渡す。
        return OpenWithApplications.shared.applications(
            for: URL(filePath: path, directoryHint: isFile ? .notDirectory : .isDirectory), isDirectory: !isFile, isPackage: false
        )
    }
}

// MARK: - 本の書き出し(ホームの本)

/// ホームの本の「本の書き出し」のシートの頼み(ファイルブラウザの FileBrowserBookSheet.Export と同じ材料)。
struct HomeBookExportRequest: Identifiable {
    let id = UUID()
    let export: FileBrowserBookSheet.Export
}

extension FileBrowserBookSheet.Export {
    /// 本を開かずに書き出すシートの材料。保存先の決め方はビューアの右クリックと同じ(ViewerView.startOpenBookExport):
    /// 環境設定「レイアウト」で決めてあれば何も尋ねず、決めていなければ先にフォルダを選んでもらう(やめたら nil)。
    /// フォルダの選択は操作されたウインドウのシート(WindowSheet)なので async ―― 選んでいる間にほかのウインドウは動く。
    ///
    /// - Parameters:
    ///   - url: 本の実体(コレクションの本ならブックマークから解決した URL ―― 書き出しがスコープを開けて読む)。
    ///   - bookID: 保存データの鍵(本のパス)。
    ///   - usesPageListCache: ページ一覧のディスクキャッシュを読み書きするか。**シークレットウインドウでは false**
    ///     (BookExportViewModel.usesPageListCache)。既定値を置かない ―― 呼ぶ側に必ず決めさせる。
    @MainActor
    static func make(
        url: URL, bookID: String, isDirectory: Bool, format: BookExportFormat, preferences: AppPreferences,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore,
        readingStates: ReadingStateStore, collectionStore: CollectionStore? = nil, usesPageListCache: Bool
    ) async -> FileBrowserBookSheet.Export? {
        let destination: OpenBookExportSheet.Destination
        let asks: Bool
        if preferences.bookExportDestinationMode(for: format) == .fixedFolder, let fixed = await format.fixedFolder.lastFolder(records: layoutStore.fileRecords) {
            destination = .init(url: fixed, isSecurityScoped: true)
            asks = false
        } else {
            guard let chosen = await ExportDestinationPanel.present(
                for: format, startingAt: nil, locale: preferences.effectiveLocale
            ) else { return nil }
            destination = .init(url: chosen, isSecurityScoped: false)
            asks = true
        }
        let viewModel = format.makeExportViewModel(
            bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
            readingStates: readingStates, preferences: preferences, collectionStore: collectionStore, loadsEligibleRows: false
        )
        viewModel.usesPageListCache = usesPageListCache
        let book = MangaBook(
            id: bookID, title: CollectionStore.itemTitle(for: url, isDirectory: isDirectory), sourceURL: url, pages: []
        )
        return .init(format: format, viewModel: viewModel, book: book, destination: destination, asksBeforeExporting: asks)
    }
}

extension View {
    /// 「本の書き出し」のシート(ファイルブラウザの右クリックと同じ OpenBookExportSheet)。
    func homeBookExportSheet(_ request: Binding<HomeBookExportRequest?>, allowsCoverSelection: Bool) -> some View {
        sheet(item: request) { shown in
            let export = shown.export
            OpenBookExportSheet(
                viewModel: export.viewModel,
                format: export.format,
                book: export.book,
                // 本を開いていない。DBに無い項目は3つの書き出しウインドウと同じく既定値。
                displayState: nil,
                initialDestination: export.destination,
                asksBeforeExporting: export.asksBeforeExporting,
                // カバーの指定はDBに残るので、シークレットウインドウでは選ばせない(ビューアの右クリックと同じ)。
                allowsCoverSelection: allowsCoverSelection
            ) { _ in
                request.wrappedValue = nil
            }
            // シートが畳まれたら(本を開いてホームが外れた・書き出しの途中で消えた)書き出しも止める(2026-10-04 の監査 TW-6)。
            // 終えて閉じたときに呼んでも何もしない。ウインドウごと閉じたときにここが来ないことがあるので、作った側が
            // `AppState.trackHomeBookExport`でウインドウの willClose からも取り消せるようにしてある。
            .onDisappear { export.viewModel.cancel() }
        }
    }
}

/// 「本の書き出し」のサブメニュー(SwiftUI の右クリック用。ファイルブラウザ・ビューアの右クリックと同じ 3 形式)。
struct BookExportMenu: View {
    var isEnabled = true
    let start: @MainActor (BookExportFormat) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let title = String(localized: "Export Book", language: locale)
        if isEnabled {
            Menu(title) {
                ForEach(BookExportFormat.allCases) { format in
                    Button(format.menuTitleKey) { start(format) }
                }
            }
        } else {
            FileBrowserDisabledSubmenu(title: title)
        }
    }
}

extension BookExportFormat {
    /// 「本の書き出し」のサブメニューの中身(AppKit の右クリック用)。
    @MainActor
    static func menuNodes(locale: Locale, start: @escaping @MainActor (BookExportFormat) -> Void) -> [FileBrowserMenuNode] {
        allCases.map { format in
            .item(
                title: String(localized: format.menuTitleResource, language: locale), image: nil, isEnabled: true,
                action: { start(format) }
            )
        }
    }
}

/// ホームの本(コレクション・スマートライブラリ)が開けないときのアラートの題(2026-10-24、Finder に揃えた)。
///
/// Finder のエイリアスの元が見つからないときと同じく、**題 1 文で本の名前と理由を言う**(本文は付けない ―― ダイアログの作法、
/// docs/09)。ボリュームが無いときは Finder の「“…”のボリュームが見つかりません。」、元が無いときは「“…”は、オリジナルの項目が
/// 見つからなかったため開けません。」をそのまま使う。
enum BookNotFoundText {
    enum Reason {
        /// ボリュームが付いていない(外しているだけ。消えたと読ませない)。
        case volumeNotConnected
        /// 場所を読めない(アクセス権が外れた・今は読めない)。実体はまだあるかもしれない。
        case unreadable
        /// 付いているボリュームに実体が無い。
        case missing
    }

    static func title(name: String, reason: Reason, locale: Locale) -> String {
        switch reason {
        case .volumeNotConnected:
            String(format: String(localized: "The volume for “%@” can’t be found.", language: locale), name)
        case .unreadable:
            String(format: String(localized: "“%@” can’t be opened because its location can’t be read.", language: locale), name)
        case .missing:
            String(format: String(localized: "“%@” can’t be opened because the original item can’t be found.", language: locale), name)
        }
    }
}
