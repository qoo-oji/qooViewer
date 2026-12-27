import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// 設計コンセプト6.2節: インポート用の独立ウインドウ。NSOpenPanelでJSONファイルを選び、
/// ファイルに含まれているカテゴリ(コレクション/ブックマーク/ページレイアウト設定など)ごとに
/// 上書き/マージ/無視を選んでから取り込む。
///
/// ユーザー要望: 以前は、ファイルに含まれていないカテゴリのピッカーや、ファイルを選ぶ前の
/// 「インポート」ボタン自体を非表示にしていたが、ファイルを選んだ瞬間にウインドウの中身が
/// 増減してレイアウトが変わるのが分かりづらいという指摘があった。方針ピッカー・
/// 「ライブラリデータをインポート」ボタンはどちらも常に表示したままにし、対象カテゴリが無い/
/// ファイル未選択の間は無効化(グレーアウト)するだけにする。
struct LibraryImportWindow: View {
    let stores: LibraryImportExportService.Stores
    @EnvironmentObject private var collectionCoverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var preferences: AppPreferences

    @State private var loadedFile: QooLibraryExportFile?
    @State private var sourceFileName: String?
    /// カテゴリごとの取り込み方針(ピッカー)。開き直すたびに既定から始める(`resetForNextOpen`)。
    @State private var policies: LibraryImportExportService.ImportPolicies = [:]
    @State private var isImporting = false
    /// 選んだファイルを読んでいる間(読み込みは FileSystem の上。`LibraryImportExportService.read`)。
    @State private var isReadingFile = false
    /// 読み始めるたびに進める番号。後から選び直した・窓をまっさらに戻した後に届いた古い読み込みの結果は捨てる。
    @State private var readGeneration = 0
    /// 直前の読み込みの結果と、そのとき**実際に使った**ファイル・方針(下の `ImportOutcome`)。
    @State private var outcome: ImportOutcome?
    @State private var loadErrorMessage: String?
    @State private var hasPromptedForFile = false
    /// 閉じたときに読み込みの途中だったので、次に開いたときに捨てる(`handlePresence`)。
    @State private var resetsWhenIdle = false

