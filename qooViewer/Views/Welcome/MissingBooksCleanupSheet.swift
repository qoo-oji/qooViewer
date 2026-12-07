import SwiftUI

/// 起動時に「見つからなくなった本をコレクションから外しますか」と尋ねるシート
/// (ユーザー要望 2026-09-10。環境設定「一般」→「ウェルカム画面」の
/// `offersRemovingMissingCollectionBooks`がONのときだけ出る)。
///
/// **勝手に消さないための面**である。対象は`BookLocation.missing`の本だけ ―― ボリュームは
/// 付いているのに、ブックマークでも記録してあるパスでも実体に届かない本に限る(外付けを
/// 外しているだけの本は入らない。判定の根拠はBookLocationの型コメント)。それでも
/// 「実体が無い」と「別のボリュームへ移した」は区別できないので、消すかどうかは人が決める。
///
/// キャンセルしたら何も起きず、次の起動でまた尋ねる(煩わしければ設定でOFFにする、という
/// ユーザーの指定。その導線を面の下に文字で置いてある)。
///
/// **同期しているコレクションの一覧も同じ部品**(2026-12-06、利用者の指示「部品はなるべく共通化」。コレクションの中の帯の「確認…」 ――
/// CollectionStore.syncReviewSweep)。そちらはフォルダの外の本(理由つき)と、見つからない同期フォルダのコレクション(削除の候補)も並ぶ。**行ごとにチェックボックス**
/// (既定は全部チェック)があり、チェックしたものだけを外す・削除する(どちらの一覧も ⌘Z で戻る ―― DataUndoStack.applyMissingBookSweep)。
///
/// **見つからない本の行には「場所を指定…」がある**(2026-12-06、計画の段 4。仕様 §7)。押すと `onLocate`(`FileLocating`)で新しい場所を
/// 尋ね、付け替えた本は一覧から消える。同じ部品は、ホームのメニューの「見つからない項目…」(起動時の一覧と同期の確認を 1 つに並べた
/// もの ―― `CollectionStore.homeMenuReviewSweep`)と、「場所を指定…」で付け替えられなかった本を外すかの問い合わせ
/// (`CollectionStore.alreadyInCollectionSweep`)にも使う。
///
/// シートの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(CLAUDE.md参照)。
struct MissingBooksCleanupSheet: View {
    let sweep: CollectionStore.MissingBookSweep
    /// 外す本・削除するコレクション(チェックしたもの)。
    let onRemove: (_ books: Set<UUID>, _ collections: Set<UUID>) -> Void
    let onCancel: () -> Void
    /// 見つからない本の「場所を指定…」(nil なら行にボタンを出さない)。付け替えを流せたら true(その行を一覧から外す)。
    /// 「場所を指定…」。付け替えた物すべての元のパスを返す(「ほかの N 冊」も一緒に付け替わるので、指した行だけでなく、そのパスの行を
    /// すべて消す ―― 2026-12-06 の実機確認で、一緒に付け替えた本が「見つからない」のまま残り、「削除」で見つかった本を外しえた)。
    let onLocate: (@MainActor (CollectionStore.MissingBookSweep.Book) async -> Set<String>)?
    /// 見つからないフォルダの設定の「場所を指定…」(段 5。ホームのメニューの一覧だけ)。付け替えを流せたら true(その行を外す)。
    let onLocateFolder: (@MainActor (MissingFolderSettings.Entry) async -> Bool)?
    /// SwiftUI の `.sheet` で出したか(閉じるのは `dismiss`)。`HostedSheet` で出したものは、呼び出し側の閉包が閉じる。
    let dismissesItself: Bool

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    /// チェックしている本・コレクション(既定は全部)。
    @State private var checkedBooks: Set<UUID>
    @State private var checkedCollections: Set<UUID>
    /// 「場所を指定…」で付け替えた本(一覧から外す)。
    @State private var locatedBooks: Set<UUID> = []
    /// 「場所を指定…」で付け替えたフォルダの設定(一覧から外す)。
    @State private var locatedFolders: Set<String> = []
    /// 「場所を指定…」の最中(ほかのボタンを押させない)。
    @State private var isLocating = false

