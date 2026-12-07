import AppKit
import SwiftData
import SwiftUI

/// 環境設定の「シークレットフォルダ」画面(2026-10-03。SecretFolderStore)。
///
/// - フォルダの一覧と、足す・外す(右クリックの「シークレットフォルダに追加」と同じ一覧)。
/// - フォルダごとに、**中に残っている保存データの冊数と履歴の冊数**(足す前にこのアプリが覚えていたもの。シークレットフォルダの本は
///   それを読むが書かない ―― シークレットウインドウと同じ)と、それを消すボタン。
/// - 表示中の外観: 本を表示している間はシークレットウインドウの外観になる。環境設定「シークレットウインドウに固有の外観を適用」が
///   OFF なら見た目は変わらないので、その旨と外観の画面への道を置く(利用者の決定 2026-10-03: 設定に従う)。
///
/// 以前の「メタデータの登録の対象外のフォルダ」(メタデータの編集ウインドウのツールバーのシート)を作り直したもの。メタデータに
/// 限らないので、メタデータの編集ウインドウから切り離してここへ置いた(docs/plans/secret-folder-plan.md の決定 11)。
/// 説明文は画面に出さず、ボタンのホバーに置く(環境設定全体の方針。AccessPermissionsSettingsView のコメント)。
struct SecretFolderSettingsView: View {
    @EnvironmentObject private var secretFolders: SecretFolderStore
    @EnvironmentObject private var preferences: AppPreferences
    @EnvironmentObject private var recentFiles: RecentFilesStore
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 見つからないシークレットフォルダ(段 5。印と「場所を指定…」)。
    @EnvironmentObject private var missingFolders: MissingFolderSettings
    /// 読書位置の窓口(2026-12-08、段 2 ―― 以前は読書位置のためだけに `@Environment(\.modelContext)` を読んでいた)。
    @EnvironmentObject private var readingStates: ReadingStateStore
    @Environment(\.locale) private var locale

    /// フォルダごとの、保存データのある本(数え直すのは画面が出たとき・一覧が変わったとき・消したとき。描くたびには数えない)。
    @State private var savedBookIDsByFolder: [String: [String]] = [:]
    /// 知らせを受けて待っている数え直し(`scheduleRecount`)。
    @State private var recountTask: Task<Void, Never>?
    /// 環境設定のウインドウが出ているか(`auxiliaryWindowPresence`)。閉じている間は知らせで数え直さず、出たときに 1 回数え直す
    /// (2026-10-05 の効率の監査 C15。Settings シーンは閉じてもビューを保つ ―― FB21393010 ―― ので、この画面のまま閉じると、
    /// 本を開くたびのメタデータの書き込みなどで、見えない画面が全部の保存データを集め直していた)。
    @State private var isWindowShown = true
    @State private var recountsWhenShown = false
    /// 削除を確かめているフォルダ。
    @State private var deleting: String?

