import AppKit
import SwiftUI

// ある機能の画面から別の機能を操作する項目の共通部品(2026-09-23、利用者の指示「機能間の横串」)。
//
// ■ 相手の機能が OFF のとき
// 項目は**出さない**(淡色で残さない ―― 機能そのものが無い。ファイルブラウザの右クリックのコレクションの群と同じ)。出すかどうかは
// 呼び出し側が環境設定で決め、ここの入り口も同じ設定を見て断る。await を挟むものは、戻ってからもう一度見る
// (待っている間に OFF にされたら何もしない。.claude/plans/feature-toggle-audit.md の 2026-09-23 の表)。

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

    /// 後から現れた画面が拾ってよい新しさか。
    var isFresh: Bool { Date().timeIntervalSince(postedAt) < 5 }
}

// MARK: - コレクションへ本を足す・コレクションを作る(どの画面も)

/// 足す・作るのに要るもの。アプリで 1 つのストアを**購読せずに**持つ(CollectionStore は表紙の抽出のたびに知らせるので、
/// `@EnvironmentObject` で持つと、サイドパネルの行やビューアがそのたびに組み直される)。QooViewerApp がシーンに入れる。
struct CollectionAddingContext {
    weak var collectionStore: CollectionStore?
    weak var coverExtractor: CollectionCoverExtractor?
    weak var preferences: AppPreferences?

    /// ライブラリ機能が ON か。
    @MainActor
    var isLibraryFeatureEnabled: Bool { preferences?.libraryFeatureEnabled ?? false }

    /// 知らせの文の言語。
    @MainActor
    var locale: Locale { preferences?.effectiveLocale ?? .autoupdatingCurrent }

    /// 渡されたもの(落とした・選んだファイルやフォルダ)を、本・棚・本でないものに分ける。棚の中はホームと同じ順に並べる。
    ///
    /// - Returns: 待つのを中止した・待つ間にライブラリ機能が OFF になったら nil(OFF の間はコレクションの行に触らない ―― AppStores.init)。
    @MainActor
    func classify(_ urls: [URL], in opening: @autoclosure () -> BookOpening?) async -> [CollectionDropClassifier.Item]? {
        guard isLibraryFeatureEnabled else { return nil }
        let order = preferences?.siblingBookOrder ?? .byName
        return await BookOpening.waitToOpen(in: opening(), .adding, isEnabled: { isLibraryFeatureEnabled }) {
            await CollectionDropClassifier.classify(urls, order: order)
        }
    }

    /// 渡されたものを調べ、中の本(棚はその中の本)を今あるコレクションへ足して、結果と、足さなかったものを知らせる
    /// (左ペインのコレクションへのドロップ・ファイルブラウザの「コレクションに登録」)。
    ///
    /// - Parameter reportNoBooks: 本が 1 つも無かったときの知らせ方。nil なら `report` へ文で渡す。
    /// - Returns: 登録の Task(テストのための口)。ライブラリ機能が OFF なら nil。
    @MainActor
    @discardableResult
    func add(
        foundIn urls: [URL], to collectionID: UUID, in opening: BookOpening?,
        reportNoBooks: (@MainActor @Sendable () -> Void)? = nil, report: @escaping @MainActor @Sendable (String) -> Void
    ) -> Task<Void, Never>? {
        guard isLibraryFeatureEnabled, !urls.isEmpty else { return nil }
        let locale = locale
        // フォルダと同期しているコレクションなら、渡されたものを調べる前に断る(4 回目のコードレビュー: 以前は NAS の大きな
        // フォルダを全部読んでから断っていた)。待つ間に同期を ON にされた場合は `CollectionBookAdding.place` が断る。
        if let target = collectionStore?.collection(withID: collectionID), target.isSynced {
            report(CollectionStore.syncedAddRefusal(collectionName: target.name, locale: locale))
            return nil
        }
        let context = self
        return RunningWorkRegistry.start(.save) { [weak opening] in
            guard let classified = await context.classify(urls, in: opening) else { return }
            let books = CollectionDropClassifier.booksToAdd(from: classified)
            guard !books.isEmpty else {
                return WelcomeDropHandling.reportRefusal(of: classified, locale: locale, reportNoBooks: reportNoBooks, report: report)
            }
            guard let result = await CollectionBookAdding.add(
                books, to: collectionID, in: opening, notResponding: CollectionDropClassifier.notResponding(in: classified),
                context: context
            ) else { return }
            var message = result.message(locale: locale)
            let skipped = WelcomeDropHandling.ignoredCount(in: classified)
            if skipped > 0, result.requestedCount > 0 { message += " " + WelcomeDropHandling.skippedMessage(skipped, locale: locale) }
            report(message)
        }
    }

