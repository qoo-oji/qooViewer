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
/// シートの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(CLAUDE.md参照)。
struct MissingBooksCleanupSheet: View {
    let sweep: CollectionStore.MissingBookSweep
    /// 外す本・削除するコレクション(チェックしたもの)。
    let onRemove: (_ books: Set<UUID>, _ collections: Set<UUID>) -> Void
    let onCancel: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    /// チェックしている本・コレクション(既定は全部)。
    @State private var checkedBooks: Set<UUID>
    @State private var checkedCollections: Set<UUID>

    init(
        sweep: CollectionStore.MissingBookSweep,
        onRemove: @escaping (_ books: Set<UUID>, _ collections: Set<UUID>) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.sweep = sweep
        self.onRemove = onRemove
        self.onCancel = onCancel
        _checkedBooks = State(initialValue: Set(sweep.books.map(\.id)))
        _checkedCollections = State(initialValue: Set(sweep.goneFolderCollections.map(\.id)))
    }

    /// 題(問い 1 文)。同期の一覧は、フォルダの外の本も並ぶので「見つからない」とは言わない。削除の候補のコレクションが並ぶときは、
    /// そのことも言う(「外す」で消えるのが本だけではないので)。
    private var titleKey: LocalizedStringKey {
        guard sweep.includesSynced else { return "Remove books that are no longer there from their collections?" }
        return sweep.goneFolderCollections.isEmpty
            ? "Remove these books from their synced collections?"
            : "Remove these books and delete these collections?"
    }

    /// チェックに合わせた「一緒に削除されるコレクション」(名指ししたもののうち、中の見つからない本が全部チェックされているもの)。
    private var emptiedCollectionNames: [String] {
        let byCollection = Dictionary(grouping: sweep.books.filter { $0.collectionID != nil }, by: { $0.collectionID! })
        return byCollection.compactMap { id, books -> String? in
            guard sweep.emptiedCollectionIDs.contains(id), books.allSatisfy({ checkedBooks.contains($0.id) }) else { return nil }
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
            Text(sweep.includesSynced
                 ? "Only the checked books and collections are removed."
                 : "Their files can’t be found on the connected volumes.")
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
                Button(role: .cancel) {
                    onCancel()
                    dismiss()
                } label: {
                    Text("Cancel").frame(width: labelWidth)
                }
                .keyboardShortcut(.cancelAction)
                // 削除なので、Returnの既定ボタンにはしない(うっかり確定させない。⌘Z で戻せるが、決めるのは押した人)。
                Button(role: .destructive) {
                    onRemove(checkedBooks, checkedCollections)
                    dismiss()
                } label: {
                    Text("Remove").frame(width: labelWidth)
                }
                .disabled(checkedBooks.isEmpty && checkedCollections.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// 本の一覧。コレクションごとにまとまった並びで届く(CollectionStore.missingBookSweep / syncReviewSweep)。
    /// パスは出す ―― 「どの本か」はタイトルだけでは決められない(同名の本が別の場所にある、
    /// というのがまさにこの機能が扱う状況)。同期フォルダが見つからないコレクションは、その後に「削除の候補」として並べる。
    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sweep.books) { book in
                    Toggle(isOn: binding(book.id, in: $checkedBooks)) {
                        CollectionBookListRow(book: book, locale: locale)
                    }
                    .toggleStyle(.checkbox)
                }
                if !sweep.goneFolderCollections.isEmpty {
                    Text("These collections’ synced folders can’t be found. Checked collections are deleted:")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, sweep.books.isEmpty ? 0 : 4)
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
        }
        .collectionBookListBox(height: 220)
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
    /// 下の行に「 ・ 」でつなぐもの(どのコレクションの本か・なぜ並んでいるか)。空のものは出さない。
    let details: [String]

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
                Text(verbatim: details.joined(separator: " ・ "))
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