    var body: some View {
        SettingsPaneContainer {
            Section {
                if secretFolders.folders.isEmpty {
                    Text("No secret folders yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(secretFolders.folders, id: \.self) { path in
                        row(for: path)
                    }
                }
                Button("Add Folder…") { addFolders() }
                    .help("Books in a secret folder and its subfolders leave no history, saved data or metadata, wherever they are opened from. While such a book is shown, its window looks like a private window.")
            } header: {
                Text("Secret Folders")
            }

            // 開き方(2026-10-03、利用者の要望)。既定 OFF ―― OFF なら、ノーマルの窓がその本を表示している間だけシークレットの見た目になる。
            Section {
                SettingsToggle(
                    "Always Open in a Private Window",
                    isOn: $preferences.secretFolderBooksOpenPrivately,
                    help: "Books in secret folders opened from a normal window open in a private window instead, wherever they are opened from. The normal window keeps what it shows. When off, a normal window looks like a private window only while it shows such a book."
                )
                SettingsPicker(
                    "Open In",
                    selection: $preferences.secretFolderPrivatePlacement,
                    help: "Where to open the book. As a Tab and In Place of the Book use the frontmost private window (In Place of the Book closes the book it shows); without one, a new private window opens."
                )
                .disabled(!preferences.secretFolderBooksOpenPrivately)
            } header: {
                Text("Opening")
            }

            Section {
                LabeledContent("Appearance") {
                    HStack(spacing: 8) {
                        Text(preferences.privateWindowsUseOwnAppearance
                             ? "Private window appearance" : "Same as normal windows")
                            .foregroundStyle(.secondary)
                            // 省略させない(実機で「シークレットウインド…」と切れた。2026-10-03)。
                            .fixedSize()
                        Button("Appearance Settings…") {
                            SettingsNavigator.shared.preparePane(.appearance)
                        }
                    }
                }
                .help("While a book in a secret folder is shown, its window uses the appearance of private windows. Unless private windows have their own appearance (Settings ▸ Appearance), only the private window mark in the title tells them apart.")
            } header: {
                Text("While a Book in a Secret Folder Is Shown")
            }

            SettingsResetSection(
                help: "Restores the opening settings on this page. Your secret folders are not affected."
            ) {
                preferences.resetToDefaults(.secretFolders)
            }
        }
        .onAppear { recount() }
        .onChange(of: secretFolders.folders) { _, _ in recount() }
        // ほかのウインドウで保存データが消えた・増えたら数え直す(2026-10-04 の監査 ST-8。以前は表示したとき・一覧の変化・自分の削除の
        // 後だけで、別の窓で消しても冊数とゴミ箱の淡色が古いままだった)。
        //
        // 知らせからの数え直しはまとめる(2026-10-05 の監査 A4-F3)。数え直しは全部の保存データを集めてフォルダごとに絞るメインの仕事で、
        // 保存データの読み込みは本ごとに知らせを 2 つずつ出すので、この画面を出したままだと「本の数 × 知っている本の数」になった。
        .onReceive(NotificationCenter.default.publisher(for: .bookmarksDidChange)) { _ in scheduleRecount() }
        .onReceive(NotificationCenter.default.publisher(for: .layoutDataDidChange)) { _ in scheduleRecount() }
        .onReceive(NotificationCenter.default.publisher(for: .bookMetadataDidChange)) { _ in scheduleRecount() }
        .onReceive(NotificationCenter.default.publisher(for: .collectionsDidChange)) { note in
            // 表紙の抽出・実在の確かめの知らせは保存データの増減ではない(CollectionStore を購読しないのと同じ理由で数え直さない)。
            if note.userInfo?[Notification.Name.collectionsDidChangeIsCoverResultKey] as? Bool == true { return }
            scheduleRecount()
        }
        .onDisappear {
            recountTask?.cancel()
            recountTask = nil
        }
        .auxiliaryWindowPresence { isShown in
            isWindowShown = isShown
            if isShown, recountsWhenShown {
                recountsWhenShown = false
                recount()
            }
        }
        // 履歴は数え直さずに描くたびに見る(件数は環境設定の保持件数まで)。
        .alert(
            "Delete the saved data and history of the books in this folder?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Cancel", role: .cancel) { deleting = nil }
            Button("Delete", role: .destructive) {
                if let deleting { deleteData(in: deleting) }
                deleting = nil
            }
        } message: {
            Text(verbatim: deletionMessage)
        }
    }

    /// 確認の文。**開いている本は消さない**(deleteData)ので、消す冊数からは外し、外した冊数を添えて「閉じてから」と言う
    /// (2026-10-04 の監査 ST-8。以前は開いている本も数えた冊数を出し、実際にはそれより少なく消して何も言わなかった)。
    private var deletionMessage: String {
        guard let deleting else { return "" }
        let open = openSavedBookCount(in: deleting)
        let found = counts(in: deleting)
        let message = "The saved data of %1$lld books and %2$lld books in the history are deleted. The books themselves are not deleted. This can't be undone."
            .ui(found.saved - open, found.history)
        guard open > 0 else { return message }
        return message + "\n\n" + (open == 1
            ? "1 book is open in a viewer, so its saved data is kept. Close it first to delete it.".ui
            : "%lld books are open in a viewer, so their saved data is kept. Close them first to delete it.".ui(open))
    }

    /// 保存データのある本のうち、いまビューアで開いている冊数(deleteData が見送る本)。
    private func openSavedBookCount(in folder: String) -> Int {
        let openBookIDs = ViewerViewModel.openBookIDs
        return (savedBookIDsByFolder[folder] ?? []).filter { openBookIDs.contains($0) }.count
    }

    private func row(for path: String) -> some View {
        let found = counts(in: path)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            // 見つからないフォルダは印(押すと「場所を指定…」)。段 5。見つからない間は、中の本は記録を残す側になる。
            if missingFolders.isMissing(path) {
                MissingFolderMark(path: path, fileRecords: secretFolders.fileRecords)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (path as NSString).lastPathComponent.isEmpty ? path : (path as NSString).lastPathComponent)
                Text(verbatim: path)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                if found.saved > 0 || found.history > 0 {
                    Text(verbatim: "Saved data remains for %1$lld books, and the history has %2$lld books.".ui(found.saved, found.history))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                // 確認の冊数は押した時点の値で(ST-8)。
                recount()
                deleting = path
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .disabled(found.saved == 0 && found.history == 0)
            .help("Delete the Saved Data and History of the Books in This Folder…")
            .accessibilityLabel(Text("Delete the Saved Data and History of the Books in This Folder…"))

            Button {
                secretFolders.remove(path)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.plain)
            .help("Remove from Secret Folders")
            .accessibilityLabel(Text("Remove from Secret Folders"))
        }
        .padding(.vertical, 2)
    }

    // MARK: - 数える・消す

    private func counts(in folder: String) -> (saved: Int, history: Int) {
        (savedBookIDsByFolder[folder]?.count ?? 0, historyEntries(in: folder).count)
    }

    private func historyEntries(in folder: String) -> [RecentFilesStore.Entry] {
        let secret = SecretFolderStore.Matcher([folder])
        return recentFiles.entries.filter { secret.contains(path: $0.path) }
    }

    /// 知らせが続く間は待ち、止んでから 1 度だけ数え直す(上の `.onReceive` のコメント)。
    private func scheduleRecount() {
        recountTask?.cancel()
        guard isWindowShown else {
            recountTask = nil
            recountsWhenShown = true
            return
        }
        recountTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            recount()
        }
    }

    private func recount() {
        recountTask?.cancel()
        recountTask = nil
        let folders = secretFolders.folders
        guard !folders.isEmpty else {
            savedBookIDsByFolder = [:]
            return
        }
        let known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, readingStates: readingStates
        ))
        var result: [String: [String]] = [:]
        for folder in folders {
            let secret = SecretFolderStore.Matcher([folder])
            result[folder] = known.filter { secret.contains(path: $0) }.sorted()
        }
        savedBookIDsByFolder = result
    }

    /// フォルダの中の本の保存データ(「保存データの削除」ウインドウと同じ一式。BookSavedDataEraser)と履歴を消す。
    /// 開いている本は見送る(ビューアが行を握っている。BookRecordRelocator.excludingOpenBooks と同じ考え方)。
    private func deleteData(in folder: String) {
        let openBookIDs = ViewerViewModel.openBookIDs
        let bookIDs = (savedBookIDsByFolder[folder] ?? []).filter { !openBookIDs.contains($0) }
        BookSavedDataEraser(
            collectionStore: collectionStore, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, readingStates: readingStates
        ).deleteAllData(forBookIDs: bookIDs)
        recentFiles.remove(historyEntries(in: folder))
        recount()
    }

    private func addFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = String(localized: "Add", language: locale)
        panel.message = String(
            localized: "Choose folders whose books should leave no history, saved data or metadata.", language: locale
        )
        // 読む権限は要らない(パスで比べるだけ)ので、FolderAccessStore には足さない。
        // 登録の確かめを通して実体のパスで足す(段 5)。リンク・エイリアス・ゴミ箱の中は足さずに理由を知らせる。
        WindowSheet.beginChoosing(panel) { [secretFolders, locale] urls in
            guard let urls else { return }
            Task { @MainActor in
                let refused = await secretFolders.addFolders(urls)
                guard let message = CollectionStore.refusedRegistrationMessage(refused, locale: locale) else { return }
                let alert = NSAlert()
                // 1 つだけ選んで断ったときは、題を項目の名前つきの 1 文にする(docs/09。2026-12-07、同定の外の点検表)。いくつも選んだときは
                // どれを断ったかを返さない口なので、件数の文のまま。
                if urls.count == 1, let only = refused.first {
                    alert.messageText = FileRegistration.refusalTitle(only, name: urls[0].lastPathComponent, locale: locale)
                } else {
                    alert.messageText = message
                }
                alert.addButton(withTitle: String(localized: "OK", language: locale))
                WindowSheet.begin(alert) { _ in }
            }
        }
    }
}
