import AppKit
import Combine
import SwiftUI
import Synchronization

extension Notification.Name {
    /// インスペクタがタグを変えた(同じ項目を見ているほかのウインドウのインスペクタが読み直す)。`object` は変えたパス。
    static let finderTagsDidChange = Notification.Name("qooViewer.finderTagsDidChange")
}

/// タグを読む相手。
nonisolated struct HomeInspectorTagTarget: Hashable, Sendable {
    var url: URL
    /// コレクションとスマートライブラリの本のブックマーク(動いた先で読む。許可したフォルダの外の本は、このスコープの中でしか読めない)。
    var bookmark: Data?
    /// ファイルブラウザの項目なら、いま見ているフォルダ。利用者が入っていない場所として、TCC の保護下は読まない(docs/15「サンドボックスと TCC の約束」)。
    /// スマートライブラリの対象フォルダとコレクションの本は利用者が選んだ場所なので nil。
    var browsed: Browsed?

    struct Browsed: Hashable, Sendable {
        var currentFolder: URL?
    }

    /// 同じ項目か(ブックマークの更新・見ているフォルダの移動では、読み込み中に戻さない・打ちかけの名前を確定しない)。
    func isSameItem(as other: HomeInspectorTagTarget) -> Bool {
        PlaceKey(url) == PlaceKey(other.url)
    }
}

/// インスペクタが選んだ 1 件を読む口(タグと情報)。ネットワーク越しの項目は、矢印キーで選び続ける間は読まず、**アプリ全体で 1 度に 1 本**
/// (眠っている NAS で選び直すたびに `FileSystem` のスレッドを 1 本ずつ塞がない)。ローカルの項目は待たされない。
@MainActor
final class HomeInspectorReads {
    static let shared = HomeInspectorReads()
    private let turns = ReadTurns<Bool>()

    /// - Returns: 読んだ結果。要らなくなった・取り消された・応答しないなら nil。
    func read<T: Sendable>(
        at url: URL, isStillWanted: @MainActor () -> Bool = { true }, _ body: @escaping @Sendable (borrowing FileAccess) -> T
    ) async -> T? {
        // ネットワーク越しかはリンクを辿ってから決める(`~/nas → /Volumes/NAS` の下は字面ではローカル)。ここでは共有に触らない。
        guard await FileSystem.run({ access in FinderTagStore.leadsToNetworkVolume(url, access: access) }) else {
            return await FileSystem.read(at: url, body)
        }
        try? await Task.sleep(for: .milliseconds(200))
        // ほかのウインドウの頼みに順番を譲ったら(nil)、並び直す。
        while !Task.isCancelled, isStillWanted() {
            if let answer: T? = await turns.read(true, whenBusy: .latestWins, { await FileSystem.read(at: url, urgency: .soon, body) }) { return answer }
        }
        return nil
    }
}

@MainActor
final class HomeInspectorTagsModel: ObservableObject {
    /// 読めなかった理由(「タグ無し」とは区別して見せる)。
    enum Unavailable: Equatable {
        case notFound, denied, corrupted, failed
        /// 利用者が入っていない TCC の保護下なので読まなかった。
        case protectedLocation
    }

    enum Content: Equatable {
        case loading
        case tags([FinderTag])
        case unavailable(Unavailable)
    }

    /// 変更できない理由。項目は消さず淡色にする(`refusal`)。
    enum EditRefusal: Equatable {
        /// シークレットウインドウ(窓ごと見るだけなので理由は出さない)。
        case privateWindow
        /// 読み取り専用モード(`AppPreferences.refusesFileChanges`。「常にこのアプリケーションで開く」と同じ扱い)。
        case readOnlyMode
        /// 「ファイルブラウザを有効にする」が OFF(`refusesFileChanges` は読み取り専用と同じ扱いだが、読み取り専用の設定はそのファイルブラウザの設定にあり、
        /// 切っていても「読み取り専用モード」と出すと本当の理由が分からない)。
        case fileBrowserOff
        /// ネットワークボリューム(利用者の指定で見るだけ)。
        case networkVolume
        /// 読み取り専用のボリューム・書き込み権限が無い・ボリュームそのもの。
        case notWritable
    }

