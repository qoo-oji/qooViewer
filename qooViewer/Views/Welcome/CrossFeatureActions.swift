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
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let context = self
        return Task { @MainActor [weak opening] in
            guard let result = await CollectionBookAdding.add(
                books, to: collectionID, in: opening, collectionStore: context.collectionStore,
                coverExtractor: context.coverExtractor, decidedNotSecret: decidedNotSecret, locale: locale,
                isStillEnabled: { context.isLibraryFeatureEnabled }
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
/// **閉包は本の URL と `report` だけを持つ**(ビューアの右クリックでも ViewerView を捕まえない。CLAUDE.md の ViewerActionRelay の件)。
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
        /// 場所が応答しなくて、確かめられなかったもの。
        var notResponding: [URL] = []
        /// 無い・読めないので、足さなかったもの。
        var unusable: [(URL, BookOpenFailure)] = []

        /// 足さなかったフォルダの知らせ(本だったものは入り口が言う)。無ければ nil。
        func refusal(locale: Locale) -> String? {
            let parts = [
                refusedSecret.isEmpty ? nil : secretRefusedMessage(refusedSecret, locale: locale),
                BookOpenFailure.notRespondingMessage(notResponding, locale: locale),
            ].compactMap(\.self) + unusable.map { $1.message(name: $0.lastPathComponent, locale: locale) }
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
            ? locale.text(
                "“%@” is in a secret folder, so it wasn’t added to the smart library.",
                // 名前はパスの文字列から(`displayName(atPath:)` はファイルに触る ―― メインで、応答しない共有の上の
                     // シークレットフォルダなら止まる。2026-10-05 の監査 A1-5。フォルダの名前なので拡張子を隠す違いも無い)。
                     refused[0].lastPathComponent
            )
            : locale.text("%lld folders are in secret folders, so they weren’t added to the smart library.", refused.count)
    }

    /// 本(画像フォルダ・章のフォルダ)でないフォルダだけを対象フォルダに足す。本かどうかは `FileSystem` の上で調べる
    /// (ShelfFolderResolver.isSingleBookFolder)。調べている間にスマートライブラリ機能を OFF にされたら足さない(nil)。
    /// 読む権限は FolderAccessStore に一本化(スマートライブラリの「フォルダを追加…」と同じ)。フォルダでないものは黙って外す。
    static func add(
        _ folders: [URL], in opening: @autoclosure () -> BookOpening?, store: SmartLibraryStore, folderAccess: FolderAccessStore?,
        isFeatureEnabled: @escaping @MainActor () -> Bool
    ) async -> Result? {
        let unlisted = folders.filter { !store.containsFolder($0) }
        let refusedSecret = unlisted.filter(isRefusedAsSecret)
        let candidates = unlisted.filter { !isRefusedAsSecret($0) }
        guard let isBook = await BookOpening.waitToOpen(in: opening(), .adding, isEnabled: isFeatureEnabled, {
            await FileSystem.each(candidates, at: \.path) { url, access in
                access.info(url, followingLinks: true, [.kind]).map { info -> Bool? in
                    info.kind == .folder ? ShelfFolderResolver.isSingleBookFolder(url, access: access) : nil
                }
            }
        }) else { return nil }
        var added: [URL] = []
        var refused: [URL] = []
        var notResponding: [URL] = []
        var unusable: [(URL, BookOpenFailure)] = []
        for (url, book) in zip(candidates, isBook) {
            switch book {
            case nil: notResponding.append(url)
            case .failure(let problem): unusable.append((url, problem == .notFound ? .missing : .unreadable))
            case .success(nil): break
            case .success(true?): refused.append(url)
            case .success(false?):
                await folderAccess?.add(url: url)
                added.append(url)
            }
        }
        // 許可の追加を待つ間に機能が切られていたら足さない(許可は機能のものではないので残す)。
        guard isFeatureEnabled() else { return nil }
        added.forEach { store.addFolder($0) }
        return Result(added: added, refusedBooks: refused, refusedSecret: refusedSecret, notResponding: notResponding, unusable: unusable)
    }

    /// 足したときの知らせの文。
    static func addedMessage(_ added: [URL], locale: Locale) -> String {
        added.count == 1
            ? locale.text(
                "Added “%@” to the smart library’s target folders",
                // 名前はパスの文字列から(`displayName(atPath:)` はファイルに触る ―― 上の `secretRefusedMessage` と同じ理由。
                     // 2026-10-11 の規約監査)。違いは、「書類」「ピクチャ」など Finder の訳した名前ではなくフォルダの実名を出すこと。
                     added[0].lastPathComponent
            )
            : locale.text("Added %lld folders to the smart library’s target folders", added.count)
    }
}

// MARK: - このアプリケーションで開く(ホームの本)

@MainActor
enum HomeBookOpenWith {
    /// 選んだアプリで本を開く。`scoped` なら(コレクションの本はブックマークで許可を持つ)スコープを開けたまま渡し、
    /// アプリが受け取り終えてから閉じる。失敗はアラートで知らせる(アプリの起動を待つ間に画面が消えていてもよいように、
    /// ビューの状態は使わない)。
    static func open(_ url: URL, withApplicationAt application: URL, scoped: Bool, locale: Locale) {
        let scope = scoped ? FileSystem.beginAccess(url) : nil
        Task { @MainActor in
            defer { scope?.end() }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: configuration)
            } catch {
                let alert = NSAlert(
                    OpenWithApplications.failureTitle(application: application, locale: locale), error.localizedDescription,
                    .plain(locale.text("OK")))
                WindowSheet.begin(alert, for: NSApp.keyWindow ?? NSApp.mainWindow) { _ in }
            }
        }
    }

    /// 「このアプリケーションで開く」のサブメニュー(2026-09-14、ユーザー要望。ファイルブラウザの右クリックと同じ中身)。選んだアプリの
    /// 場所を `open` へ渡す。複数選んでいる間は淡色にする(`isEnabled`。ほかの 1 冊向けの項目と同じ)。
    ///
    /// **候補は本のパスの名前だけで引く**(SwiftUI の `.contextMenu` の中身はセルの本体評価の一部として組まれるので、ここでディスクに
    /// 触らない。BookOpenContextMenuItems の型コメント)。本は書庫・PDF・EPUB のファイルか、画像のフォルダのどちらか。
    static func menuNode(
        forBookAt path: String, isEnabled: Bool, locale: Locale, open: @escaping @MainActor (URL) -> Void
    ) -> MenuNode {
        guard isEnabled else { return .submenu(title: locale.text("Open With"), isEnabled: false, children: []) }
        let name = (path as NSString).lastPathComponent
        let isFile = isArchiveFile(name) || isPDFFile(name) || isEpubFile(name)
        // `URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する(2026-10-11 の規約監査)。向きは名前で決めたものを渡す。
        let applications = OpenWithApplications.shared.applications(
            for: URL(filePath: path, directoryHint: isFile ? .notDirectory : .isDirectory), isDirectory: !isFile, isPackage: false
        )
        return .submenu(title: locale.text("Open With"), children: OpenWithApplications.shared.menuNodes(
            for: applications, locale: locale, open: open,
            chooseOther: { OpenWithApplications.chooseApplication(locale: locale, itemNames: [name], then: open) }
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
