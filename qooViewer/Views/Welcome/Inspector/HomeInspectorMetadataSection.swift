import SwiftUI

/// インスペクタのメタデータの欄(2026-09-30。それまでの 1 冊ぶんのメタデータ編集シート `BookMetadataSheet` の欄と書き方を移した)。
///
/// 「メタデータの編集」ウインドウと**同じ DB の同じ行**を書く。初期値の決め方も同じ(登録済みなら DB の値、未登録なら
/// ファイル名を qooMeta で 1 冊だけ読んだ提案)。本の URL が分かっているので、行を作るときにブックマークと inode も入る。
///
/// ■ いつ書くか(シートとの違い)
/// シートは「保存」で書き、「キャンセル」で捨てた。インスペクタには閉じる区切りが無いので、**欄を離れたとき**(Return・Tab・
/// ほかをクリック)と、**欄が消えるとき**(別の本を選んだ・インスペクタを隠した・本を開いた)に書く(Finder の情報ウインドウの
/// 名前・コメントと同じ)。鍵のボタンは押したときに書く。
/// 書き方の規則はシートのまま(`commit`): 変えた欄だけを「直した欄」にし、ほかの欄はファイル名の読みに付いていく。
///
/// 欄を離れずにウインドウを閉じた・アプリを終えたときも書く(`.onDisappear` はウインドウごと閉じると呼ばれないことがある ――
/// `FocusReleasingField` の型コメント。2026-10-01 のレビュー: 打ちかけの題が ⌘W・⌘Q で黙って消えうるので、閉じる・終わる知らせでも書く)。
///
/// ■ ほかの画面で変わったとき
/// DB が変わったら(`BookMetadataStore.revision`。メタデータの生成が読み直した・ウインドウで直した)、**打ちかけの欄が無く、この本の
/// 行が変わっていれば**読み直す。打ちかけがあれば残す(書くときに、開いたあとで鍵が変わっていたら書かずに読み直す ―― シートと同じ)。
/// ほかの本の書き込みでは読み直さない(行の無い本は読み直すたびにファイル名をメインで解析するので、スマートライブラリの集め直しや
/// メタデータ生成が何千冊も書く間、そのたびに同じ解析を繰り返していた。2026-10-01 のレビュー)。
///
/// ■ 1 つの欄に値をいくつも(2026-10-01、利用者の指示。メタデータの編集ウインドウの一覧と同じく qooMeta 0.3.0 に合わせた)
/// 値をいくつも持てる欄(著者・原作・情報。`holdsSeveralInQooViewer`)は、**値ごとに入力欄を縦に並べる**。ほかの欄は 1 つに固定
/// (タイトル・ジャンル・イベント・シリーズ・巻数。利用者の判断 2026-10-01 ―― qooMeta の「足したシリーズ」も持たない)。
/// - 欄の名前の右の「＋」で下に入力欄を足し、そこへ焦点を入れる。空にした入力欄は、焦点が離れたときに消える(一覧で段を空にしたのと同じ)。
/// - 2 つ以上ある欄の入力欄に焦点があるあいだは、名前の右に「上へ」「下へ」が出る(⌥⌘↑ / ⌥⌘↓。一覧の帯のボタンと同じ)。
///   先頭の値が、1 つしか受けない所(表示・書き出し)へ渡る。
/// 著者の入力欄は、前からの書き方どおり「、」で区切っても何人かに分かれる。
///
/// 欄の名前はメタデータの編集ウインドウの列の見出しと同じ言葉にする(巻数は「巻数(表示)」。2026-10-01、利用者の指摘)。
///
/// ■ すりガラス面
/// 見出しと欄の名前・「＋」などのアイコンは面に直に置くので輪郭を掛ける。入力欄は不透明な地を持つので掛けない。
struct HomeInspectorMetadataSection: View {
    /// 本の id(パス。BookLoader が付ける id)。
    let bookID: String
    /// 本の実体(行を作るときのブックマークと inode)。
    let sourceURL: URL
    /// 書けるか(シークレットウインドウでは false。欄は読むだけ)。
    let allowsEditing: Bool
    /// 焦点を入れる頼み(「メタデータの編集…」)の持ち主。**購読する** ―― 選んでいる本がそのまま表示されている間に頼みだけが
    /// 置かれた(同じ本をもう一度「メタデータの編集…」)とき、ほかの入力は変わらないので、購読しないとこの欄は描き直されず頼みを拾えない。
    @ObservedObject var home: WelcomeLibraryState