    @Published private(set) var content: Content = .loading
    @Published private(set) var location: FinderTagStore.Location?
    /// 最後の変更に失敗した理由。次に変更できるまで出しておく(相手が変わったら消える)。
    @Published private(set) var applyError: FinderTagStore.WriteError?

    /// 画面が見せている相手(最後に読み始めた相手)。
    private(set) var target: HomeInspectorTagTarget?
    /// 最後に読めた相手とその場所。相手が変わっても次が読めるまで残す(選び直す前の項目へ、打ちかけの名前を確定できるように)。
    private var lastRead: (target: HomeInspectorTagTarget, location: FinderTagStore.Location)?
    /// 読み直しの番号(古い読み込みの結果で新しい表示を上書きしない)。
    private var readGeneration = 0
    /// 同じ項目への変更は順に 1 つずつ(続けて足したときに、前の変更を読まないまま書かない)。
    private var edits: [URL: ItemEdits] = [:]

    /// 1 つの項目への変更。
    private final class ItemEdits {
        let queue = SerialWork()
        /// 列に並んでいる変更(頼まれた順。先頭は書いている途中かもしれない)。アプリの終了で書く(`finishEditsAtTermination`)。
        var unfinished: [(isRefused: () -> Bool, write: @Sendable (borrowing FileAccess) throws -> [FinderTag])] = []
        /// 読んでから書き終わるまでを 1 度に 1 つにする(終了の書き込みは列を通らないので、進行中の書き込みと重なると片方のタグが消えた)。
        nonisolated let writing = Mutex(())
    }

    /// 標準の色のメニューに出す名前の言語(`FinderTagColor.finderLocalization`。節を作るときに 1 回だけ引く ―― 設定と言語の照合なので、
    /// 欄に 1 文字打つたびの描き直しで引かない)。
    let finderLocalization = FinderTagColor.finderLocalization()

    private let reads: HomeInspectorReads
    /// 読む直前に `FileSystem` の上で呼ばれる(**テストのための口**: 応答しない共有の代わりに待たせ、読みの本数を数える)。
    private let beforeRead: @Sendable (HomeInspectorTagTarget) -> Void
    /// 読まない場所(`DirectoryProbe`。**テストは自分の作業フォルダを渡す**: テストホストの一時フォルダは既定の一覧では保護下)。
    private let protectedPrefixes: [String]
    private let categoryPrefixes: Set<String>

    init(
        reads: HomeInspectorReads? = nil,
        beforeRead: @escaping @Sendable (HomeInspectorTagTarget) -> Void = { _ in },
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) {
        self.reads = reads ?? .shared
        self.beforeRead = beforeRead
        self.protectedPrefixes = protectedPrefixes
        self.categoryPrefixes = categoryPrefixes
    }

    /// `target` を読む(変わったときは読み終わるまで「読み込み中」、同じ項目の読み直しなら今の表示のまま)。
    func load(_ target: HomeInspectorTagTarget) async {
        if self.target?.isSameItem(as: target) != true {
            content = .loading
            location = nil
            applyError = nil
        }
        self.target = target
        readGeneration &+= 1
        let generation = readGeneration
        let beforeRead = beforeRead
        let (prefixes, categories) = (protectedPrefixes, categoryPrefixes)
        let outcome = await reads.read(at: target.url, isStillWanted: { generation == readGeneration }) { access -> ReadOutcome in
            beforeRead(target)
            // **ブロッキングする。** ファイルブラウザの項目は、リンク(途中の段も)を**段ごとにパスの字面で確かめてから** lstat する
            // (`FileBrowserLinkResolver.followSymbolicLinks`)。先に `access`・`getxattr` で触ると、触ること自体が TCC の問い合わせになりうる。
            return Self.withAccess(target, access: access) { url in
                let followed = FileBrowserLinkResolver.followSymbolicLinks(url, access: access) { candidate in
                    guard let browsed = target.browsed else { return true }
                    return !DirectoryProbe.isOffLimitsUnentered(
                        candidate, from: browsed.currentFolder, prefixes: prefixes, categoryPrefixes: categories
                    )
                }
                switch followed {
                case .target(let real):
                    return Self.ReadOutcome(
                        reading: FinderTagStore.read(at: real, access: access), location: FinderTagStore.location(of: real, access: access)
                    )
                case .refused:
                    return Self.ReadOutcome(reading: nil, location: nil)
                case .unresolvable:
                    return Self.ReadOutcome(reading: .failed(.tooManyLinks), location: nil)
                }
            }
        }
        guard !Task.isCancelled, generation == readGeneration, self.target == target else { return }
        guard let outcome else {
            content = .unavailable(.failed)
            return
        }
        location = outcome.location
        if let location = outcome.location { lastRead = (target, location) }
        switch outcome.reading {
        case nil: content = .unavailable(.protectedLocation)
        case .tags(let tags): content = .tags(tags)
        case .notFound: content = .unavailable(.notFound)
        case .denied: content = .unavailable(.denied)
        case .corrupted: content = .unavailable(.corrupted)
        case .failed: content = .unavailable(.failed)
        }
    }

