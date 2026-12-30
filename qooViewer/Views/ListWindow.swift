import SwiftUI

// 一覧を持つ補助ウインドウ(本の書き出し・表紙の書き出しと読み込み・保存データの削除・履歴の削除)の共通の部品。
// 同じ種類の要素はどのウインドウでも同じ場所・同じ見た目にする(ユーザー指摘)。

/// ViewModel を、環境の値(ストア)がそろってから一度だけ作って持つ入れ物。
///
/// `@State` は ObservableObject の変化を観測しないので、中身(`content`)は `@ObservedObject` で受ける別のビューにする(直に読むと、
/// 値が変わっても画面が変わらない ―― 表紙の読み込みで実際に起きた。ユーザー報告 2026-09-11)。
struct OwnedWindowModel<Model: AnyObject, Content: View>: View {
    var minWidth: CGFloat = 900
    let make: () -> Model
    @ViewBuilder let content: (Model) -> Content
    @State private var model: Model?

    var body: some View {
        if let model {
            content(model)
        } else {
            Color.clear
                .frame(minWidth: minWidth, minHeight: 480)
                .onAppear { model = make() }
        }
    }
}

/// 検索欄を持つ一覧ウインドウの枠。操作するものはツールバー、一覧はその下へスクロールして潜り、件数は下部のステータスバー。
struct ListWindow<Content: View, Status: View, Tools: View>: View {
    /// 左にペインを持つウインドウの右側に置くときは、その分を引いて渡す。
    var minWidth: CGFloat = 900
    @Binding var searchText: String
    @ViewBuilder let content: Content
    @ViewBuilder let status: Status
    @ViewBuilder let tools: Tools

    var body: some View {
        // `.searchable` はナビゲーションコンテナの中でだけツールバーへ載る。素の VStack に付けるとツールバーに出ない(実測)。
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { ListWindowStatusBar { status } }
                .toolbar { ToolbarItemGroup { tools } }
                // ツールバー右端のネイティブな検索欄。ウインドウが狭いと自動で虫眼鏡に畳まれる。
                .searchable(text: $searchText, placement: .toolbar, prompt: Text("Search"))
                .hardTopScrollEdgeEffect()
        }
        .frame(minWidth: minWidth, minHeight: 480)
    }
}

/// 検索(と絞り込み)に合う行が無いとき。
struct ListWindowNoMatches: View {
    var title: LocalizedStringKey = "No Matching Books"
    var description: LocalizedStringKey = "No book matches the current search text."

    var body: some View {
        ContentUnavailableView(title, systemImage: "magnifyingglass", description: Text(description))
    }
}

/// 一覧ウインドウの下部ステータスバー。
///
/// 形はFinderのステータスバーに揃えてある ―― 中央寄せの小さい二次色の文字、`.bar`素材、
/// 上端に区切り線。`.safeAreaInset(edge: .bottom)`で敷くと、一覧がこのバーの下へ潜る
/// (クロームをツールバーへ載せた一連のウインドウと同じ作法。ScrollEdgeEffect.swift参照)。
///
/// 使う側は件数などのTextを並べるだけでよい。文字の大きさ・色・余白・背景はここで決める。
struct ListWindowStatusBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .secondaryNote()
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// ステータスバーの項目どうしの区切り。文字列カタログへ登録させたくないためText(verbatim:)。
/// 「10件 / 30件を表示中 ・ 3件を選択中」のように、独立した情報を1行へ並べるときに挟む。
struct ListWindowStatusSeparator: View {
    var body: some View {
        Text(verbatim: "·")
            .foregroundStyle(.tertiary)
    }
}

/// ステータスバーの選択件数。選択は絞り込み・検索をまたいで残るので、「今いくつが相手か」が一覧を見ただけでは分からないことがある。
/// そのため、選択があれば必ず出す。
struct ListWindowSelectedCount: View {
    let count: Int
    /// 本でないものを数えるときの文(既定は「◯冊を選択中」)。
    var text: LocalizedStringKey?

    var body: some View {
        if count > 0 {
            ListWindowStatusSeparator()
            Text(text ?? "\(count) selected")
                .monospacedDigit()
        }
    }
}

/// ステータスバーの、終わった作業の結果。
struct ListWindowResult: View {
    let message: String?
    let didSucceed: Bool

    var body: some View {
        if let message {
            ListWindowStatusSeparator()
            ResultLabel(message: message, didSucceed: didSucceed)
        }
    }
}

