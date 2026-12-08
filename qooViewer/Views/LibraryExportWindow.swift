import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// 設計コンセプト6.2節: エクスポート用の独立ウインドウ。ブックマーク・ページ
/// レイアウト設定などのうち書き出す種類をチェックボックスで選び、NSSavePanelで保存先を選ぶ。
/// 「ブックマーク・レイアウトの編集」ウインドウと同じく、本を今開いているかどうかに関わらず
/// メニューバーの「ファイル」メニューからいつでも開ける独立ウインドウとして実装している。
struct LibraryExportWindow: View {
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @Environment(MetadataRulesStore.self) private var metadataRulesStore
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var preferences: AppPreferences
    // 2026-09-23: 本ごとのデータ以外(読書位置・スマートライブラリ・ファイルブラウザ・環境設定)。
    @EnvironmentObject private var smartLibraryStore: SmartLibraryStore
    @EnvironmentObject private var favoriteLocations: FavoriteLocationStore
    @EnvironmentObject private var autoRenameStore: AutoRenameStore
    @EnvironmentObject private var keyBindingStore: KeyBindingStore
    @EnvironmentObject private var secretFolderStore: SecretFolderStore
    /// 読書位置(`BookReadingState`)を読むための、アプリ全体で 1 つの `ModelContext`。
    /// 読書位置の窓口(2026-12-08、段 2 ―― 以前は読書位置のためだけに `@Environment(\.modelContext)` を読んでいた)。
    @EnvironmentObject private var readingStates: ReadingStateStore
    @Environment(\.dismiss) private var dismiss

    // 開いたときのチェックは `ExportSelection.windowDefault`(2026-12-08、段 5g で既定をそこへ 1 つにまとめた ―― 既定の理由もそこ)。
    @State private var includeBookmarks = LibraryImportExportService.ExportSelection.windowDefault.includeBookmarks
    @State private var includeLayouts = LibraryImportExportService.ExportSelection.windowDefault.includeLayouts
    @State private var includeMetadata = LibraryImportExportService.ExportSelection.windowDefault.includeMetadata
    /// メタデータの規則(qooMeta。アプリ全体の設定。2026-09-21 までは「フォーマット定義」)は、本ごとのデータとは
    /// 性質が違ううえ、取り込み側の設定を丸ごと置き換えるものになるため、既定ではチェックを外しておく。
    @State private var includeMetadataRules = LibraryImportExportService.ExportSelection.windowDefault.includeMetadataRules
    /// コレクション(改善要望5)。本ごとのデータと同じく既定でチェックを入れておく。
    @State private var includeCollections = LibraryImportExportService.ExportSelection.windowDefault.includeCollections
    /// 読書位置(2026-09-23)。本ごとのデータなので既定でチェックを入れておく。
    @State private var includeReadingStates = LibraryImportExportService.ExportSelection.windowDefault.includeReadingStates
    @State private var includeSmartLibrary = LibraryImportExportService.ExportSelection.windowDefault.includeSmartLibrary
    @State private var includeFileBrowser = LibraryImportExportService.ExportSelection.windowDefault.includeFileBrowser
    /// 環境設定は、取り込み側のアプリ全体の設定を置き換えるものなので、規則と同じく既定では外しておく
    /// (バックアップとして丸ごと取っておくときは「すべて」で入れる)。
    @State private var includeSettings = LibraryImportExportService.ExportSelection.windowDefault.includeSettings
    @State private var isExporting = false
    @State private var resultMessage: String?
    @State private var didSucceed = false
    /// ユーザー要望: ファイルが見つからなかった本のパスを、カテゴリ(ブックマーク/
    /// レイアウト)をまたいで重複なく1つのリストにまとめてウインドウ下部に表示したい。
    /// 以前は「N冊はファイルが見つからなかったためスキップしました」という件数だけの文言
    /// だった(LibraryImportExportService.ExportResult.allSkippedFilePaths参照)。
    @State private var skippedFilePaths: [String] = []

    private var hasSelection: Bool {
        includeBookmarks || includeLayouts || includeMetadata
            || includeMetadataRules || includeCollections
            || includeReadingStates || includeSmartLibrary || includeFileBrowser || includeSettings
    }

    /// 「すべて」を押したところか(押すと全部にチェックが入る)。バックアップとして取っておく
    /// 使い方(利用者の運用 2026-09-23: この JSON とコレクション表紙の組で環境を戻す)では、
    /// 10 個のチェックを毎回入れ直すことになるため。
    private var isEverythingSelected: Bool {
        includeBookmarks && includeLayouts
            && includeMetadata && includeMetadataRules && includeCollections
            && includeReadingStates && includeSmartLibrary && includeFileBrowser && includeSettings
    }

