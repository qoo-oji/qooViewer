import SwiftUI
import UniformTypeIdentifiers

/// ホームの右ペイン「インスペクタ」(2026-09-30、利用者の要望)。Finder のプレビュー(右ペイン)と同じ位置付けで、中央の一覧で
/// 選んでいるものを見せる。
///
/// ```
/// [帯]
/// [ファイルブラウザ / スマートライブラリ / ライブラリ(中央)] | [インスペクタ]
/// ```
///
/// ■ 並び(上から)
/// 1. 絵 ―― 本はコレクション表紙(メタデータの編集シートの表紙の面をそのまま置いた。画像のドロップ・右クリックでページ/ファイルを
///    選ぶ・デフォルトに戻す・切り取るときに残す位置)。本でないものは Finder のプレビューに揃える(動画はサムネイル。
///    `HomeInspectorItemPreview`)
/// 2. 名前(ファイル名)と、種類・サイズの 1 行
/// 3. Finder のタグ(`HomeInspectorTagsSection`。ファイル・フォルダ・本。ネットワークボリュームは見るだけ)
/// 4. 本ならメタデータの欄(その場で直せる。`HomeInspectorMetadataSection`)
/// 5. 情報(種類・サイズ・場所・作成日・変更日。Finder のプレビューと同じ項目)
///
/// ■ 何を見せるか(`HomeInspectorSubject`)
/// - ファイルブラウザ: 選んだ項目。フォルダは画像フォルダ(1 冊の本)かどうかを 1 回だけ調べる(`ShelfFolderResolver.isSingleBookFolder`)
/// - スマートライブラリ: 選んだ本・束
/// - ライブラリ: コレクションの中なら選んだ本、一覧なら選んだコレクション
/// 何も選んでいなければ「選択されていません」、2 つ以上なら数だけ。
///
/// ■ 情報とリソース(2026-10-11)
/// 上端の切り替えで、選んでいるもの(上の 1〜4)の代わりにリソースモニタ(ResourceMonitorView)を出せる
/// (`WelcomeLibraryState.inspectorMode`)。ホームではサイドパネルが出ないので、ホームの機能のメモリ・ディスクの使い方を
/// 見る場所がここ。「メタデータの編集…」は「情報」へ戻す。
///
/// ■ 出し入れ
/// `WelcomeLibraryState.isInspectorShown`(3 つの画面で共通)。3 つの機能が全部 OFF のホームには無い。右クリックの
/// 「メタデータの編集…」は、その本を選んでインスペクタを出し、題の欄に焦点を入れる(以前の 1 冊ぶんのシートの代わり)。
///
/// ■ シークレットウインドウ
/// 見るだけ(メタデータの欄は淡色、表紙はドロップ・右クリックを受けない)。保存データへ書かない約束(AppState.isPrivateWindow)。
///
/// ■ すりガラス面
/// ホーム全体が `PanelSurface.welcome`。文字・アイコン → `.panelOutlinedContent()`(部品ごと)、入力欄・絵 → 何も掛けない。
struct HomeInspectorPane: View {
    @ObservedObject var home: WelcomeLibraryState
    @ObservedObject var fileBrowser: FileBrowserState
    @ObservedObject var smartLibrary: SmartLibraryViewState
    /// 保存データへ書けるか(シークレットウインドウでは false)。
    let allowsEditing: Bool

    @EnvironmentObject private var collectionStore: CollectionStore
    @Environment(\.locale) private var locale

    @EnvironmentObject private var appState: AppState

    /// ペインの幅(`onGeometryChange` で測る)。
    @State private var paneWidth: CGFloat = WelcomeLibraryState.defaultInspectorWidth
    /// 表紙への画像のドロップの受け口(列に 1 つ。HomeInspectorCoverDrop の型コメント)。
    @State private var coverDrop = HomeInspectorCoverDrop()