    @EnvironmentObject private var metadataStore: BookMetadataStore
    /// スマートライブラリの状態(`appState.smartLibrary`)へ、直している本を絞り込みに残すよう伝える(監査 SL-3)。値は読まない。
    @EnvironmentObject private var appState: AppState
    @Environment(MetadataRulesStore.self) private var rulesStore
    /// シークレットフォルダ(その中の本はメタデータを書かない。SecretFolderStore)。
    @EnvironmentObject private var secretFolders: SecretFolderStore
    @Environment(\.openSettings) private var openSettings

    /// 値をいくつも持てる欄(著者・原作・情報。`HomeInspectorMetadataModel.LineKey`)。
    private typealias LineKey = HomeInspectorMetadataModel.LineKey

    private enum Field: Hashable {
        /// 値をいくつも持てる欄の、上から `Int` 番目の入力欄。
        case line(LineKey, Int)
        case title, genre, event, series, volume, volumeSort
    }

    @FocusState private var focusedField: Field?

    /// 下書き・読み込み・書き込み(`HomeInspectorMetadataModel`。2026-12-08、段 5g でここの @State と private の関数から移した)。
    @StateObject private var model: HomeInspectorMetadataModel

    init(bookID: String, sourceURL: URL, allowsEditing: Bool, home: WelcomeLibraryState) {
        self.bookID = bookID
        self.sourceURL = sourceURL
        self.allowsEditing = allowsEditing
        self.home = home
        _model = StateObject(wrappedValue: HomeInspectorMetadataModel(bookID: bookID, sourceURL: sourceURL, allowsEditing: allowsEditing))
    }

    /// 欄が出ているか(遅らせて焦点を入れるときに、もう消えた欄へ入れない)。
    @State private var isVisible = false
    /// この欄のあるウインドウ(閉じる知らせを、このウインドウのものだけ受ける)。
    @State private var hostWindow = WeakWindowBox()
    // 欄が出ている間に本が付け替えられた先の bookID は `HomeInspectorMetadataModel.movedBookID`(2026-10-04 の監査 SL-1)。
    /// スマートライブラリの絞り込みに残させている本(`updateKeptBook`。監査 SL-3)。
    @State private var keptBookID: String?

    /// 書く・読む相手の bookID(付け替えに付いていく。`HomeInspectorMetadataModel.movedBookID`)。
    private var targetBookID: String { model.targetBookID }

    /// 焦点のある入力欄(書かずに空の入力欄を片付けるとき、そこは残す ―― `HomeInspectorMetadataModel.commit`)。
    private var focusedLine: (key: LineKey, index: Int)? {
        if case .line(let key, let index)? = focusedField { (key, index) } else { nil }
    }

    /// 欄を DB へ書く(`HomeInspectorMetadataModel.commit`)。
    private func commit() { model.commit(keeping: focusedLine) }