    /// 今の相手を読み直す(アプリへ戻ったとき・ほかのウインドウが変えたとき)。
    func reload() async {
        guard let target else { return }
        await load(target)
    }

    /// 変更する。断る条件は入口で見て、順番が来たときにも見直す(待っている間に読み取り専用へ切り替わりうる)。
    ///
    /// **`refusal` に渡す場所は受け付けたときの `to` のもの**。順番を待つ間に別の項目を選ぶと `location` は次の項目のもの(読み終わるまでは nil)になるので、
    /// それで判定すると前の項目への変更を黙って捨てていた。
    /// - Parameters:
    ///   - to: 変更する相手(nil なら画面が見せている相手)。
    ///   - onLateFailure: 別の項目を選んだ後に失敗したとき(その項目の欄はもう無いので、呼ぶ側が別の形で知らせる)。
    /// - Returns: 書き終わるまでの Task(テストが待つ)。断ったら nil。
    @discardableResult
    func apply(
        _ edit: FinderTagEdit, to explicitTarget: HomeInspectorTagTarget? = nil,
        refusal: @escaping @MainActor (FinderTagStore.Location?) -> EditRefusal?,
        onLateFailure: @escaping @MainActor (HomeInspectorTagTarget) -> Void = { _ in }
    ) -> Task<Void, Never>? {
        guard let target = explicitTarget ?? self.target else { return nil }
        // `target` の読めている場所(読めていなければ nil)。
        let location: FinderTagStore.Location?
        if let lastRead, lastRead.target.isSameItem(as: target) {
            location = lastRead.location
        } else {
            location = nil
        }
        guard refusal(location) == nil else {
            // 古い画面から押された(描き直しの前に切り替わった)。何も起きないまま黙らない。
            UserFeedback.beep()
            return nil
        }
        let item = edits[target.url] ?? ItemEdits()
        edits[target.url] = item
        // **ブロッキングする。**
        let write: @Sendable (borrowing FileAccess) throws -> [FinderTag] = { access in
            try item.writing.withLock { _ in
                try Self.withAccess(target, access: access) { url in try FinderTagStore.apply(edit, at: url, access: access) }
            }
        }
        item.unfinished.append((isRefused: { refusal(location) != nil }, write: write))
        // 弱く持たない: 窓を閉じるときの確定(`auxiliaryWindowPresence`)は、節が消えた後でも最後まで書く。
        return item.queue.add {
            defer { item.unfinished.removeFirst() }
            guard refusal(location) == nil else {
                UserFeedback.beep()
                return
            }
            do {
                let tags = try await FileSystem.run(write)
                NotificationCenter.default.post(name: .finderTagsDidChange, object: PlaceKey(target.url))
                guard self.target?.isSameItem(as: target) == true else { return }
                self.readGeneration &+= 1
                self.applyError = nil
                self.content = .tags(tags)
            } catch {
                guard self.target?.isSameItem(as: target) == true else {
                    UserFeedback.beep()
                    onLateFailure(target)
                    return
                }
                self.applyError = error as? FinderTagStore.WriteError ?? .failed(EIO)
                // 読めなかった・効かなかったので、ファイルの今の値を見せ直す。
                await self.reload()
            }
        }
    }