    var body: some View {
        VStack(spacing: 0) {
            modePicker
            WelcomeSeparator(axis: .horizontal)
            switch home.inspectorMode {
            case .info:
                let width = max(0, paneWidth - Self.horizontalPadding * 2)
                Group {
                    switch subject {
                    case .none:
                        PaneMessage(text: Text("No Selection"))
                    case .multiple(let count):
                        PaneMessage(systemImage: "square.on.square", text: Text(verbatim: locale.text("%lld items", count)))
                    case .fileBrowserEntry(let entry, let effective, let currentFolder):
                        HomeInspectorScroll {
                            HomeInspectorFileBrowserItem(
                                entry: entry, effective: effective, currentFolder: currentFolder, width: width,
                                allowsEditing: allowsEditing, home: home
                            )
                        }
                        .id(entry.id)
                    case .smartBook(let book):
                        HomeInspectorScroll {
                            HomeInspectorBookView(
                                book: .smart(book), width: width, allowsEditing: allowsEditing, home: home
                            )
                        }
                        .id(book.id)
                    case .smartGroup(let name, let bookCount):
                        HomeInspectorScroll {
                            VStack(spacing: 12) {
                                Image(systemName: "books.vertical")
                                    .font(.system(size: 56, weight: .light))
                                    .foregroundStyle(.secondary)
                                    .panelOutlinedContent()
                                    .frame(height: 110)
                                HomeInspectorTitle(
                                    name: name,
                                    subtitle: locale.text("%lld books", bookCount)
                                )
                            }
                        }
                        .id(name)
                    case .collectionItem(let id):
                        // モデルは渡さず id と本の id だけ(別のウインドウが外すと、持っていたモデルを読んで落ちる ―― 以前のシートの
                        // 監査 2026-09-09。本の面は描くたびに id から引き直す)。
                        if let item = collectionStore.item(withID: id) {
                            HomeInspectorScroll {
                                HomeInspectorBookView(
                                    book: .collectionItem(id: id, bookID: item.bookID), width: width, allowsEditing: allowsEditing,
                                    home: home
                                )
                            }
                            .id(id)
                        } else {
                            PaneMessage(text: Text("No Selection"))
                        }
                    case .collection(let id):
                        if let collection = collectionStore.collection(withID: id),
                           let library = collection.libraryID.flatMap({ collectionStore.library(withID: $0) }) {
                            HomeInspectorScroll {
                                HomeInspectorCollectionView(collection: collection, library: library, width: width, home: home)
                            }
                            .id(id)
                        } else {
                            PaneMessage(text: Text("No Selection"))
                        }
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .resources:
                // ホームの画面にはこのウインドウの本が無いので、「この本」の詳しい行は出ない(ほかのウインドウの本は
                // 「ビューア」のまとまりに出る)。
                ResourceMonitorView(fetchBookSnapshot: nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
            // この領域の中の**入力を受けない所**(余白・文字・絵)をクリックしたら、この領域の中で編集中の入力欄のフォーカスを外す。
            //
            // ホームのインスペクタのメタデータの欄は、欄を離れたときに書き、「＋」で足したまま空の入力欄は離れたときに消す
            // (HomeInspectorMetadataSection)。ところが AppKit は、クリックされたビューがファーストレスポンダを受け取れるときしか
            // フォーカスを移さないので、インスペクタの余白をクリックしても入力欄のフォーカスは残り、空の入力欄も消えなかった
            // (利用者の指摘)。`FocusReleasingField` は 1 つの欄に付けてウインドウのどこのクリックでも外すが、こちらは
            // 領域に 1 つ付け、**その領域の中のクリックだけ**を見る(一覧のクリックなどは AppKit のふつうのフォーカス移動に任せる)。
            //
            // ボタン・ほかの入力欄・スクロールバー(`NSControl`)と、編集中の入力欄そのもの(フィールドエディタ `NSText`)へのクリックでは
            // 外さない ―― 「上へ」「下へ」はフォーカスのある入力欄を動かすボタンで、押す前に外すと動かす相手が無くなる。
            // イベントは消費しない。
            .background(ClickWatch(events: [.leftMouseDown]) { area, window, event in
                guard area.contains(event.locationInWindow) else { return false }
                guard let content = window.contentView, let frameView = content.superview else { return true }
                var hit = content.hitTest(frameView.convert(event.locationInWindow, from: nil))
                while let view = hit {
                    if view is NSControl || view is NSText { return false }
                    hit = view.superview
                }
                return true
            })
            // 列に付ける受け口と、表紙の枠を測る座標空間。
            .environment(\.homeInspectorCoverDrop, coverDrop)
            .coordinateSpace(.named(HomeInspectorCoverDrop.coordinateSpace))
            .onDrop(of: [.fileURL], delegate: HomeInspectorDropDelegate(coverDrop: coverDrop, appState: appState))
            // ドラッグの最中に列が消えたら(本を開いた・インスペクタを隠した)、離れた知らせが来ないことがあるので、縁の強調を下ろす。
            .onDisappear { [weak appState] in
                if appState?.isInnerFileDropTargeted == true { appState?.isInnerFileDropTargeted = false }
            }
    }

    static let horizontalPadding: CGFloat = 14

    /// 上端の「情報 / リソース」の切り替え(2026-10-11、利用者の要望: ホームでもリソースモニタを見られるように。
    /// WelcomeLibraryState.inspectorMode)。**サイドパネルのモード切替と同じアイコンのボタン**(`PanelModeIconButton`。
    /// リソースは `SidePanelMode.resources` と同じアイコン ―― 利用者の指示: 同じ機能なのに表記が違うと混乱する)。名前はツールチップ。
    /// 後ろのウインドウではホームの操作列と同じく薄くする(.claude/rules/text-tooltips-surfaces.md)。
    private var modePicker: some View {
        HStack(spacing: 6) {
            PanelModeIconButton(systemImage: "info.circle", isSelected: home.inspectorMode == .info, help: "Info") {
                home.inspectorMode = .info
            }
            PanelModeIconButton(
                systemImage: SidePanelMode.resources.systemImage, isSelected: home.inspectorMode == .resources,
                help: SidePanelMode.resources.titleKey
            ) {
                home.inspectorMode = .resources
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .dimsInInactiveWindow()
    }

    /// いま選んでいるもの。
    private var subject: HomeInspectorSubject {
        switch home.mode {
        case .browser:
            let entries = fileBrowser.selectedEntries
            guard let first = entries.first else { return .none }
            guard entries.count == 1 else { return .multiple(entries.count) }
            return .fileBrowserEntry(first, effective: fileBrowser.effective(first), currentFolder: fileBrowser.currentFolder)
        case .smart:
            return HomeInspectorSubject.smart(selection: smartLibrary.selection.ids, items: smartLibrary.gridItems)
        case .shelf:
            // 相手は**表示中 ∩ 選択**(ゴミ箱・メニューと同じ。2026-10-04、監査 H-1)。中にいるかどうかも、開いているコレクションを
            // 引けるかで見る(消えた棚の id が残っている間に一覧の選択を「選択されていません」と出さない。監査 H-2)。
            if let opened = home.openedCollectionID, collectionStore.collection(withID: opened) != nil {
                let ids = home.targetItemIDs
                guard let first = ids.first else { return .none }
                return ids.count == 1 ? .collectionItem(first) : .multiple(ids.count)
            }
            let ids = home.targetCollectionIDs
            guard let first = ids.first else { return .none }
            return ids.count == 1 ? .collection(first) : .multiple(ids.count)
        case .classic:
            return .none
        }
    }
}

/// インスペクタが見せるもの(`HomeInspectorPane` の型コメント「何を見せるか」)。
/// `indirect` は、大きな中身を写すコードを減らすため(値の意味は変わらない。`FileOperationError` と同じ)。
indirect enum HomeInspectorSubject: Equatable {
    case none
    case multiple(Int)
    /// ファイルブラウザの項目。`effective` は記号リンク・エイリアスの先(本かどうか・メタデータはこちらで見る。
    /// Finder と同じく、リンクは先の項目として扱う ―― 右クリックの「メタデータの編集…」と同じ)。
    case fileBrowserEntry(FileBrowserEntry, effective: FileBrowserEntry, currentFolder: URL?)
    case smartBook(SmartBook)
    case smartGroup(name: String, bookCount: Int)
    case collectionItem(UUID)
    case collection(UUID)

    /// スマートライブラリの選択から。リスト表示で開いた束の中の本は並び(`gridItems`)の直下に無いので、束の中も探す。
    static func smart(selection ids: Set<String>, items: [SmartGridItem]) -> HomeInspectorSubject {
        guard let id = ids.first else { return .none }
        guard ids.count == 1 else { return .multiple(ids.count) }
        if id.hasPrefix(SmartGridItem.bookIDPrefix) {
            let path = String(id.dropFirst(SmartGridItem.bookIDPrefix.count))
            for item in items {
                switch item {
                case .book(let book) where book.id == path:
                    return .smartBook(book)
                case .group(_, _, let books):
                    if let book = books.first(where: { $0.id == path }) { return .smartBook(book) }
                default:
                    break
                }
            }
            return .none
        }
        for item in items where item.id == id {
            if case .group(_, let name, let books) = item { return .smartGroup(name: name, bookCount: books.count) }
        }
        return .none
    }
}

/// インスペクタの縦のスクロール(中身は上から詰める)。
private struct HomeInspectorScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) {
            content
                .padding(.horizontal, HomeInspectorPane.horizontalPadding)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollIndicators(.automatic)
    }
}

// MARK: - ファイルブラウザの項目

/// ファイルブラウザで選んだ項目 1 つ。本(書庫・PDF・EPUB・画像フォルダ)なら本の面、それ以外は Finder のプレビューの形。
private struct HomeInspectorFileBrowserItem: View {
    let entry: FileBrowserEntry
    let effective: FileBrowserEntry
    let currentFolder: URL?
    let width: CGFloat
    let allowsEditing: Bool
    let home: WelcomeLibraryState

    /// 本かどうか。ファイルは名前で決まり、フォルダは画像フォルダかを 1 回だけ調べる(調べる間は nil)。
    @State private var isBook: Bool?
    /// 「メタデータの編集…」の頼みで本と分かったフォルダのパス。調べ終わりが後から「本でない」を書いても、これを優先する
    /// (頼みは欄が拾うと消えるので、頼みそのものは後で見られない)。
    @State private var bookPathConfirmedByRequest: String?

    var body: some View {
        Group {
            if isBook == true {
                HomeInspectorBookView(
                    book: .fileBrowser(entry: effective, displayed: entry, currentFolder: currentFolder),
                    width: width, allowsEditing: allowsEditing, home: home
                )
            } else {
                // 調べている間(nil)も、本でないものと同じ形で出しておく(絵・名前・情報は同じ。本と分かったら表紙とメタデータに替わる)。
                HomeInspectorPlainItemView(entry: entry, effective: effective, currentFolder: currentFolder, width: width,
                                           allowsEditing: allowsEditing)
            }
        }
        // リンクの先が後から解けて `effective` が変わったら決め直す(一覧はリンクの先を読み込みの後で解く ―― FileBrowserState.resolveLinkTargets)。
        .task(id: effective) {
            if effective.isVolume || effective.isPackage {
                isBook = false
            } else if !effective.isDirectory {
                isBook = effective.isBookFile
            } else if home.hasInspectorFocusRequest(for: effective.url.path) || bookPathConfirmedByRequest == effective.url.path {
                // 右クリックの「メタデータの編集…」から来た: その入り口が画像フォルダであることを確かめてから頼みを置いている
                // (FileBrowserActions.editMetadata)。読み直さない(ネットワーク越しのフォルダでも本として出せる)。
                isBook = true
            } else {
                // 利用者が入っていないフォルダの中を自分から読むので、ファイルブラウザの約束に従う(docs/15「サンドボックスと TCC の約束」):
                // ネットワーク越しのボリュームは読まない(矢印キーで選ぶたびに共有へ取りに行き、眠っている NAS では 1 つごとに 30 秒
                // FileSystem を塞ぐ)、TCC の保護下の場所は見ているフォルダと同じ場所のときだけ(読むと許可のダイアログが出る)。
                // 読まなかったフォルダは本でないものとして出す(右クリックの「メタデータの編集…」なら、確かめたうえで本として出る)。
                // 判定そのものは子フォルダの中を全部読まない `ShelfFolderResolver.isSingleBookFolder`(右クリックと同じ)。
                let url = effective.url
                guard DirectoryProbe.mayReadUnentered(url, from: currentFolder, mountTable: FileSystem.volumes()) else {
                    isBook = false
                    return
                }
                isBook = nil
                let result = await FileSystem.read(at: url, urgency: .soon) { ShelfFolderResolver.isSingleBookFolder(url, access: $0) } ?? false
                guard !Task.isCancelled else { return }
                // 調べている間に「メタデータの編集…」で本と分かっていたら、そちらを残す(欄が出て頼みを拾ったあとで消さない)。
                isBook = result || bookPathConfirmedByRequest == url.path
            }
        }
        // 選んだままのフォルダに「メタデータの編集…」の頼みだけが置かれたときも本として出し直す。選択が変わらないので
        // `effective` も変わらず、上の決め直しは走らない(2026-10-01 のレビュー: ネットワーク越し・TCC の保護下の画像フォルダを
        // 選んだまま右クリックの「メタデータの編集…」を押すと、本でない形のまま欄が出ず、頼みも拾われずに残っていた)。
        // `home` は購読しない(ほかの値の変化でこの面を描き直さない)ので、頼みだけを受け取る。
        .onReceive(home.$inspectorFocusRequest) { _ in
            // 選んでいるフォルダへの頼みが来ていたら、本として出す(頼みを置いた入り口が、本であることを確かめている ―― `decide`)。
            guard effective.isDirectory, !effective.isVolume, !effective.isPackage,
                  home.hasInspectorFocusRequest(for: effective.url.path) else { return }
            bookPathConfirmedByRequest = effective.url.path
            if isBook != true { isBook = true }
        }
    }
}

/// 本でない項目(Finder のプレビューの形: 絵・名前・情報)。
private struct HomeInspectorPlainItemView: View {
    let entry: FileBrowserEntry
    /// 記号リンク・エイリアスの先(タグはこちら。本の面と同じく、リンクは先の項目として扱う)。
    let effective: FileBrowserEntry
    let currentFolder: URL?
    let width: CGFloat
    let allowsEditing: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        let facts = HomeInspectorFileFacts(entry: entry)
        VStack(spacing: 14) {
            HomeInspectorItemPreview(
                entry: entry, currentFolder: currentFolder, width: width, maxHeight: HomeInspectorBookView.maxCoverHeight,
                savesToDisk: allowsEditing
            )
            HomeInspectorTitle(
                name: entry.displayName, subtitle: HomeInspectorFormat.subtitle(kind: facts.kind, size: facts.size, locale: locale)
            )
            // ボリュームそのものにタグは付かない(Finder の情報を見るにも無い)。
            if !effective.isVolume {
                HomeInspectorTagsSection(
                    target: HomeInspectorTagTarget(url: effective.url, browsed: .init(currentFolder: currentFolder)),
                    allowsEditing: allowsEditing, width: width
                )
            }
            HomeInspectorFileInfoSection(
                facts: facts, folderSizePolicy: entry.isVolume ? .never : .ifReadable(currentFolder: currentFolder)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - コレクション

/// ライブラリの一覧で選んだコレクション 1 つ(札の絵・名前・冊数・情報)。
private struct HomeInspectorCollectionView: View {
    let collection: CollectionRow
    let library: LibraryRow
    let width: CGFloat
    let home: WelcomeLibraryState

    /// 表紙の切り出し位置が変わったら描き直す。
    @StateObject private var layoutChange = LayoutChangeRedraw()
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @Environment(\.locale) private var locale

    var body: some View {
        // 札はほぼ正方形(CollectionTile の型コメント)。表紙と同じ高さの上限で抑える。
        let side = min(width, HomeInspectorBookView.maxCoverHeight)
        VStack(spacing: 14) {
            CollectionTile(
                collection, in: library, sort: home.itemSort, size: side, collectionStore: collectionStore,
                coverExtractor: coverExtractor, layoutStore: layoutStore, appearance: appearance
            )
            .frame(width: side)
            .allowsHitTesting(false)
            HomeInspectorTitle(
                name: collection.name,
                subtitle: locale.text("%lld books", collectionStore.itemCount(in: collection))
            )
            HomeInspectorInfoSection(rows: rows)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var rows: [HomeInspectorInfoRow] {
        var rows: [HomeInspectorInfoRow] = [
            .init(label: "Collection Group", value: library.displayName(language: locale)),
        ]
        if let folder = collection.autoFolderURL {
            // 同期しているコレクションでは「同期フォルダ」と出す(足すだけなら「自動登録フォルダ」)。
            rows.append(.init(label: collection.isSynced ? "Sync Folder" : "Auto-Add Folder", value: HomeInspectorFormat.abbreviated(folder.path),
                              help: folder.path, symbol: folderAccess.isPathCovered(folder) ? nil : "folder.badge.questionmark"))
        }
        rows.append(.init(label: "Created", value: HomeInspectorFormat.date(collection.createdAt, locale: locale)))
        rows.append(.init(label: "Modified", value: HomeInspectorFormat.date(collection.updatedAt, locale: locale)))
        return rows
    }
}