/// 終わった作業の結果(成功ならチェック、失敗なら注意の三角とオレンジ)。
struct ResultLabel: View {
    let message: String
    let didSucceed: Bool

    var body: some View {
        Label(message, systemImage: didSucceed ? "checkmark.circle" : "exclamationmark.triangle")
            .foregroundStyle(didSucceed ? Color.primary : Color.orange)
    }
}

/// ツールバーの「選択した項目を削除…」。
struct DeleteSelectedButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button("Delete Selected…", systemImage: "trash", role: .destructive, action: action)
        .labelStyle(.titleAndIcon)
        .toolTip("Delete Selected…")
        .disabled(isDisabled)
    }
}

/// ツールバーの絞り込みのポップアップ。見出しは出さず、絞り込みのマークを選択中の値の先頭に付ける(ユーザー要望。見出しと値で
/// 横に長くなっていたぶんを詰める)。各項目をLabelにすると、閉じているときのボタンにもマーク付きで表示される。ラベル自体は
/// labelsHiddenで残してあるためVoiceOverでは読み上げられ、マウスにはツールチップで補う。
///
/// ツールバーの上では、Label項目のPickerは既定だとアイコンだけに畳まれて選択中の文字が消える(実測)。
/// .labelStyle(.titleAndIcon)を明示して「マーク＋選択中の値」にする。
struct ListFilterPicker<Filter: SettingsOption>: View where Filter.AllCases: RandomAccessCollection {
    @Environment(\.locale) private var locale
    let titleKey: String.LocalizationValue
    @Binding var selection: Filter

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Filter.allCases) { filter in
                Label(filter.titleKey, systemImage: "line.3.horizontal.decrease.circle")
                    .tag(filter)
            }
        } label: {
            Text(verbatim: locale.text(titleKey))
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .labelStyle(.titleAndIcon)
        .fixedSize()
        .toolTip(titleKey)
    }
}

/// ツールバーの「すべて選択」。ツールバーにチェックボックスは載らないため、すべて選ばれている間だけ色が付くトグルボタンにする。
/// 対象は今一覧に出ている行だけ。
///
/// アイコンはユーザー選択。Finderの「すべてを選択」(角丸の枠＋中身)と同じ系統の図形にしたいが、Finderのものは
/// `character.textbox`で中身が表示言語で変わる文字(日本語では「あ」)なので、一覧の項目を全部選ぶ意味に合うものにしてある。
struct SelectAllToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Select All", systemImage: "checkmark.rectangle.stack")
        }
        .toggleStyle(.button)
        .labelStyle(.titleAndIcon)
        .toolTip("Select All / Deselect All")
    }
}

/// 見出しの無い列(チェックボックス・行ごとの削除ボタン)。幅の変更・並べ替え・非表示のいずれもさせない。
/// 空のLocalizedStringKeyを文字列カタログへ登録させたくないため、見出しはText(verbatim:)で書く。
@MainActor
func listControlColumn<Row: Identifiable>(
    width: CGFloat, @ViewBuilder cell: @escaping (Row) -> some View
) -> some TableColumnContent<Row, Never> {
    TableColumn(Text(verbatim: "")) { (row: Row) in cell(row) }
        .fixedListColumn(width: width)
}

extension TableColumn {
    /// 幅を変えられる一覧の列。並べ替え・非表示はさせない。
    func listColumn(_ id: String, min: CGFloat, ideal: CGFloat) -> some TableColumnContent<RowValue, Sort> {
        width(min: min, ideal: ideal)
            .customizationID(id)
            .disabledCustomizationBehavior([.reorder, .visibility])
    }

    /// 幅の決まった一覧の列。
    func fixedListColumn(width: CGFloat) -> some TableColumnContent<RowValue, Sort> {
        self.width(width).disabledCustomizationBehavior(.all)
    }
}

/// 本のパスと形式のバッジのセル。長いパスは中央を省く(先頭 ―― どのフォルダの下か ―― と末尾のファイル名は、どちらも見分けるのに要る)。
struct BookPathCell: View {
    let bookID: String
    /// 見せる文(ファイルでない本の題名 ―― `RecentFilesStore.Entry.locationText`)。nil なら鍵のパス。
    var text: String?
    /// パスの前のアイコン。
    var systemImage: String?
    /// ドラッグで選んでコピーできるか。
    var isSelectable = true

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).foregroundStyle(.secondary) }
            if isSelectable { TruncatedText(text ?? bookID).textSelection(.enabled) } else { TruncatedText(text ?? bookID) }
            FormatBadgeView(bookID: bookID)
        }
    }
}