    /// 済んでいない変更を、書き終わるまでその場で待って書く(アプリの終了。この後はメインの Task が走らず、列は進まない)。
    /// 書いている途中のものも頼まれた順にもう一度当てる(足す・外すは、済んでいれば何も変えない)。待つ上限は項目ごと
    /// (1 つの場所が応答しなくても、ほかの項目は書く)。
    func finishEditsAtTermination() {
        for item in edits.values {
            let writes = item.unfinished.filter { !$0.isRefused() }.map(\.write)
            guard !writes.isEmpty else { continue }
            _ = FileSystem.waitAtTermination { access in
                for write in writes { _ = try? write(access) }
            }
        }
    }

    /// 変更できない理由(できるなら nil)。読み終わるまでは断る(読めていない一覧の上に足さない)。
    /// - Parameter fileBrowserEnabled: `refusesFileChanges` の理由の読み分けにだけ使う。
    static func refusal(
        allowsEditing: Bool, refusesFileChanges: Bool, fileBrowserEnabled: Bool, location: FinderTagStore.Location?
    ) -> EditRefusal? {
        if !allowsEditing { return .privateWindow }
        guard let location else { return .notWritable }
        // 利用者の指定はボリュームの種類なので、読み取り専用モードより先に見る(モードを切っても変えられない、と分かるように)。
        if location.isOnNetworkVolume { return .networkVolume }
        if refusesFileChanges { return fileBrowserEnabled ? .readOnlyMode : .fileBrowserOff }
        if location.isMountPoint || location.isUnwritable { return .notWritable }
        return nil
    }

    // MARK: - FileSystem の上

    nonisolated private struct ReadOutcome: Sendable {
        /// 読まなかった(TCC の保護下)なら nil。
        var reading: FinderTagStore.Reading?
        var location: FinderTagStore.Location?
    }

    /// ブックマークのスコープを開けている間に読み書きする(解けなければ記録したパスのまま。裏の解決なので繋がっていない共有へ繋ぎに行かない)。
    nonisolated private static func withAccess<T>(
        _ target: HomeInspectorTagTarget, access: borrowing FileAccess, _ body: (URL) throws -> T
    ) rethrows -> T {
        // 場所の割り出しは窓口 C(`ItemStatus.judge`)。
        guard let bookmark = target.bookmark,
              let resolved = ItemStatus.usableURL(ofBookmark: bookmark, access: access)
        else {
            return try body(target.url)
        }
        let scope = FileSystem.beginAccess(resolved)
        defer { scope.end() }
        return try body(resolved)
    }
}

/// インスペクタの「タグ」の節(2026-11-03、利用者の要望)。名前の下に置く(Finder の「情報を見る」のタグと同じ位置付け)。
///
/// - **ネットワークボリュームは見るだけ**、ほかは足す・外すができる(利用者の指定)。読み取り専用モード(既定 ON)の間とシークレットウインドウでは
///   淡色(ファイルを変えるほかの操作と同じ)。**ビューアで開いている本でも変えられる**(名前も中身も動かさない。「常にこのアプリケーションで開く」と同じ)
/// - 「タグ無し」と「読めない」を分けて出す(`FinderTagStore` の型コメント)。節は本でない項目にも出すが、ボリュームそのものには呼ぶ側が出さない
/// - ファイルブラウザの項目は TCC の保護下を読まない(`HomeInspectorTagTarget.browsed`。見ている場所と同じデスクトップ等の中を除く)
/// - 色は標準の 7 色から足す(`FinderTagColor`。Finder のタグの一覧はサンドボックスの中から読めないので、使っている名前の候補は出せない)
///
/// すりガラス面: 見出し・案内・メニューのアイコンは `.panelOutlinedContent()`。チップは不透明な地を持つので何も掛けない。
struct HomeInspectorTagsSection: View {
    /// 読む相手。nil の間は読まない(相手の手がかりを読み込み中。`HomeInspectorBookView.tagTarget`)。
    let target: HomeInspectorTagTarget?
    let allowsEditing: Bool
    /// 使える幅(長い名前のチップを収める)。
    let width: CGFloat