    private func selectEverything() {
        includeBookmarks = true
        includeLayouts = true
        includeMetadata = true
        includeMetadataRules = true
        includeCollections = true
        includeReadingStates = true
        includeSmartLibrary = true
        includeFileBrowser = true
        includeSettings = true
    }

    // バグ修正(ユーザー報告): 以前はボタン行もFormの1Sectionとして中に含めていたが、
    // .formStyle(.grouped)のFormはList相当のスクロール領域として自身の親(このウインドウ)の
    // 高さいっぱいに広がろうとする性質があり、内容が少ないとSection同士の間に大きな空白が
    // 生まれ、結果としてウインドウの上下左右に無駄な余白ができてしまっていた。
    // EPUB出力ウインドウ(EpubExportWindow.bottomSection)と同じ構成に揃え、ボタン行はForm
    // (スクロール領域)の外側、VStack(spacing: 0)の中でDivider()の下に独立して置くことで、
    // ウインドウの高さがトグル部分とボタン行の実際の高さの合計に自然に収まるようにした
    // (ボタンを背景色の付いた箱で囲むのではなく、区切り線+右下配置という見た目もこれで揃う)。
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle("Collections", isOn: $includeCollections)
                    Toggle("Bookmarks", isOn: $includeBookmarks)
                    Toggle("Page Layout Settings", isOn: $includeLayouts)
                    Toggle("Metadata", isOn: $includeMetadata)
                    Toggle("Metadata Rules", isOn: $includeMetadataRules)
                    Toggle("Reading Positions", isOn: $includeReadingStates)
                    Toggle("Smart Library", isOn: $includeSmartLibrary)
                    Toggle("File Browser", isOn: $includeFileBrowser)
                    Toggle("Settings", isOn: $includeSettings)
                    Button("Select All") { selectEverything() }
                        .disabled(isEverythingSelected)
                } footer: {
                    Text("Together with the collection covers, a file that includes everything restores this Mac's setup, apart from folder access permissions. This creates a single JSON file that only qooViewer can read back in. ComicInfo.xml is not supported.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let resultMessage {
                    Section {
                        Label {
                            Text(resultMessage)
                        } icon: {
                            Image(systemName: didSucceed ? "checkmark.circle" : "exclamationmark.triangle")
                        }
                        .foregroundStyle(didSucceed ? Color.primary : Color.orange)
                        .font(.caption)
                    }
                }

                // ユーザー要望: 「N冊はファイルが見つからなかったためスキップしました」という
                // 件数だけの文言を廃止し、代わりに見つからなかったファイルの実際のパスを
                // 一覧表示する(カテゴリをまたいで重複があれば1回だけ表示)。
                if !skippedFilePaths.isEmpty {
                    Section {
                        Text("The following files were skipped because they couldn't be found")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(skippedFilePaths, id: \.self) { path in
                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(path)
                        }
                    }
                }
            }
            // ユーザー報告: 素のForm(既定スタイル)に変更したところ、トグルがスイッチ状の
            // .formStyle(.grouped)の見た目(チェックボックス状の既定スタイルではなく)から
            // 変わってしまった、との指摘を受け、.formStyle(.grouped)に戻した。
            // 中身とボタン行の間の大きな空白の原因は、.formStyle(.grouped)がList相当の実装で、
            // 既定では親(このVStack)が与える高さをそのまま引き受けようとするため
            // (中身が少なくても、与えられた高さ分だけ余白を残して伸びる)。
            // .fixedSize(horizontal: false, vertical: true)を付けて「縦方向は中身の実サイズを
            // 使う」よう明示することで、見た目(グループ化されたトグル)を変えずにこの余白だけを
            // 無くす。
            //
            // ユーザー報告(左右の余白): .formStyle(.grouped)は内容を最大600ptまでの幅で
            // 中央寄せする仕様がある。ウインドウ自体の幅が.frame(minWidth:)で指定した最小幅
            // より広く開かれると、その余った幅がそのまま左右の余白として見えてしまう
            // (パディングの問題ではなく、ウインドウの既定幅がFormの実際に必要な幅より広い、
            // という指摘の通り)。.windowResizability(.contentSize)はコンテンツの「idealSize」を
            // 見てウインドウの既定サイズを決めるため、idealWidth/maxWidthを明示してForm自身が
            // 「本当はこの程度の幅で十分」と申告するようにし、ウインドウが不必要に広く開かない
            // ようにした。
            //
            // ユーザー報告(不要なスクロールバー): .formStyle(.grouped)はList相当の実装のため、
            // スクロールの必要が無い(中身が全部収まっている)場合でもスクロールバーの表示領域を
            // 予約してしまうことがある。.scrollIndicators(.hidden)で明示的に非表示にする
            // (.fixedSize(vertical: true)により実際にスクロールが発生することは無いため、
            // 隠しても操作性への影響は無い)。
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            .scrollIndicators(.hidden)

            Divider()
            bottomSection
        }
        .frame(minWidth: 440, idealWidth: 440, maxWidth: 520)
    }

    /// ユーザー要望: 「ライブラリデータをエクスポート」ボタンをウインドウ右下へ移動し、
    /// その左に「キャンセル」ボタンを追加してほしい。EPUB出力ウインドウの
    /// 「EPUB出力を開始」ボタンと同じアクセントカラー(既定ボタン=.keyboardShortcut(
    /// .defaultAction))になるよう揃える。
    @ViewBuilder
    private var bottomSection: some View {
        HStack {
            Spacer()
            if isExporting {
                ProgressView()
                    .controlSize(.small)
                // 実行中は止められない(読み込みは途中で切ると保存データが半分だけ書き換わる)。以前は「キャンセル」が押せて、
                // 窓を閉じるだけで処理は最後まで続いていた(2026-10-04 の監査 TW-12)。淡色にして、閉じても続くことを言葉で示す。
                Text("Exporting saved data… It continues even if you close this window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(isExporting)

            Button("Export Saved Data") {
                exportButtonTapped()
            }
            .disabled(!hasSelection || isExporting)
            .keyboardShortcut(.defaultAction)
        }
        .padding()
    }

    /// 本ごとのデータ以外の持ち主(2026-09-23 に足した 4 カテゴリが使う)。
    private var backupStores: LibraryImportExportService.BackupStores {
        // 読書位置は窓口から(2026-12-08、段 2。以前はシーンが `.modelContext` を注入し忘れると、既定の空のコンテキストが黙って 0 件を返した ――
        // 2026-09-23 の 3 回目の監査の高 2。窓口はアプリで 1 つで、入れ忘れは `@EnvironmentObject` の入れ忘れとして落ちる)。
        return LibraryImportExportService.BackupStores(
            readingStates: readingStates, smartLibrary: smartLibraryStore,
            favoriteLocations: favoriteLocations, autoRename: autoRenameStore,
            preferences: preferences, keyBindings: keyBindingStore, secretFolders: secretFolderStore
        )
    }

    private func exportButtonTapped() {
        let locale = preferences.effectiveLocale
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "qooViewer Library.json", language: locale)
        panel.message = String(localized: "Choose where to save the exported JSON file.", language: locale)
        if let lastFolder = LastUsedFolderMemory.libraryIO.panelStartFolder() {
            panel.directoryURL = lastFolder
        }
        WindowSheet.beginChoosing(panel) { urls in
            guard let url = urls?.first else { return }
            Task { await LastUsedFolderMemory.libraryIO.remember(url.deletingLastPathComponent()) }

            isExporting = true
            resultMessage = nil
            skippedFilePaths = []
            // ⌘Q の確認のために数える(RunningWorkRegistry)。
            let workToken = RunningWorkRegistry.forCurrentProcess?.begin()
            Task {
                defer { if let workToken { RunningWorkRegistry.forCurrentProcess?.end(workToken) } }
                let selection = LibraryImportExportService.ExportSelection(
                    includeBookmarks: includeBookmarks,
                    includeLayouts: includeLayouts, includeMetadata: includeMetadata,
                    includeMetadataRules: includeMetadataRules,
                    includeCollections: includeCollections,
                    includeReadingStates: includeReadingStates,
                    includeSmartLibrary: includeSmartLibrary,
                    includeFileBrowser: includeFileBrowser,
                    includeSettings: includeSettings
                )
                let (file, result) = await LibraryImportExportService.buildExportFile(
                    selection: selection, bookmarkStore: bookmarkStore,
                    layoutStore: layoutStore, metadataStore: metadataStore,
                    metadataRulesStore: metadataRulesStore, collectionStore: collectionStore,
                    backupStores: backupStores
                )
                do {
                    try await LibraryImportExportService.write(file, to: url)
                    didSucceed = true
                    resultMessage = String(localized: "Export complete.", language: locale)
                    skippedFilePaths = result.allSkippedFilePaths
                } catch {
                    didSucceed = false
                    resultMessage = String(
                        format: String(localized: "Export failed: %@", language: locale),
                        error.localizedDescription
                    )
                }
                isExporting = false
            }
        }
    }
}