    init(
        sweep: CollectionStore.MissingBookSweep,
        onRemove: @escaping (_ books: Set<UUID>, _ collections: Set<UUID>) -> Void,
        onCancel: @escaping () -> Void,
        onLocate: (@MainActor (CollectionStore.MissingBookSweep.Book) async -> Set<String>)? = nil,
        onLocateFolder: (@MainActor (MissingFolderSettings.Entry) async -> Bool)? = nil,
        dismissesItself: Bool = true
    ) {
        self.sweep = sweep
        self.onRemove = onRemove
        self.onCancel = onCancel
        self.onLocate = onLocate
        self.onLocateFolder = onLocateFolder
        self.dismissesItself = dismissesItself
        _checkedBooks = State(initialValue: Set(sweep.books.map(\.id)))
        _checkedCollections = State(initialValue: Set(sweep.goneFolderCollections.map(\.id)))
    }

    /// 並べる本(「場所を指定…」で付け替えたものを除く)。
    private var shownBooks: [CollectionStore.MissingBookSweep.Book] {
        locatedBooks.isEmpty ? sweep.books : sweep.books.filter { !locatedBooks.contains($0.id) }
    }

    /// 「場所を指定…」で付け替えられなかった本を外すかの一覧(`FileLocating`)。
    private var isAlreadyInCollectionList: Bool {
        !sweep.books.isEmpty && sweep.books.allSatisfy { $0.reason == .alreadyInCollection }
    }

    /// 同期している本としていない本が両方並ぶ(ホームのメニューの「見つからない項目…」)。
    private var mixesSyncedAndUnsynced: Bool {
        sweep.includesSynced && sweep.books.contains { !$0.wasSynced }
    }

    /// 題(問い 1 文)。同期の一覧は、フォルダの外の本も並ぶので「見つからない」とは言わない。削除の候補のコレクションが並ぶときは、
    /// そのことも言う(「外す」で消えるのが本だけではないので)。同期している本としていない本が並ぶ一覧・付け替えられなかった本の一覧は
    /// 「同期している」と言わない。
    private var titleKey: LocalizedStringKey {
        // フォルダの設定だけの一覧(外すものが無い)。段 5。
        if !sweep.hasRemovableItems { return "Some folders in your settings can’t be found." }
        if !sweep.goneFolderCollections.isEmpty { return "Remove these books and delete these collections?" }
        if isAlreadyInCollectionList || mixesSyncedAndUnsynced { return "Remove these books from their collections?" }
        return sweep.includesSynced
            ? "Remove these books from their synced collections?"
            : "Remove books that are no longer there from their collections?"
    }

    /// 説明(1 文)。
    private var explanationKey: LocalizedStringKey {
        if !sweep.hasRemovableItems { return "Choose Locate… to tell qooViewer where each folder is now." }
        if isAlreadyInCollectionList { return "The books at the locations you chose are already in a collection." }
        return sweep.includesSynced
            ? "Only the checked books and collections are removed."
            : "Their files can’t be found on the connected volumes."
    }

    private func close() {
        if dismissesItself { dismiss() }
    }