    var body: some View {
        let isExcluded = secretFolders.contains(path: bookID)
        VStack(alignment: .leading, spacing: 8) {
            header(isExcluded: isExcluded)
            if isExcluded {
                // シークレットフォルダの本(2026-10-03。以前の「メタデータの登録の対象外のフォルダ」を作り直したもの)。
                VStack(alignment: .leading, spacing: 4) {
                    Label("This book is in a secret folder, so its metadata is not saved.", systemImage: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Secret Folder Settings…") { [openSettings] in
                        SettingsNavigator.shared.preparePane(.secretFolders)
                        openSettings()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                .panelOutlinedContent()
            }
            fields
                .disabled(isExcluded || model.isLocked || !allowsEditing)
        }
        .onAppear {
            isVisible = true
            model.attach(.init(metadataStore: metadataStore, rulesStore: rulesStore, secretFolders: secretFolders))
            if !model.didLoad { model.load() }
            takeFocusRequest()
        }
        .onChange(of: home.inspectorFocusRequest) { _, _ in takeFocusRequest() }
        // 欄を離れたら書く(型コメント「いつ書くか」)。欄から欄へ移ったときも、離れた欄のぶんを書く。
        // 書くと DB から読み直し、空にした入力欄が詰まる・著者が「、」で分かれるので、移った先の入力欄を書いたあとの並びで
        // 指し直す(`LineAnchor`)。
        .onChange(of: focusedField) { old, new in
            updateKeptBook(isFocused: new != nil)
            guard old != nil else { return }
            let anchor = lineAnchor(new)
            commit()
            if let anchor { refocus(anchor) }
        }
        .onChange(of: metadataStore.revision) { _, _ in
            model.storeDidChange()
        }
        .onDisappear {
            isVisible = false
            commit()
            updateKeptBook(isFocused: false)
        }
        .background(WindowAccessor { window in
            if hostWindow.window !== window { hostWindow.window = window }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = hostWindow.window, (note.object as? NSWindow) === window else { return }
            commit()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            commit()
        }
        // 本の保存データが付け替えられたら、書く相手を新しい bookID へ移す ―― `HomeInspectorMetadataModel` が自分で受ける
        // (2026-10-04 のレビューの R4-1。2026-12-08、段 5g でここの onReceive から移した)。
    }

    // MARK: - 見出し

    private func header(isExcluded: Bool) -> some View {
        HStack(spacing: 6) {
            HomeInspectorSectionTitle("Metadata")
            Spacer(minLength: 0)
            // 鍵(メタデータの編集ウインドウの鍵の列と同じ意味)。押したときに書く(型コメント)。シークレットフォルダの本・シークレット
            // ウインドウでは出さない(どちらも書かない ―― 状態は欄の淡色で分かる)。
            if !isExcluded, allowsEditing {
                Button { model.toggleLock(keeping: focusedLine) } label: {
                    Image(systemName: model.isLocked ? "lock.fill" : "lock.open")
                        .panelIconButtonLabel()
                }
                .buttonStyle(.borderless)
                .disabled(!model.isLocked && !model.canLock)
                .help(model.isLocked ? "Locked: the fields can’t be changed. Unlock to edit them.".ui
                      : model.canLock ? "Lock the values in the fields.".ui
                      : "There is nothing to lock".ui)
                .accessibilityLabel(Text(model.isLocked ? "Unlock" : "Lock"))
            } else if model.isLocked {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .panelOutlinedContent()
                    .help("Locked".ui)
            }
        }
    }

    // MARK: - 欄

    private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Title", text: $model.draft.title, focus: .title)
            lineField(.authors)
            field("Genre", text: $model.draft.genre, focus: .genre)
            lineField(.source)
            field("Event", text: $model.draft.event, focus: .event)
            lineField(.info)
            field("Series", text: $model.draft.series, focus: .series)
            // 巻はシリーズの中の番号なので、シリーズ名の無い間は入れさせない(メタデータの編集ウインドウの列と同じ。
            // 利用者の指示 2026-09-22)。以前に登録した「シリーズの無い巻」は、シリーズを空にしない限り消さずに残す。
            // 名前はウインドウの列の見出しと同じ「巻数(表示)」(2026-10-01、利用者の指摘。以前は「巻数」だけで食い違っていた)。
            field("Volume (as written)", text: $model.draft.volume, focus: .volume, isEnabled: model.hasSeries,
                  help: model.hasSeries ? "" : "Give the book a series name first".ui)
            // 巻数(並べ替え用)は、シリーズ名のある本だけ(巻の表記は空でもよい)。空にすると、巻の表記から読んだ数に戻る。
            // 入力例(「1.5」)は出さない(2026-10-01、利用者の指摘: 巻数の無い本で値が入っているように見えた。一覧の列にも無い)。
            field("Volume (for sorting)", text: $model.volumeSortText, focus: .volumeSort,
                  isEnabled: model.canEditVolumeSort,
                  help: model.canEditVolumeSort ? "Empty goes back to the number read from the volume".ui
                      : "Give the book a series name first".ui)
            if model.isVolumeSortInvalid {
                // 数に読めない間、この欄だけは書かない(ほかの欄は書く ―― `commit`)。
                Text("Enter a number for the volume for sorting.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .panelOutlinedContent()
            }
        }
        // Return で確定して書く(欄を離れたときと同じ)。
        .onSubmit { commit() }
    }

    /// 欄の名前の行(名前と、右端に置くボタン)。
    private func labelRow(_ label: LocalizedStringKey, @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            Spacer(minLength: 0)
            trailing()
        }
    }

    /// 欄の名前の右の小さなアイコンのボタン(「＋」「上へ」「下へ」)。面に直に置くので輪郭を掛ける。
    private func iconButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
                .panelOutlinedContent()
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func addButton(help: String, action: @escaping () -> Void) -> some View {
        iconButton("plus", help: help, action: action).accessibilityLabel(Text(verbatim: help))
    }

    /// 焦点のある入力欄を上 / 下へ動かすボタン(⌥⌘↑ / ⌥⌘↓。焦点のある欄の名前の行にだけ出すので、同じ鍵が 2 つ出ることはない)。
    @ViewBuilder
    private func moveButtons(canMoveUp: Bool, canMoveDown: Bool, move: @escaping (Bool) -> Void) -> some View {
        iconButton("chevron.up", help: "Moves the value up (Option-Command-Up Arrow)".ui) { move(true) }
            .keyboardShortcut(.upArrow, modifiers: [.option, .command])
            .disabled(!canMoveUp)
            .accessibilityLabel(Text("Move Up"))
        iconButton("chevron.down", help: "Moves the value down (Option-Command-Down Arrow)".ui) { move(false) }
            .keyboardShortcut(.downArrow, modifiers: [.option, .command])
            .disabled(!canMoveDown)
            .accessibilityLabel(Text("Move Down"))
    }

    /// 値をいくつも持てる欄: 名前の行(「＋」と、焦点があれば「上へ」「下へ」)と、値ごとの入力欄。
    private func lineField(_ key: LineKey) -> some View {
        let shown = model.shownLines(key)
        let focusedIndex: Int? = if case .line(key, let index)? = focusedField { index } else { nil }
        return VStack(alignment: .leading, spacing: 3) {
            labelRow(key.label) {
                if let focusedIndex, shown.count > 1 {
                    moveButtons(canMoveUp: focusedIndex > 0, canMoveDown: focusedIndex < shown.count - 1) { up in
                        moveLine(key, from: focusedIndex, up: up)
                    }
                }
                addButton(help: "Add a value".ui) { addLine(key) }
            }
            ForEach(shown.indices, id: \.self) { index in
                TextField("", text: lineBinding(key, index),
                          prompt: key == .authors && shown.count == 1 ? Text("Separate several authors with 、") : nil)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .line(key, index))
                    .accessibilityLabel(Text(key.label))
                    // 欄より長い値は端が切れて見えるので、指したときに全体を出す(2026-10-12)。
                    .help(lineBinding(key, index).wrappedValue)
            }
        }
    }