/// 一覧の先頭のチェックボックス列のセル。
struct ListSelectionCell: View {
    /// 列の幅。
    static let width: CGFloat = 20
    /// 見た目としては隠すが、VoiceOverがどの行のチェックボックスなのかを読めるように行の名前を入れておく
    /// (空にすると「チェックボックス」としか読まれない)。
    let name: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { Text(verbatim: name) }
            .toggleStyle(.checkbox)
            .labelsHidden()
    }
}

/// 一覧の行の中のボタン(「削除」「変更…」)。
struct ListRowButton: View {
    @Environment(\.locale) private var locale
    let title: String.LocalizationValue
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(locale.text(title), role: role, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    /// 列の幅。文言から実寸を見積もる(ユーザー指摘: 決め打ちだと中身に対して無駄に広い)。
    static func columnWidth(_ title: String.LocalizationValue, locale: Locale) -> CGFloat {
        MetadataButtonWidthEstimator.equalWidth(
            for: [locale.text(title)],
            minWidth: 40,
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            chrome: MetadataButtonWidthEstimator.smallChrome
        ) + 8
    }
}

/// 削除の確認の相手。行の削除ボタンによる1件だけの削除と、チェックボックスで選んだ複数件の削除の両方をこの1つで扱う。
struct PendingListDeletion: Identifiable {
    /// 1件だけの場合はその表示名、まとめて削除の場合はnil。
    let name: String?
    let ids: [String]
    /// 確認ダイアログを出し分けるためだけの識別子(idsを連結すると、数千冊を選んだときに巨大な文字列ができる)。
    let id = UUID()
}

/// `sidebarWidth(fitting:)`。
private struct SidebarWidth: ViewModifier {
    let items: () -> [(text: String, extraChrome: CGFloat)]
    /// 開いたときに決めた幅(中身は開いた後も増減するが、測るのは 1 回だけ)。
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        let ideal = width ?? ExportColumnWidthEstimator.idealWidth(for: items(), minWidth: 220, maxWidth: 560)
        content
            .onAppear { width = ideal }
            .navigationSplitViewColumnWidth(min: 220, ideal: ideal, max: 560)
    }
}

extension View {
    /// 左ペインの幅を、開いた時点の名前の長さに合わせる(「ブックマーク・レイアウトの編集」「コレクションの管理」)。名前が省略表示に
    /// なりがちなので広めに開く(要望)。上限は右ペインを圧迫しすぎないため。
    /// `extraChrome` は、名前のほかに行が使う幅(アイコン・バッジ・件数・行の左右)。
    ///
    /// **`NavigationSplitView` の左の中身のいちばん外に付ける**(`ScrollViewReader` の中では効かない)。ideal は最初に組み立てたときの
    /// 値だけが効くので、`onAppear` を待たずに渡す(2026-12-30 の実測)。
    func sidebarWidth(fitting items: @escaping @autoclosure () -> [(text: String, extraChrome: CGFloat)]) -> some View {
        modifier(SidebarWidth(items: items))
    }

    /// 一覧の列幅を、行が出そろったとき(`rowCount` が 0 でなくなったとき)に1回だけ `measure` で決める。
    ///
    /// 以降はユーザーのドラッグを優先し、行の増減のたびに勝手に変えない。表示直後と行が入ったときの両方で見るのは、一覧が
    /// 非同期に埋まるため。`Table` は一度決めた列幅を ideal の変化では作り直さないので、使う側は `.id(isDone)` で一度だけ
    /// 作り直す(ドラッグした幅は TableColumnCustomization が外で保持している)。`isDone` を false へ戻すと、測り直す。
    func autoSizesColumns(rowCount: Int, isDone: Binding<Bool>, measure: @escaping () -> Void) -> some View {
        onChange(of: rowCount > 0 && !isDone.wrappedValue, initial: true) { _, needsSizing in
            guard needsSizing else { return }
            measure()
            isDone.wrappedValue = true
        }
    }
}

extension Text {
    /// 説明・補足の文字の見た目。
    func secondaryNote(_ font: Font = .caption) -> Text {
        self.font(font).foregroundStyle(.secondary)
    }
}

extension View {
    /// 同じ見た目を、文字だけでないもの(記号つきの説明・全体を出すツールチップつきの文字)に。
    func secondaryNote(_ font: Font? = .caption) -> some View {
        self.font(font).foregroundStyle(.secondary)
    }
}