    /// チェックに合わせた「一緒に削除されるコレクション」(名指ししたもののうち、中の見つからない本が全部チェックされているもの)。
    private var emptiedCollectionNames: [String] {
        let byCollection = Dictionary(grouping: sweep.books.filter { $0.collectionID != nil }, by: { $0.collectionID! })
        return byCollection.compactMap { id, books -> String? in
            guard sweep.emptiedCollectionIDs.contains(id),
                  books.allSatisfy({ checkedBooks.contains($0.id) && !locatedBooks.contains($0.id) }) else { return nil }
            return books.first?.collectionName
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        // 幅はボタンではなくラベルに与える(CollectionNameSheetの同じコメント参照)。
        let labelWidth = MetadataButtonWidthEstimator.equalWidth(
            for: [String(localized: "Cancel", language: locale), String(localized: "Remove", language: locale)],
            minWidth: 60,
            chrome: 0
        )
        return VStack(alignment: .leading, spacing: 12) {
            // 題は問い 1 文、説明は 1 文だけ(ダイアログの作法 ―― docs/09。設定の場所や仕組みの説明は書かない)。
            // 削除の候補のコレクション(同期フォルダが見つからない)が並ぶときは、そのことを題で言う(「外す」で消えるのが本だけ
            // ではないので)。
            Text(titleKey)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(explanationKey)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            list

            if !emptiedCollectionNames.isEmpty {
                // 「コレクションごと消える」は大きな副作用なので、一覧とは別に名指しで出す(⌘Z で戻せる)
                // (自動登録フォルダを設定していたコレクションなら、その指定も一緒に失われる)。
                VStack(alignment: .leading, spacing: 2) {
                    Text("These collections become empty and are removed too:")
                        .font(.caption)
                    // 区切りは表示言語に従う(日本語なら「、」、英語なら "A and B")。
                    // ここを文字リテラルで繋ぐと、言語を切り替えたときだけ不自然になる。
                    Text(emptiedCollectionNames.formatted(.list(type: .and).locale(locale)))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 12) {
                Spacer(minLength: 0)
                // 外すものが無い一覧(フォルダの設定だけ)は「完了」1 つ(段 5)。
                if !sweep.hasRemovableItems {
                    Button {
                        onCancel()
                        close()
                    } label: {
                        Text("Done").frame(width: labelWidth)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isLocating)
                    // Esc でも閉じる(ボタンが 1 つでも、取り消しのキーで閉じられるのが Mac の作法 ―― 2026-12-07、同定の外の点検表)。
                    .background {
                        Button("") {
                            onCancel()
                            close()
                        }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isLocating)
                        .opacity(0)
                        .accessibilityHidden(true)
                    }
                } else {
                Button(role: .cancel) {
                    onCancel()
                    close()
                } label: {
                    Text("Cancel").frame(width: labelWidth)
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isLocating)
                // 削除なので、Returnの既定ボタンにはしない(うっかり確定させない。⌘Z で戻せるが、決めるのは押した人)。
                Button(role: .destructive) {
                    onRemove(checkedBooks.subtracting(locatedBooks), checkedCollections)
                    close()
                } label: {
                    Text("Remove").frame(width: labelWidth)
                }
                .disabled(isLocating || (checkedBooks.subtracting(locatedBooks).isEmpty && checkedCollections.isEmpty))
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// 本の一覧。コレクションごとにまとまった並びで届く(CollectionStore.missingBookSweep / syncReviewSweep)。
    /// パスは出す ―― 「どの本か」はタイトルだけでは決められない(同名の本が別の場所にある、
    /// というのがまさにこの機能が扱う状況)。同期フォルダが見つからないコレクションは、その後に「削除の候補」として並べる。
    private var list: some View {
        // 数行なら枠を行の高さに合わせる(以前は 1 冊でも高さ 220 の枠で、下が大きく空いた ―― 2026-12-07 の実機確認。
        // 「ほかの N 冊」のシートと同じ決まり ―― LocateOtherBooksSheet.rowsShownWithoutScrolling)。それより多いときだけ、高さを
        // 決めて中でスクロールさせる(`collectionBookListBox`)。
        Group {
            if shownRowCount <= LocateOtherBooksSheet.rowsShownWithoutScrolling {
                listContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            } else {
                ScrollView { listContent }
                    .collectionBookListBox(height: 220)
            }
        }
    }

    /// 一覧に並ぶ行の数(本・見つからない同期フォルダのコレクション・見つからないフォルダの設定)。
    private var shownRowCount: Int {
        shownBooks.count + sweep.goneFolderCollections.count
            + sweep.missingFolders.filter { !locatedFolders.contains($0.path) }.count
    }

    private var listContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(shownBooks) { book in
                    HStack(alignment: .center, spacing: 8) {
                        Toggle(isOn: binding(book.id, in: $checkedBooks)) {
                            CollectionBookListRow(book: book, locale: locale)
                        }
                        .toggleStyle(.checkbox)
                        // 見つからない本だけ(ゴミ箱の中・フォルダの外に在る本・付け替えられなかった本には出さない ―― 一覧を作るときに
                        // 決めてある。`MissingBookSweep.Book.offersLocating`)。
                        if let onLocate, book.offersLocating {
                            Button("Locate…") {
                                isLocating = true
                                Task { @MainActor in
                                    let relocated = await onLocate(book)
                                    locatedBooks.formUnion(sweep.books
                                        .filter { relocated.contains(MountTable.normalized($0.path)) }.map(\.id))
                                    isLocating = false
                                }
                            }
                            .controlSize(.small)
                            .disabled(isLocating)
                        }
                    }
                }
                if !sweep.goneFolderCollections.isEmpty {
                    Text("These collections’ synced folders can’t be found. Checked collections are deleted:")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, shownBooks.isEmpty ? 0 : 4)
                    ForEach(sweep.goneFolderCollections) { gone in
                        Toggle(isOn: binding(gone.id, in: $checkedCollections)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(gone.name)
                                    .font(.callout)
                                Text(gone.folderPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .truncationMode(.middle)
                                    .lineLimit(1)
                                    .help(gone.folderPath)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .padding(8)
            folderSection
        }
    }

    private func binding(_ id: UUID, in set: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(id) },
            set: { isOn in
                if isOn { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) }
            }
        )
    }
}

/// 本の一覧の 1 行(タイトル / パス / コレクション名・理由)。パスは出す ―― 「どの本か」はタイトルだけでは決められない。
/// 見つからない本・同期の確認の一覧と、取り消しで戻せなかったものの一覧(DataUndoShortfallSheet)が使う。
struct CollectionBookListRow: View {
    let title: String
    /// 本のパス(空なら出さない ―― コレクションの行)。
    let path: String
    /// 下の行に区切りでつなぐもの(どのコレクションの本か・なぜ並んでいるか)。空のものは出さない。区切りは表示言語のもの
    /// (日本語は「・」、英語は「 · 」。2026-12-07、同定の外の点検表 ―― 以前は「 ・ 」に決め打ちだった)。
    let details: [String]
    @Environment(\.locale) private var locale

    init(title: String, path: String, details: [String]) {
        self.title = title
        self.path = path
        self.details = details.filter { !$0.isEmpty }
    }

    /// 見つからない本・同期の確認の一覧の 1 冊(同期の一覧だけ理由が付く)。
    init(book: CollectionStore.MissingBookSweep.Book, locale: Locale) {
        let reason = switch book.reason {
        case .outsideFolder?: String(localized: "Not in the synced folder", language: locale)
        case .missing?: String(localized: "Can’t be found", language: locale)
        case .alreadyInCollection?: String(localized: "The location you chose is already in a collection", language: locale)
        case nil: ""
        }
        self.init(title: book.title, path: book.path, details: [book.collectionName, reason])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.callout)
            if !path.isEmpty {
                Text(path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
                    .lineLimit(1)
                    .help(path)
            }
            if !details.isEmpty {
                Text(verbatim: details.joined(separator: String(localized: "List Detail Separator", language: locale)))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// 本の一覧の枠(高さを決めて中でスクロールさせる ―― 面の高さを冊数に引きずらせない。数百冊が並ぶことはありうる)。
    func collectionBookListBox(height: CGFloat) -> some View {
        frame(height: height)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// 「場所を指定…」の続きの問い合わせ:「ほかの N 冊の場所も変えますか」(2026-12-06、仕様 §6)。同じフォルダに在った見つからない本の
/// うち、新しいフォルダに同じ名前で在るものを並べる。見つからない本の一覧と同じ行・枠(`CollectionBookListRow`・`collectionBookListBox`)。
/// 何も消さないので、「変更」は Return の既定のボタン。`HostedSheet` で出す(`FileLocating.confirmOthers`)。
struct LocateOtherBooksSheet: View {
    struct Row: Identifiable {
        var id: String { path }
        let title: String
        /// 新しい場所。
        let path: String
    }

    let title: String
    let rows: [Row]
    let finish: @MainActor (NSApplication.ModalResponse) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        let labelWidth = MetadataButtonWidthEstimator.equalWidth(
            for: [String(localized: "Cancel", language: locale), String(localized: "Change", language: locale)],
            minWidth: 60,
            chrome: 0
        )
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("They were in the same folder and can’t be found.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            // 数冊なら枠を行の高さに合わせる(以前は 1 冊でも高さ 160 の枠で、下が大きく空いた ―― 2026-12-07 の実機確認)。
            // それより多いときだけ、高さを決めて中でスクロールさせる(`collectionBookListBox`)。
            if rows.count <= Self.rowsShownWithoutScrolling {
                rowList
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            } else {
                ScrollView { rowList }
                    .collectionBookListBox(height: 160)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Button(role: .cancel) {
                    finish(.cancel)
                } label: {
                    Text("Cancel").frame(width: labelWidth)
                }
                .keyboardShortcut(.cancelAction)
                Button {
                    finish(.OK)
                } label: {
                    Text("Change").frame(width: labelWidth)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// 枠を行に合わせる行の数(3 冊で高さ 160 の枠に収まる ―― 行は題 1 行 + パス 1 行)。見つからない本の一覧
    /// (`MissingBooksCleanupSheet.list`。行は 3 段で、3 行なら高さ 220 の枠に収まる)も同じ数で切り替える。
    static let rowsShownWithoutScrolling = 3

    private var rowList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows) { row in
                CollectionBookListRow(title: row.title, path: row.path, details: [])
            }
        }
        .padding(8)
    }
}

extension MissingBooksCleanupSheet {
    /// 見つからないフォルダの設定(段 5。仕様 §7: 行は「場所を指定…」だけ。外すのはそれぞれの設定の画面で)。
    @ViewBuilder
    fileprivate var folderSection: some View {
        let folders = sweep.missingFolders.filter { !locatedFolders.contains($0.path) }
        if !folders.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if sweep.hasRemovableItems {
                    Text("These folders in your settings can’t be found:")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(folders) { folder in
                    HStack(alignment: .center, spacing: 8) {
                        CollectionBookListRow(
                            title: (folder.path as NSString).lastPathComponent, path: folder.path,
                            details: [Self.kindLabel(folder.kind, locale: locale)])
                        if let onLocateFolder {
                            Button("Locate…") {
                                isLocating = true
                                Task { @MainActor in
                                    if await onLocateFolder(folder) { locatedFolders.insert(folder.path) }
                                    isLocating = false
                                }
                            }
                            .controlSize(.small)
                            .disabled(isLocating)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }

    /// 設定の種類の説明(行の下の段)。
    static func kindLabel(_ kind: MissingFolderSettings.Kind, locale: Locale) -> String {
        switch kind {
        case .autoAdd(let name):
            String(format: String(localized: "Auto-add folder of “%@”", language: locale), name)
        case .smartLibrary: String(localized: "Smart library target folder", language: locale)
        case .secret: String(localized: "Secret folder", language: locale)
        case .favorite: String(localized: "Favorite location", language: locale)
        case .autoRename(let ruleNames):
            // 規則の名前は文に置く形で渡される(利用者が付けた名前は “…” で囲み、中身から作った名前はそのまま ――
            // AutoRenameRule.nameInSentence)。ここで更に “…” で囲むと、中身から作った名前の引用符が二重になった
            // (“「.zip」→「.cbz」”。2026-12-07 の実機確認)。
            String(format: String(localized: "Auto rename target of %@", language: locale),
                   ruleNames.formatted(.list(type: .and).locale(locale)))
        case .folderAccess: String(localized: "Folder access permission", language: locale)
        }
    }
}