    private func field(
        _ label: LocalizedStringKey, text: Binding<String>, focus: Field, prompt: Text? = nil,
        isEnabled: Bool = true, help: String = ""
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            labelRow(label)
            // 欄そのものにラベルは持たせない(上の見出しが名前になる)。読み上げのために同じ文字列の名前だけ与える。
            TextField("", text: text, prompt: prompt)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(Text(label))
                .disabled(!isEnabled)
                // 説明の無い欄は値そのもの(欄より長い値は端が切れて見える。2026-10-12)。
                .help(help.isEmpty ? text.wrappedValue : help)
        }
    }

    // MARK: - 値ごとの入力欄

    private func lineBinding(_ key: LineKey, _ index: Int) -> Binding<String> {
        Binding(
            get: { model.shownLines(key).indices.contains(index) ? model.shownLines(key)[index] : "" },
            set: { text in
                var list = model.lines[key] ?? []
                while list.count <= index { list.append("") }
                list[index] = text
                model.lines[key] = list
            }
        )
    }

    /// 入力欄を一番下に足して焦点を入れる。先に今の打ちかけを書く(書くと読み直すので、足した入力欄が消えないように)。
    /// 値の無い欄なら、出ている空の入力欄へ焦点を入れるだけ。
    private func addLine(_ key: LineKey) {
        commit()
        var list = model.lines[key] ?? []
        if list.isEmpty || list.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            // 空の入力欄が既にあれば、そこへ入れる(空の入力欄を重ねない)。
            let index = list.firstIndex { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? 0
            return focusedField = .line(key, index)
        }
        list.append("")
        model.lines[key] = list
        // 焦点は次の周回で入れる ―― 足した入力欄は、この更新ではまだ画面に無く、焦点を受けられない(使い捨てボリュームでの実機検証
        // 2026-10-01: 値のある欄で「＋」を押すと、入力欄は増えたが焦点が入らず、打った文字がどこにも入らなかった)。その間に欄が
        // 消えていたら何もしない。
        let target = Field.line(key, list.count - 1)
        DispatchQueue.main.async {
            guard isVisible, (model.lines[key]?.count ?? 0) > list.count - 1 else { return }
            focusedField = target
        }
    }

    /// 入力欄を 1 つ上 / 下へ動かし、焦点も付いていく(焦点が動くので、`onChange(of: focusedField)` が書く)。
    private func moveLine(_ key: LineKey, from index: Int, up: Bool) {
        var list = model.shownLines(key)
        let target = index + (up ? -1 : 1)
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        list.swapAt(index, target)
        model.lines[key] = list
        focusedField = .line(key, target)
    }

    /// 焦点が移った先の入力欄の目印: 欄と、その入力欄より上にある値の数(書いたあとの並びでの位置)。
    private struct LineAnchor {
        let key: LineKey
        /// 移った先の入力欄の、書く前の番号。
        let index: Int
        /// その入力欄より上にある値の数(空の入力欄は数えず、著者は「、」で分かれた数)。
        let valuesAbove: Int
        /// 移った先が空の入力欄か(書くと消えるので、同じ位置に空の入力欄を残す)。
        let isEmpty: Bool
    }

    private func lineAnchor(_ field: Field?) -> LineAnchor? {
        guard case .line(let key, let index)? = field else { return nil }
        let shown = model.shownLines(key)
        let above = shown.prefix(index).reduce(0) { $0 + valueCount(key, $1) }
        let isEmpty = !shown.indices.contains(index) || valueCount(key, shown[index]) == 0
        return LineAnchor(key: key, index: index, valuesAbove: above, isEmpty: isEmpty)
    }

    /// 1 つの入力欄が書く値の数(`editedValues` と同じ分け方)。
    private func valueCount(_ key: LineKey, _ text: String) -> Int {
        let pieces = key == .authors ? HomeInspectorMetadataModel.authors(from: text) : [text]
        return pieces.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    /// 書いたあとの並びで、移った先の入力欄を指し直す(2026-10-01 のレビュー: 著者 [A, B, C, D] の B を空にして C を押すと、
    /// 書いて詰まった [A, C, D] の 3 番目 ―― D ―― に焦点が残り、C を直すつもりで D を書き換えていた。末尾なら焦点が消えていた)。
    private func refocus(_ anchor: LineAnchor) {
        // 書いているあいだに焦点がほかへ移っていたら触らない。
        guard focusedField == .line(anchor.key, anchor.index) else { return }
        var list = model.lines[anchor.key] ?? []
        let target: Int
        if anchor.isEmpty {
            target = min(anchor.valuesAbove, list.count)
            // 値の無い欄は空の入力欄を 1 つ出している(`shownLines`)。それ以外で空の入力欄が消えていたら、同じ位置に戻す
            // (足しただけの空の入力欄は打ちかけ ―― `isDirty`)。
            let isShownEmpty = list.isEmpty && target == 0
            let isKept = list.indices.contains(target) && valueCount(anchor.key, list[target]) == 0
            if !isShownEmpty, !isKept {
                list.insert("", at: target)
                model.lines[anchor.key] = list
            }
        } else {
            target = min(anchor.valuesAbove, max(list.count - 1, 0))
        }
        if target != anchor.index { focusedField = .line(anchor.key, target) }
    }

    // MARK: - 読み込み

    /// 「メタデータの編集…」から来た頼みなら、題の欄へ焦点を入れる。コレクションの中のグリッドは選択が変わると焦点を自分へ移すが、
    /// 頼みがある間と拾った直後は控える(`WelcomeLibraryState.isInspectorTakingFocus`)。焦点を入れるのは次の周回 ―― 現れたばかりの
    /// 欄は、同じ更新の中ではまだ焦点を受けられない。その間に欄が消えていたら何もしない。
    private func takeFocusRequest() {
        guard allowsEditing, home.takeInspectorFocusRequest(for: bookID) else { return }
        DispatchQueue.main.async {
            guard isVisible else { return }
            focusedField = .title
        }
    }

    // MARK: - 書く

    /// スマートライブラリで選んでいる本を直している間は、絞り込みから外れても並びに残させる(2026-10-04 の監査 SL-3・決定 5)。
    /// 本棚(コレクションの中)も同じ ―― 直した題で検索から外れても残させる(2026-10-04 のレビューの R2-2。
    /// `WelcomeLibraryState.bookKeptWhileEditing`)。焦点が離れたら戻す(書いた値で絞り直されるのはその後)。ファイルブラウザの欄では
    /// 何もしない(並びはメタデータで絞らない)。
    /// 残させた本の id は控えておき、戻すときはそれを渡す(その間に本が付け替えられて `targetBookID` が変わっていても戻せるように)。
    /// 戻すのは両方へ(戻す側は自分が残している本のときだけ外す)。焦点がある間に画面が移っても取り残さないように。
    private func updateKeptBook(isFocused: Bool) {
        if isFocused, home.mode == .smart || home.mode == .shelf {
            guard keptBookID != targetBookID else { return }
            if let previous = keptBookID { stopKeeping(previous) }
            keptBookID = targetBookID
            if home.mode == .smart {
                appState.smartLibrary?.keepWhileEditing(targetBookID)
            } else {
                home.keepWhileEditing(targetBookID)
            }
        } else if !isFocused, let kept = keptBookID {
            keptBookID = nil
            stopKeeping(kept)
        }
    }

    private func stopKeeping(_ bookID: String) {
        appState.smartLibrary?.stopKeepingWhileEditing(bookID)
        home.stopKeepingWhileEditing(bookID)
    }
}

extension HomeInspectorMetadataModel.LineKey {
    var label: LocalizedStringKey {
        switch self {
        case .authors: "Authors"
        case .source: "Source work"
        case .info: "Info"
        }
    }
}

/// インスペクタの節の見出し(「メタデータ」「情報」)。すりガラス面に直に置く文字なので輪郭を掛ける。
struct HomeInspectorSectionTitle: View {
    let key: LocalizedStringKey

    init(_ key: LocalizedStringKey) {
        self.key = key
    }

    var body: some View {
        Text(key)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .panelOutlinedContent()
    }
}