    /// 結果の欄に出すもの。**読み込んだ時点の**ファイルと方針を控える(2026-10-04 の監査 TW-9)。以前は結果の各行を「いまのピッカー」と
    /// 「いまのファイル」で出し分けていたので、読み込んだ後で方針を変える・別のファイルを選ぶと、結果の欄が実際にしたことと違う
    /// ことを言った(「無視」に変えた行が消える、取り込んでいないファイルのカテゴリの行が出る)。
    private struct ImportOutcome {
        let summary: LibraryImportExportService.ImportSummary
        /// 取り込んだ種類(ファイルにあり、方針が「無視」でなかったもの)。
        let imported: Set<LibraryImportExportService.Category>
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                // ユーザー要望: ファイル未選択時は「ファイルが選択されていません」、選択後は
                // ファイル名を表示するが、両方とも1行ぶんの高さだけの同じ領域にすることで、
                // ファイルを選んだ瞬間にレイアウトが縦にジャンプしないようにしたい。
                // 「ファイルを選ぶ」ボタンと「別のファイルを選ぶ」ボタンも、状態に関わらず
                // 同じ1個のボタン(ラベルだけ切り替え)にすることで、常に同じ位置に表示される
                // ようにする。
                Section {
                    Group {
                        if isReadingFile {
                            HStack(spacing: 6) {
                                DelayedProgressIndicator(controlSize: .small)
                                Text("Loading…")
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                            }
                        } else if let sourceFileName {
                            Text(sourceFileName)
                                .font(.headline)
                                .toolTip(sourceFileName)
                        } else {
                            Text("No File Selected")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)

                    if let loadErrorMessage {
                        Text(loadErrorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button(loadedFile == nil ? "Choose File…" : "Choose a Different File…") {
                        chooseFileButtonTapped()
                    }
                    // 読み込みの途中でファイルを替えると、結果の欄が読み込んでいないファイルのものに見える(TW-9)。
                    .disabled(isImporting)
                }

                // ユーザー要望: コレクション/ブックマーク/ページレイアウトなどの取り込み方針は、
                // ファイルを選ぶ前も常に表示したまま(隠さない)にし、対象カテゴリが無い間は
                // 触れないようグレーアウトするだけにしたい。
                Section {
                    ForEach(LibraryImportExportService.Category.allCases, id: \.self) { category in
                        // ユーザー要望: 「ページレイアウトの設定」から「の設定」を省き、
                        // ブックマークなどの見出しと同じ体裁の「ページレイアウト」にしたい。
                        Picker(category == .layouts ? "Page Layout" : category.titleKey, selection: Binding(
                            get: { policies[category] ?? category.defaultPolicy }, set: { policies[category] = $0 }
                        )) {
                            ForEach(category.policyChoices) { Text($0.titleKey).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(loadedFile.map(category.isContained(in:)) != true || isImporting)
                    }
                } footer: {
                    Text("Overwrite replaces existing data for the books mentioned in the file. Merge only adds what's missing, without changing anything that already exists. Ignore skips that category entirely.")
                        .secondaryNote()
                }

                if let outcome {
                    Section("Result") {
                        ForEach(Array(resultLines(outcome).enumerated()), id: \.offset) { _, line in
                            Text(line.text).font(.caption).foregroundStyle(line.style)
                        }
                    }
                }
            }
            // ユーザー報告: LibraryExportWindowと同じ理由(コメント参照)で、素のForm
            // (既定スタイル)に変更したところトグル・ピッカーの見た目が.formStyle(.grouped)から
            // 変わってしまった、との指摘を受け.formStyle(.grouped)に戻した。中身とボタン行の
            // 間の大きな空白は.fixedSize(horizontal: false, vertical: true)だけで解消する
            // (見た目を保ったまま、縦方向だけ中身の実サイズに合わせる)。
            //
            // ユーザー報告(左右の余白・不要なスクロールバー): LibraryExportWindowと同じ理由
            // (コメント参照)。.formStyle(.grouped)の内容幅600pt頭打ち中央寄せの仕様により、
            // ウインドウの既定幅が実際に必要な幅より広いと左右に余白として見えてしまうため、
            // idealWidth/maxWidthを明示してウインドウが不必要に広く開かないようにした。
            // スクロールバーは.scrollIndicators(.hidden)で非表示にする(.fixedSize(vertical:
            // true)により実際にスクロールが発生することは無いため、隠しても操作性への影響は
            // 無い)。
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            .scrollIndicators(.hidden)

            Divider()
            SavedDataTransferBar(
                runningMessage: isImporting ? "Importing saved data… It continues even if you close this window." : nil,
                title: "Import Saved Data", isDisabled: loadedFile == nil || isReadingFile, action: importButtonTapped)
        }
        .frame(minWidth: 460, idealWidth: 460, maxWidth: 540)
        // 出た・閉じた(補助ウインドウの共通の決まり。View.auxiliaryWindowPresence のコメント)。
        .auxiliaryWindowPresence { handlePresence($0) }
    }

    /// 出たら(最初に開いたときと、まっさらに戻した後に開き直したとき)ファイル選択のパネルを出す。閉じたら、読み込んだファイル・
    /// 方針・結果・パネルの番人を捨てる(2026-10-04 の監査 TW-8)。
    ///
    /// この窓は `Window` シーンで、閉じても `@State` が残る。以前は開き直すと、前回のファイル名・結果・方針(「上書き」を含む)が
    /// そのまま出て、パネルも出なかった ―― 別のバックアップを読み込むつもりで開いて「保存データを読み込む」を押すと、メモリに
    /// 持っている前回のファイルの中身で、前回の方針のまま今のデータを書き換えた。
    /// 読み込みの途中で閉じたときは(閉じても処理は続く)、終わるまで消さず、次に開いたときに捨てる。
    private func handlePresence(_ presented: Bool) {
        if presented {
            if resetsWhenIdle, !isImporting { resetForNextOpen() }
            resetsWhenIdle = false
            guard !hasPromptedForFile else { return }
            hasPromptedForFile = true
            chooseFileButtonTapped()
        } else if isImporting {
            resetsWhenIdle = true
        } else {
            resetForNextOpen()
        }
    }

    private func resetForNextOpen() {
        readGeneration &+= 1
        isReadingFile = false
        loadedFile = nil
        sourceFileName = nil
        policies = [:]
        outcome = nil
        loadErrorMessage = nil
        hasPromptedForFile = false
    }

    /// 結果の欄の行。
    private func resultLines(_ outcome: ImportOutcome) -> [(text: String, style: Color)] {
        let (summary, locale) = (outcome.summary, preferences.effectiveLocale)
        var lines: [(text: String, style: Color)] = []
        func add(_ text: String, _ style: Color = .primary) { lines.append((text, style)) }
        func addSkipped(_ bookIDs: [String]) {
            if !bookIDs.isEmpty { add(locale.text("%d book(s) were skipped because their files couldn't be found.", bookIDs.count), .orange) }
        }
        // シークレットフォルダの本は、コレクションのほかは読み込まない(LibraryImportExportService.ImportSummary.secretFolderSkippedBookIDs)。
        if !summary.secretFolderSkippedBookIDs.isEmpty {
            add(locale.text(
                "%d book(s) in secret folders were skipped for bookmarks, layouts, metadata and reading positions because books in secret folders leave no saved data.",
                summary.secretFolderSkippedBookIDs.count
            ), .orange)
        }
        if summary.didKeepCollections {
            add(locale.text(
                "Collections were not replaced because the locations of %d item(s) aren’t responding.",
                summary.collectionsNotRespondingPaths.count), .orange)
        } else if outcome.imported.contains(.collections) {
            add(locale.text(
                "Collections: %d collection group(s), %d collection(s), %d book(s) imported.",
                summary.collectionsImportedLibraries, summary.collectionsImportedCollections, summary.collectionsImportedBooks
            ))
            addSkipped(summary.collectionsSkippedBookIDs)
            if !summary.collectionsNotRespondingPaths.isEmpty {
                add(locale.text(
                    "%d item(s) were skipped because their locations aren’t responding.",
                    summary.collectionsNotRespondingPaths.count), .orange)
            }
        }
        if outcome.imported.contains(.bookmarks) {
            add(locale.text(
                "Bookmarks: %d bookmark(s) across %d book(s) imported.", summary.bookmarksImportedEntries, summary.bookmarksImportedBooks
            ))
        }
        if outcome.imported.contains(.layouts) {
            add(locale.text("Page Layout Settings: %d book(s) imported.", summary.layoutsImportedBooks))
        }
        if outcome.imported.contains(.metadata) {
            add(locale.text("Metadata: %d book(s) imported.", summary.metadataImportedBooks))
        }
        if summary.didImportMetadataRules { add(locale.text("Metadata rules were replaced with the ones in the file.")) }
        if !summary.metadataRuleErrors.isEmpty {
            add(locale.text(
                "The metadata rules in the file could not be read, so they were not imported: %@",
                summary.metadataRuleErrors.joined(separator: " / ")
            ), .orange)
        }
        if outcome.imported.contains(.readingStates) {
            add(locale.text("Reading Positions: %d book(s) imported.", summary.readingStatesImportedBooks))
        }
        if outcome.imported.contains(.smartLibrary) {
            add(locale.text(
                "Smart Library: %d smart collection(s), %d target folder(s) imported.",
                summary.smartLibraryImportedShelves, summary.smartLibraryImportedFolders
            ))
        }
        if outcome.imported.contains(.fileBrowser) {
            add(locale.text(
                "File Browser: %d favorite location(s), %d auto rename rule(s) imported.",
                summary.fileBrowserImportedLocations, summary.fileBrowserImportedAutoRenameRules
            ))
            // 対象フォルダの確認の印は持ち込まない(AutoRenameStore.importBackup)。黙って何も
            // 起きないと「壊れている」と見えるので、そのことを書いておく。
            if summary.fileBrowserImportedAutoRenameRules > 0 {
                add(locale.text("Auto rename won't touch the imported folders until you confirm their contents again."), .secondary)
            }
        }
        if outcome.imported.contains(.settings) {
            add(locale.text("Settings: %d setting(s) imported.", summary.importedSettingsCount))
            if summary.importedSecretFolderCount > 0 {
                add(locale.text("Secret Folders: %d folder(s) added.", summary.importedSecretFolderCount))
            }
            // メニューバーと表示言語は起動し直すまで切り替わらない(AppLanguage の型コメント)。
            add(locale.text("The menu bar follows the imported display language from the next launch."), .secondary)
        }
        return lines
    }

    private func chooseFileButtonTapped() {
        let locale = preferences.effectiveLocale
        let panel = ChoosingPanel.open(
            .files([.json]),
            message: locale.text("Choose a JSON file exported from qooViewer."),
            startingAt: LastUsedFolderMemory.libraryIO.panelStartFolder()
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let url = urls?.first, !isImporting else { return }
            LastUsedFolderMemory.libraryIO.remember(url.deletingLastPathComponent())

            // 読むのは FileSystem の上(選んだファイルが応答しない共有の上でもメインを止めない。2026-10-11 の規約監査)。読んでいる間は
            // 前のファイルを手放し、「保存データを読み込む」を押せなくする(下の失敗と同じ理由)。
            readGeneration &+= 1
            let generation = readGeneration
            isReadingFile = true
            loadedFile = nil
            sourceFileName = nil
            outcome = nil
            loadErrorMessage = nil
            Task {
                let result: Result<QooLibraryExportFile, Error>
                do {
                    result = .success(try await LibraryImportExportService.read(from: url))
                } catch {
                    result = .failure(error)
                }
                guard generation == readGeneration else { return }
                isReadingFile = false
                switch result {
                case .success(let file):
                    loadedFile = file
                    sourceFileName = url.lastPathComponent
                case .failure(let error):
                    // 読めなかったら前のファイルも手放す(2026-10-04 の監査 TW-9)。以前は前のファイルを持ったままで、エラーの下で
                    // 「保存データを読み込む」が押せ、押すと前のファイルが読み込まれた。
                    loadErrorMessage = locale.text("This file couldn't be read: %@", error.localizedDescription)
                }
            }
        }
    }

    private func importButtonTapped() {
        guard let loadedFile else { return }
        isImporting = true
        // ⌘Q の確認のために数える(RunningWorkRegistry。途中で切れると保存データが半分だけ書き換わる)。
        let workToken = RunningWorkRegistry.forCurrentProcess?.begin()
        // 押した時点の方針を控える(結果の欄はこれで描く。ImportOutcome のコメント)。
        let appliedPolicies = policies
        Task {
            defer { if let workToken { RunningWorkRegistry.forCurrentProcess?.end(workToken) } }
            // シーンが窓口を注入し忘れたら落とす(以前は `.modelContext` の注入漏れで、既定の空のコンテキストへ書いて何も残らなかった
            // ―― 高 2。Records.required)。
            let summary = await LibraryImportExportService.apply(
                loadedFile, policies: appliedPolicies,
                stores: stores
            )
            outcome = ImportOutcome(summary: summary, imported: Set(LibraryImportExportService.Category.allCases.filter {
                $0.isContained(in: loadedFile) && appliedPolicies[$0] ?? $0.defaultPolicy != .ignore
            }))
            // 取り込んだ本のカバーはpendingのまま置いてある(applyCollections参照)。
            // ここで待ち行列へ入れておくと、ウェルカム画面を開いた時点で埋まり始める。
            collectionCoverExtractor.refill()
            isImporting = false
        }
    }
}