    /// 本(1 冊ずつの本の URL)をコレクションへ登録し、結果の文を `report` へ渡す。
    ///
    /// - Returns: 登録の Task(テストのための口)。ライブラリ機能が OFF なら nil。
    /// - Parameter opening: 待つ間の札を出す窓(メタデータの編集のように、自分の待ちの表示を持つ窓は nil)。
    /// - Parameter decidedNotSecret: 開いた時点でシークレットフォルダの外と決まっている本のパス(ビューアに表示中の本。
    ///   CollectionStore.makePendingItems のコメント。監査 X-8)。
    @MainActor
    @discardableResult
    func add(
        _ books: [URL], to collectionID: UUID, in opening: BookOpening?, decidedNotSecret: Set<String> = [],
        report: @escaping @MainActor @Sendable (String) -> Void
    ) -> Task<Void, Never>? {
        guard isLibraryFeatureEnabled, !books.isEmpty else { return nil }
        let locale = locale
        let context = self
        return RunningWorkRegistry.start(.save) { [weak opening] in
            guard let result = await CollectionBookAdding.add(
                books, to: collectionID, in: opening, context: context, decidedNotSecret: decidedNotSecret
            ) else { return }
            report(result.message(locale: locale))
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
/// **閉包は本の URL と `report` だけを持つ**(ビューアの右クリックでも ViewerView を捕まえない。.claude/rules/windows-and-leaks.md の ViewerActionRelay の件)。
struct AddToCollectionMenu: View {
    let books: [URL]
    /// 待つ間の札を出す窓。
    weak var opening: BookOpening?
    var isEnabled = true
    /// 本がビューアに表示中の本で、シークレットフォルダかどうかが開いた時点で決まっている(外と決まった)とき true
    /// (CollectionStore.makePendingItems の decidedNotSecret。2026-10-04 の監査 X-8)。
    var booksAreDecidedNotSecret = false
    let report: @MainActor @Sendable (String) -> Void

    @EnvironmentObject private var directory: HomeMenuDirectoryStore
    @Environment(\.collectionAdding) private var adding
    @Environment(\.locale) private var locale

    var body: some View {
        let isEnabled = isEnabled && !books.isEmpty
        let adding = adding
        let books = books
        let opening = opening
        let decidedNotSecret: Set<String> = booksAreDecidedNotSecret ? Set(books.map(\.path)) : []
        let report: @MainActor @Sendable (String) -> Void = report
        MenuNodeItems(nodes: [.submenu(
            title: locale.text("Add to Collection"), isEnabled: isEnabled,
            children: isEnabled ? CollectionMenuLibrary.addMenuNodes(
                for: CollectionMenuLibrary.libraries(from: directory.directory, locale: locale), locale: locale
            ) { [weak opening] collectionID in
                adding.add(books, to: collectionID, in: opening, decidedNotSecret: decidedNotSecret, report: report)
            } : []
        )])
    }
}

// MARK: - 「スマートライブラリの対象に追加」(ファイルブラウザ・サイドパネル・スマートライブラリへのドロップと「フォルダを追加…」)

@MainActor
enum SmartLibraryTargetAdding {
    struct Result {
        /// 足したフォルダ。
        let added: [URL]
        /// 1 冊の本になるフォルダだったので足さなかったもの。
        let refusedBooks: [URL]
        /// シークレットフォルダそのもの・その中だったので足さなかったもの(`isRefusedAsSecret`)。
        var refusedSecret: [URL] = []
        /// 場所が応答しなくて、確かめられなかったもの。
        var notResponding: [URL] = []
        /// 無い・読めないので、足さなかったもの。
        var unusable: [(URL, BookOpenFailure)] = []

        /// もう対象フォルダだったもの(読む許可は付け直した)。
        var alreadyListed: [URL] = []

        // 知らせの名前はパスの文字列から(`displayName(atPath:)` はファイルに触る ―― メインで、応答しない共有の上のフォルダなら止まる。
        // 2026-10-05 の監査 A1-5)。違いは、「書類」「ピクチャ」など Finder の訳した名前ではなくフォルダの実名を出すこと。

        /// 足さなかったフォルダの知らせ(理由ごとに 1 行)。無ければ nil。もう対象だったことは、ほかに言うことが無いときだけ言う。
        /// 本のフォルダを足さないのは、対象フォルダが「本が並んでいる場所」だから(ShelfFolderResolver.isSingleBookFolder)。
        func refusal(locale: Locale) -> String? {
            let parts = [
                refusedBooks.isEmpty ? nil : locale.text(
                    refusedBooks, one: "“%@” is a book, so it can’t be a target folder.",
                    many: "%lld folders are books, so they can’t be target folders."),
                refusedSecret.isEmpty ? nil : locale.text(
                    refusedSecret, one: "“%@” is in a secret folder, so it wasn’t added to the smart library.",
                    many: "%lld folders are in secret folders, so they weren’t added to the smart library."),
                BookOpenFailure.notRespondingMessage(notResponding, locale: locale),
            ].compactMap(\.self) + unusable.map { $1.toast(name: $0.lastPathComponent, locale: locale) }
            guard parts.isEmpty else { return parts.joined(separator: "\n") }
            return added.isEmpty && !alreadyListed.isEmpty
                ? locale.text("Already in the smart library’s target folders.") : nil
        }

        /// 足したフォルダと、足さなかったフォルダの知らせ(対象フォルダの欄が見えていない入り口が出す)。無ければ nil。
        func message(locale: Locale) -> String? {
            guard !added.isEmpty else { return refusal(locale: locale) }
            let done = locale.text(
                added, one: "Added “%@” to the smart library’s target folders",
                many: "Added %lld folders to the smart library’s target folders")
            return [done, refusal(locale: locale)].compactMap(\.self).joined(separator: "\n")
        }
    }

    /// シークレットフォルダそのもの・その中のフォルダは対象にしない(2026-10-04 の監査 X-7)。足してもカタログが中の本を全部外す
    /// (SmartLibraryCatalog。シークレットフォルダの本は記録しない)ので、以前は「追加しました」と出るのに一冊も並ばなかった。
    /// 親フォルダを足して中のシークレットフォルダの本だけが外れるのは決定 9 どおりなので、ここでは断らない。判定はパスだけ。
    static func isRefusedAsSecret(_ folder: URL) -> Bool {
        SecretFolderStore.isSecretAppWide(folder)
    }

    /// 本(画像フォルダ・章のフォルダ)でないフォルダだけを対象フォルダに足す。本かどうかは `FileSystem` の上で調べる
    /// (ShelfFolderResolver.isSingleBookFolder)。調べている間にスマートライブラリ機能を OFF にされたら足さない(nil)。
    /// 読む権限は FolderAccessStore に一本化。もう対象のフォルダにも許可は付け直す(保存データの読み込みで入った、許可の無い対象
    /// フォルダを「フォルダを追加…」で選び直して読めるようにする道)。フォルダでないものは黙って外す。
    /// **対象フォルダを足す入り口はすべてここを通る**(右クリック・サイドパネル・ドロップ・「フォルダを追加…」。2026-12-27)。
    /// - Parameter isChosenInPanel: 「フォルダを追加…」で選んだ。画像フォルダの本が並ぶ本棚は章ごとに分けた 1 冊と見分けが付かないので、
    ///   利用者がパネルで選んだフォルダは、足しても 1 冊も並ばないときだけ断る(数えるのは一覧と同じ `SmartLibraryScanner`)。
    static func add(
        _ folders: [URL], in opening: @escaping @autoclosure () -> BookOpening?, store: SmartLibraryStore, folderAccess: FolderAccessStore?,
        isChosenInPanel: Bool = false, isFeatureEnabled: @escaping @MainActor () -> Bool
    ) async -> Result? {
        return await RunningWorkRegistry.start(.save) {
            let refusedSecret = folders.filter(isRefusedAsSecret)
            let candidates = folders.filter { !isRefusedAsSecret($0) }
            guard let isBook = await BookOpening.waitToOpen(in: opening(), .adding, isEnabled: isFeatureEnabled, {
                var answers = await FileSystem.each(candidates, at: \.path) { url, access in
                    access.info(url, followingLinks: true, [.kind]).map { info -> Bool? in
                        info.kind == .folder ? ShelfFolderResolver.isSingleBookFolder(url, access: access) : nil
                    }
                }
                if isChosenInPanel {
                    for (index, url) in candidates.enumerated() {
                        guard case .success(true?) = answers[index], !store.containsFolder(url) else { continue }
                        let found = await SmartLibraryScanner.scan(roots: [url.path(percentEncoded: false)])
                        answers[index] = found.unansweredRoots.isEmpty ? .success(found.books.isEmpty) : nil
                    }
                }
                return answers
            }) else { return nil }
            var added: [URL] = []
            var listed: [URL] = []
            var refused: [URL] = []
            var notResponding: [URL] = []
            var unusable: [(URL, BookOpenFailure)] = []
            for (url, book) in zip(candidates, isBook) {
                switch book {
                case nil: notResponding.append(url)
                case .failure(let problem): unusable.append((url, problem == .notFound ? .missing : .unreadable))
                case .success(nil): break
                case .success(true?) where !store.containsFolder(url): refused.append(url)
                case .success(.some):
                    await folderAccess?.add(url: url)
                    if store.containsFolder(url) { listed.append(url) } else { added.append(url) }
                }
            }
            // 許可の追加を待つ間に機能が切られていたら足さない(許可は機能のものではないので残す)。
            guard isFeatureEnabled() else { return nil }
            added.forEach { store.addFolder($0) }
            return Result(added: added, refusedBooks: refused, refusedSecret: refusedSecret, notResponding: notResponding, unusable: unusable,
                          alreadyListed: listed)
        }.value
    }
}

// MARK: - このアプリケーションで開く(ホームの本)

@MainActor
enum HomeBookOpenWith {
    /// 選んだアプリで本を開く。失敗はアラートで知らせる(アプリの起動を待つ間に画面が消えていてもよいように、
    /// ビューの状態は使わない)。
    static func open(_ url: URL, withApplicationAt application: URL, locale: Locale) {
        OpenWithApplications.open([url], withApplicationAt: application, locale: locale) { title, message in
            WindowSheet.begin(NSAlert(title, message, .plain(locale.text("OK"))), for: NSApp.keyWindow ?? NSApp.mainWindow) { _ in }
        }
    }

    /// 「このアプリケーションで開く」のサブメニュー(2026-09-14、ユーザー要望。ファイルブラウザの右クリックと同じ中身)。選んだアプリの
    /// 場所を `open` へ渡す。複数選んでいる間は淡色にする(`isEnabled`。ほかの 1 冊向けの項目と同じ)。
    ///
    /// **候補は本のパスの名前だけで引く**(SwiftUI の `.contextMenu` の中身はセルの本体評価の一部として組まれるので、ここでディスクに
    /// 触らない。BookOpenContextMenuItems の型コメント)。種別は名前から決める(`BookFileName.looksLikeFolderBook`)。
    static func menuNode(
        forBookAt path: String, isEnabled: Bool, locale: Locale, open: @escaping @MainActor (URL) -> Void
    ) -> MenuNode {
        guard isEnabled else { return .submenu(title: locale.text("Open With"), isEnabled: false, children: []) }
        let isFolder = BookFileName.looksLikeFolderBook(path)
        // `URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する(2026-10-11 の規約監査)。向きは名前で決めたものを渡す。
        let applications = OpenWithApplications.shared.applications(
            for: URL(filePath: path, directoryHint: isFolder ? .isDirectory : .notDirectory), isDirectory: isFolder, isPackage: false
        )
        return .submenu(title: locale.text("Open With"), children: OpenWithApplications.shared.menuNodes(
            for: applications, locale: locale, open: open,
            chooseOther: { OpenWithApplications.chooseApplication(locale: locale, itemNames: [BookFileName.fileName(forBookID: path)], then: open) }
        ))
    }
}

// MARK: - 本の書き出し(ホームの本)

/// 「本の書き出し」のサブメニュー(SwiftUI の右クリック用。ファイルブラウザ・ビューアの右クリックと同じ 3 形式)。
struct BookExportMenu: View {
    let isEnabled: Bool
    let start: @MainActor (BookExportFormat) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        MenuNodeItems(nodes: [.submenu(
            title: locale.text("Export Book"), isEnabled: isEnabled, children: BookExportFormat.menuNodes(locale: locale) { start($0) }
        )])
    }
}

extension BookExportFormat {
    /// 「本の書き出し」のサブメニューの中身。
    @MainActor
    static func menuNodes(locale: Locale, start: @escaping @MainActor (BookExportFormat) -> Void) -> [MenuNode] {
        allCases.map { format in .item(title: locale.text(format.menuTitle)) { start(format) } }
    }
}