    @EnvironmentObject private var preferences: AppPreferences
    @EnvironmentObject private var appState: AppState
    @Environment(\.locale) private var locale
    @StateObject private var model = HomeInspectorTagsModel()
    @State private var newTagName = ""

    private var refusal: HomeInspectorTagsModel.EditRefusal? {
        HomeInspectorTagsModel.refusal(
            allowsEditing: allowsEditing, refusesFileChanges: preferences.refusesFileChanges,
            fileBrowserEnabled: preferences.fileBrowserFeatureEnabled, location: model.location
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 無いファイルの節は出さない(情報の節が「見つかりません」と言う)。外側は残す: 戻ってきたら読み直せるように。
            if model.content != .unavailable(.notFound) {
                HomeInspectorSectionTitle("Tags")
                switch model.content {
                case .loading:
                    DelayedProgressIndicator(controlSize: .small)
                case .tags(let tags):
                    if tags.isEmpty {
                        message(locale.text("No Tags"))
                    } else {
                        FlowLayout(spacing: 4) {
                            // ファイルの値なので同じ名前が 2 つあることも、名前が空のこともありうる(位置を識別子にする)。
                            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                                if !tag.name.isEmpty { HStack(spacing: 4) {
                                    HomeInspectorTagDot(color: tag.color)
                                    TruncatedText(tag.name)
                                        .font(.callout)
                                    // 変更できない間も消さず淡色(シークレットウインドウの約束。切り替わってもチップの幅が変わらない)。
                                    IconOnlyButton(systemImage: "xmark", help: "Remove Tag “\(tag.name)”") { apply(.remove(name: tag.name)) }
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(refusal == nil ? HierarchicalShapeStyle.secondary : .quaternary)
                                        .buttonStyle(.plain)
                                        .disabled(refusal != nil)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                // 不透明な地(すりガラスの色と同じになっても消えない)。
                                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor)))
                                .frame(maxWidth: width, alignment: .leading) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 4) {
                        TextField("", text: $newTagName, prompt: Text("Add Tag"))
                            .textFieldStyle(.roundedBorder)
                            .font(.callout)
                            .onSubmit { commitNewTag() }
                            .onTextEditingEnd { _ in commitNewTag() }
                        // 標準の 7 色のタグを足すメニュー。**`Menu` の label に `Text` を入れない**(.claude/rules/text-tooltips-surfaces.md)。名前はタグの実体なので Finder の言語で出す。
                        let localization = model.finderLocalization
                        Menu {
                            ForEach(FinderTagColor.menuOrder, id: \.self) { color in
                                let name = color.name(localization: localization)
                                Button {
                                    apply(.add(name: name))
                                } label: {
                                    Label {
                                        Text(verbatim: name)
                                    } icon: {
                                        Image(nsImage: HomeInspectorTagDot.menuImage(for: color))
                                    }
                                    .labelStyle(.titleAndIcon)
                                }
                                .disabled(tags.contains { $0.hasName(name) })
                            }
                        } label: {
                            Image(systemName: "tag")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .toolTip("Add Standard Tag")
                            .panelOutlinedContent()
                    }
                    // 項目は消さず淡色(シークレットウインドウの約束)。
                    .disabled(refusal != nil)
                    note
                case .unavailable(let reason):
                    switch reason {
                    case .denied: message(locale.text("qooViewer doesn’t have access to this item’s tags."))
                    case .protectedLocation: message(locale.text("Tags aren’t read for items in this protected location."))
                    case .corrupted: message(locale.text("This item’s tag data is damaged, so it can’t be shown."))
                    case .notFound, .failed: message(locale.text("This item’s tags couldn’t be read."))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: target) {
            guard let target else { return }
            await model.load(target)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.reload() }
        }
        // ほかのウインドウのインスペクタが同じ項目を変えた(自分の変更でも来るが、読み直しても同じ値が出るだけ)。
        .onReceive(NotificationCenter.default.publisher(for: .finderTagsDidChange)) { notification in
            guard let target, notification.object as? PlaceKey == PlaceKey(target.url) else { return }
            Task { await model.reload() }
        }
        // 打ちかけの名前を、選び直し・ウインドウを閉じるときに黙って捨てない(メタデータの欄と同じ)。次の項目へは持ち越さず、**打っていた項目へ**確定する
        // (SwiftUI の一覧では、別の本を選んでも欄から焦点が外れるとは限らない)。同じ項目のブックマークが更新されただけなら打ち続けられる。
        .onChange(of: target) { old, new in
            // nil → 相手(手がかりを読み終えた)は同じ項目の続き。相手 → nil は節が作り直されるときだけ(本の画面は項目ごとに作り直す)。
            if let old, let new, !old.isSameItem(as: new) { commitNewTag(to: old) }
        }
        .auxiliaryWindowPresence { isPresented in
            if !isPresented { commitNewTag() }
        }
        .onFinishingWrites {
            commitNewTag()
            model.finishEditsAtTermination()
        }
    }

    // MARK: - 足す

    /// - Parameter target: 確定する相手(nil なら画面が見せている相手。焦点が外れるのと選び直しが同じ更新で届いても、`self.target` はもう次の項目なので使わない)。
    private func commitNewTag(to target: HomeInspectorTagTarget? = nil) {
        let name = newTagName
        newTagName = ""
        guard name.nonBlank != nil else { return }
        apply(.add(name: name), to: target)
    }

    private func apply(_ edit: FinderTagEdit, to target: HomeInspectorTagTarget? = nil) {
        // この節が消えた後(窓を閉じるときの確定)にも走る。節(View)は捕まえない。
        let (allowsEditing, preferences, locale, appState) = (allowsEditing, preferences, locale, appState)
        model.apply(edit, to: target) { location in
            HomeInspectorTagsModel.refusal(
                allowsEditing: allowsEditing, refusesFileChanges: preferences.refusesFileChanges,
                fileBrowserEnabled: preferences.fileBrowserFeatureEnabled, location: location
            )
        } onLateFailure: { [weak appState] failed in
            appState?.postViewerNotice(locale.text("The tags of “%@” couldn’t be changed.", failed.url.lastPathComponent))
        }
    }

    // MARK: - 案内

    @ViewBuilder
    private var note: some View {
        if let failure = model.applyError {
            let summary = locale.text("The tags couldn’t be changed.")
            if case .failed(let code) = failure {
                message("\(summary) \(String(cString: strerror(code)))")
            } else {
                message(summary)
            }
        } else if let refusal {
            switch refusal {
            // 窓ごと見るだけなので、欄ごとに理由を出さない(docs/14「インスペクタ」)。
            case .privateWindow: EmptyView()
            case .readOnlyMode: message(locale.text("Tags can’t be changed in read-only mode."))
            case .fileBrowserOff: message(locale.text("Tags can’t be changed while the file browser is turned off."))
            case .networkVolume: message(locale.text("Tags on network volumes can only be viewed."))
            case .notWritable: message(locale.text("This item’s tags can’t be changed."))
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text)
            .secondaryNote()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelOutlinedContent()
    }
}

/// タグの色の丸。
private struct HomeInspectorTagDot: View {
    let color: FinderTagColor?

    var body: some View {
        if let color, let fill = Self.nsColor(color) {
            Circle().fill(Color(nsColor: fill)).frame(width: 9, height: 9)
        } else {
            // 色無しのタグ(Finder の一覧も輪郭だけ)。
            Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 9, height: 9)
        }
    }

    /// Finder の色(`fileLabelColors` の位置が色番号)。チップと色の数だけ描き直しのたびに引かない。
    private static let labelColors = NSWorkspace.shared.fileLabelColors

    static func nsColor(_ color: FinderTagColor) -> NSColor? {
        labelColors[safe: color.rawValue]
    }

    /// メニューの項目の丸(メニューは SwiftUI の図形を描かないので画像にする。テンプレートにしない ―― 色が消える)。色ごとに 1 枚を使い回す。
    private static let menuImages: [FinderTagColor: NSImage] = Dictionary(
        uniqueKeysWithValues: FinderTagColor.allCases.map { color in
            let fill = nsColor(color) ?? .secondaryLabelColor
            let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
                fill.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
                return true
            }
            image.isTemplate = false
            return (color, image)
        }
    )

    static func menuImage(for color: FinderTagColor) -> NSImage {
        menuImages[color] ?? NSImage()
    }
}
