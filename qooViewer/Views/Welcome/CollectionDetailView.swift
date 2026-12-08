import AppKit
import QooMetaKit
import Combine
import CoreGraphics
import SwiftUI

/// コレクションの中(改善要望5)。登録した本のカバーを並べる。
///
/// クリックで選び、ダブルクリック・Return・⌘↓ で開く(2026-09-27、ホームの操作の統一。環境設定「クリック 1 回で開く」なら
/// 1 回で開く。規則は HomeGridInteraction)。⌘↑・Esc・見出しの ‹ で一覧へ戻る。選んだ本は、右クリック・Delete キー・
/// メニューバーの「ホーム」からコレクションから外せる(本の実体は消えない。2026-12-05 までは編集モードの中のゴミ箱)。
///
/// カバーの下に何を書くかは**アプリ全体の設定**(環境設定「外観」→「ウェルカム画面」。
/// `AppPreferences.collectionCoverCaptionStyle`)。既定は**何も書かない** ―― カバーがそのまま
/// 見出しになるうえ、名前を添えると1冊あたりの高さが増えて一覧性が落ちるため。書かない設定でも
/// どの本かはツールチップ(`.help`)で確かめられる。
///
/// ■ 実体が見つからない本
/// 一覧を描くたびにディスクを触ることはせず、CollectionStoreが非同期に更新している
/// 存在確認の結果(cachedFileExists)で淡く描くだけにする。実際に開こうとした瞬間に初めて
/// ブックマークを解決し、そこで見つからなければアラートを出す。
struct CollectionDetailView: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 削除を取り消せるようにする積み場所(DataUndoStack。2026-09-27、監査 34)。
    @Environment(\.dataUndoStack) private var dataUndo
    /// 同期の見つからない本・フォルダの一覧(帯の「確認…」で出す。nil = 出していない)。
    @State private var syncSweep: CollectionStore.MissingBookSweep?
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var autoFolderScanner: CollectionAutoFolderScanner
    @EnvironmentObject private var layoutStore: LayoutStore
    /// 右クリックの「本の書き出し」(2026-09-23)。
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    /// **値は読まない。**タイトル(caption(for:)と並び順「タイトル」)は
    /// `collectionStore.titleResolver`から取るが、あちらはpublishしないキャッシュなので、
    /// メタデータ/フォーマットが変わったときに描き直すための購読としてここに残す
    /// (外すと、別のウインドウでタイトルを登録してもこの画面の文字と並びが古いまま残る)。
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @EnvironmentObject private var readingStates: ReadingStateStore
    /// 規則(qooMeta)も同じ理由で読む(`body` で中身の印を読んで、変わったら描き直させる)。
    @Environment(MetadataRulesStore.self) private var rulesStore
    @EnvironmentObject private var preferences: AppPreferences
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var launchCoordinator: LaunchCoordinator
    @Environment(\.openWindow) private var openWindow
    /// 右クリックの「ファイルブラウザで開く」(改善要望7 段階 8)。本を開いていないウインドウなので、このウインドウの
    /// ウェルカム画面がファイルブラウザに切り替わる(FileBrowserReveal)。
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState
    let collection: BookCollectionValue
    /// このコレクションが属するライブラリ。`collection.libraryID`から窓口で引けもするが(2026-12-08、段 5e-C まで `collection.library`)、カバーの
    /// 縦横比のように**必ず要る**値の出どころがOptionalだと描き分けが増えるため、
    /// 帯で選択中のものを呼び出し側(WelcomeLibraryPane)から渡してもらう。
    let library: BookLibraryValue
    let allowsEditing: Bool

    private static let spacing: CGFloat = 16
    /// グリッドの外周の余白。
    private static let gridPadding: CGFloat = 24
    private static let coverByteBudget = 96 * 1024 * 1024

    var cellImageBudget = LazyCellImageBudget.ViewState(byteBudget: coverByteBudget, memoryUsageRole: .collectionItemCells)
    /// グリッドの見えている大きさ。帳簿の下限セル数(minimumCellCount)を見積もるためだけに持つ。
    @State private var gridSize: CGSize = .zero
    @State private var isRenaming = false
    /// 開こうとしたが実体が見つからなかった本。
    ///
    /// **モデルの参照ではなくidと表示名で持つ**(監査で指摘 2026-09-09)。アラートを出している間に
    /// 別のウインドウがその本を外してsaveすると、`CollectionItem`本体を持ったままでは、次の
    /// 描き直しで消えた行の属性を読んで落ちる(SwiftDataの "model instance was invalidated")。
    /// 削除するときはidから引き直し、無ければ黙って何もしない。
    @State private var missingBook: MissingBook?
    /// 開く・Finder に表示するなどの前の、本 1 冊の確かめ(メインの外。CollectionItemOpenProbe の型コメント。
    /// 2026-09-27、表示の切り替えの監査の 11)。確かめている本のカバーに回転表示を出す。
    @State private var openTracker = CollectionItemOpenTracker()

    /// `.layoutDataDidChange` が届くたびに増やす数。本体の評価の中で読む(2026-12-08、段 5c ―― それまでは「増やすだけで読まない」と書いて
    /// 実際に読んでいなかった。読まない `@State` は変わっても描き直しの契機にならない。切り出し位置の描き直しは SwiftData の行の観測に頼っていた)。
    ///
    /// カバーの切り出し位置は本ごとの上書き(BookLayoutSettings)から読んでいるが、LayoutStoreは
    /// その変更で`objectWillChange`を出さない ―― レイアウトの読み取りは頻繁なので、published を
    /// 「レイアウト情報を持つ本の集合が変わったとき」だけに絞ってある(LayoutStore.
    /// refreshLayoutBookID のコメント)。そのため、通知を自分で拾って body を組み直す必要がある。
    /// 拾わないと、メタデータ編集で位置を変えても**次に何かをクリックするまで絵が変わらない**
    /// (ユーザー指摘 2026-09-09)。
    @State private var layoutRevision = 0

    /// 余白から帯を引いてまとめて選ぶための入れ物(MarqueeSelection参照。`@State`で持つだけで
    /// 購読しない理由はCollectionGridViewの同じ宣言のコメント)。
    @State private var marquee = MarqueeSelection()
    /// 検索欄の焦点(メニューバーの「検索」⌘Fで入れる)。
    @FocusState private var isSearchFocused: Bool
    /// グリッドがキーの行き先か(「編集」▸「コピー」⌘C を受ける。2026-09-23)。カバーを押す・選び直すと入る。
    @FocusState private var isGridFocused: Bool
    /// このコレクションそのものの削除の確認を出しているか(メニューバーの「ホーム」▸「コレクションを削除…」。
    /// 一覧の右クリックと違い、中にいるときは開いているコレクションが相手)。
    @State private var isDeletingCollection = false
    /// コレクションの設定のポップオーバー(LibraryPaneControls.isShowingSettingsのコメント)。
    @State private var isShowingSettings = false
    /// 出している「本の書き出し」のシート(2026-09-23)。
    @State private var exportRequest: HomeBookExportRequest?
    /// 右クリックの相手の枠(HomeContextMenuTargetBorder)。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    /// 頭文字で選ぶ(type-select)の入力の控え。
    @State private var typeSelect = HomeTypeSelect()

    /// 「本が見つかりません」の対象(missingBookのコメント参照)。
    ///
    /// `reason`は開こうとして失敗した時点で割り出したもの(CollectionItemOpenProbe。中身は CollectionStore.location(forItemID:) と同じ
    /// 割り出しを、2026-09-27 からメインの外で)。
    /// **「見つからない」の理由は1つではない**ので、文言を分けるために持つ ―― 外付けを
    /// 外しているだけなら「削除」を勧めるべきではないし、ブックマークが使えなくなっただけなら
    /// 実体はまだあるかもしれない(BookLocationの型コメント参照)。
    private struct MissingBook {
        let id: UUID
        let title: String
        let reason: BookLocation
    }

    /// 「本が見つかりません」の題。理由ごとに書き分ける(MissingBook.reason参照)。Finder のエイリアスの元が見つからないときの
    /// アラートと同じく、**題 1 文で本の名前と理由を言い、本文は付けない**(ダイアログの作法 ―― docs/09。スマートライブラリと同じ文)。
    private var missingBookTitle: String {
        BookNotFoundText.title(name: missingBook?.title ?? "", reason: {
            switch missingBook?.reason {
            case .volumeUnavailable: .volumeNotConnected
            case .unreachable: .unreadable
            // .missing(ボリュームは付いているのに実体に届かない)と、確認が間に合っていない場合。
            default: .missing
            }
        }(), locale: locale)
    }

    private func presentMissingBook() {
        guard let missing = missingBook else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = missingBookTitle
        alert.addButton(withTitle: String(localized: "OK", language: locale))
        // 「場所を指定…」(2026-12-06、計画の段 4。仕様 §4)。並びは Finder のエイリアスの元が見つからないダイアログ(右から「OK」
        // 「エイリアスを修正…」「エイリアスを削除」)に合わせる。理由が「見つからない」のときだけ(未接続・読めないときは、繋げば・許可すれば
        // 戻る。ゴミ箱の中も、戻せば付いていく)。付け替えは保存データへの書き込みなので、シークレットウインドウでは出さない(削除と同じ)。同期しているコレクションでも出す
        // (付け替えは手での追加・削除ではない)。
        // ゴミ箱の中の本には出さない(戻せば付いていく ―― FileJudgement.Status.offersLocating)。
        let canLocate = allowsEditing && missing.reason == .missing
            && collectionStore.item(withID: missing.id).map { collectionStore.fileRecords.offersLocating(forMissingPath: $0.bookID) } == true
        if canLocate {
            alert.addButton(withTitle: String(localized: "Locate…", language: locale))
        }
        // 削除はDBへの書き込みなので、シークレットウインドウでは出さない
        // (当時のお気に入りが見つからないときのアラートと同じ判断)。
        // フォルダと同期しているコレクションでも出さない(手では外せない。見つからない本は同期の確認の一覧で尋ねる)。
        let canRemove = allowsEditing && !collection.isSynced
        if canRemove {
            let remove = alert.addButton(withTitle: String(localized: "Remove from Collection", language: locale))
            remove.hasDestructiveAction = true
        }
        let response = WindowSheet.runAsFinderDialog(alert)
        let locateResponse: NSApplication.ModalResponse? = canLocate ? .alertSecondButtonReturn : nil
        let removeResponse: NSApplication.ModalResponse? = canRemove
            ? (canLocate ? .alertThirdButtonReturn : .alertSecondButtonReturn) : nil
        if response == locateResponse, let item = collectionStore.item(withID: missing.id) {
            let locating = FileLocating(
                fileRecords: collectionStore.fileRecords, collectionStore: collectionStore, undo: dataUndo, locale: locale)
            let bookID = item.bookID, name = item.title
            missingBook = nil
            Task { @MainActor in _ = await locating.locate(bookID: bookID, name: name) }
            return
        }
        if response == removeResponse,
           let item = collectionStore.item(withID: missing.id) {
            // 確認を出している間に別のウインドウが消していることがあるので、idから引き直す。その間に同期を始めたコレクションからは
            // 外さない(手では外せない ―― 理由を知らせる)。
            let owner = item.collectionID.flatMap { collectionStore.collection(withID: $0) }
            if owner?.isSynced == true {
                appState.postViewerNotice(
                    CollectionStore.syncedRemoveRefusal(collectionName: owner?.name ?? "", locale: locale))
            } else {
                DataUndoStack.removeItems([item], in: collectionStore, recordingOn: dataUndo)
            }
        }
        missingBook = nil
    }

    /// 検索欄の文字列を照合できる形にしたもの。空欄ならnil(絞り込まない)。
    private var searchQuery: LibrarySearchQuery? {
        LibrarySearchQuery(state.searchText)
    }

    /// いま出ている本(検索で絞り込んだ後)。全選択・マーキー・右クリックの対象はすべてこれ
    /// (見えていないものに手を出さない決まり。WelcomeLibraryState.searchText参照)。
    /// インスペクタで直している本は、検索から外れても欄に焦点がある間は残す(`WelcomeLibraryState.bookKeptWhileEditing`。
    /// 2026-10-04 のレビューの R2-2)。
    private var items: [CollectionItemValue] {
        collectionStore.items(inCollectionID: collection.id, sort: state.itemSort, matching: searchQuery,
                              keeping: state.bookKeptWhileEditing)
    }

    /// このカバーで残す位置(本ごとの上書き ?? ライブラリの既定。CollectionGridViewと同じ)。
    /// `layoutRevision` を読んで、指定が変わったら描き直させる(2026-12-08、段 5c。以前は増やすだけで読んでいなかった。スマートライブラリの画面と同じ形)。
    /// 今は窓口の口も本体の評価の中で行の属性を読むので SwiftData の行の観測でも描き直されるが、保存先を載せ替えた後も描き直すための契機(段 5c のレビュー R5c-2)。
    private func cropAnchor(for item: CollectionItemValue) -> CoverCropAnchor {
        _ = layoutRevision
        return layoutStore.coverCropAnchor(forBookID: item.bookID) ?? library.coverCropAnchor
    }

    var body: some View {
        // 規則が変わったら描き直す(未登録の本のタイトルは規則で決まる。上の rulesStore のコメント)。
        let _ = rulesStore.rules.contentHash
        VStack(spacing: 0) {
            header
            syncAttention
            if items.isEmpty {
                if searchQuery != nil, collectionStore.itemCount(inCollectionID: collection.id) > 0 {
                    WelcomeNoMatchesMessage(textKey: "No books match the search.")
                } else {
                    emptyMessage
                }
            } else {
                grid
            }
        }
        .sheet(isPresented: $isRenaming) {
            if let library = collection.libraryID.flatMap({ collectionStore.library(withID: $0) }) {
                CollectionNameSheet(
                    kind: .renameCollection,
                    initialName: collection.name,
                    isDuplicate: { name in
                        collectionStore.hasCollectionNamed(name, inLibraryID: library.id, excludingID: collection.id)
                    },
                    onCommit: { name, _ in collectionStore.rename(collectionID: collection.id, to: name) }
                )
            }
        }
        // Finder のエイリアスの元が見つからないときと同じ、ウインドウから切り離したダイアログ(右の「OK」が既定、左に赤い
        // 「コレクションから削除」。docs/09「ダイアログとシートの作法」)。
        .task(id: missingBook?.id) { presentMissingBook() }
        .onReceive(NotificationCenter.default.publisher(for: .layoutDataDidChange)) { _ in
            layoutRevision &+= 1
        }
        // 並びが変わったら選択を並びに絞る(WelcomeLibraryState.showItems。監査 H-1)。本を開いて戻ったときも一度通す(initial)。
        .onChange(of: items.map(\.id), initial: true) { _, order in
            state.showItems(order)
        }
        // 自動登録フォルダを見に行く契機のひとつ(CollectionAutoFolderScannerの型コメント参照)。
        // ウェルカム画面のonAppearは一覧から中へ入るときには走らないため、ここでも呼ぶ ――
        // 開いた棚がその場で埋まるのが、この機能のいちばん見えるところなので。
        .onAppear { autoFolderScanner.scheduleScan() }
        // メニューバーの「ホーム」メニューから(WelcomeLibraryState.menuRequestのコメント)。右クリック・ゴミ箱と同じ経路で開く。
        .onChange(of: state.menuRequest) { _, _ in
            handleMenuRequest()
        }
    }

    private func handleMenuRequest() {
        guard let kind = state.takeMenuRequest(where: {
            switch $0 {
            case .renameCollection(let id): id == collection.id
            case .deleteCollections(let ids): ids == [collection.id]
            case .removeItems, .focusSearch, .showSettings, .showItemInFinder, .showItemInFileBrowser: true
            default: false
            }
        }) else { return }
        switch kind {
        case .showSettings where allowsEditing:
            isShowingSettings = true
        case .renameCollection where allowsEditing:
            isRenaming = true
        case .deleteCollections where allowsEditing:
            isDeletingCollection = true
        case .removeItems(let ids) where allowsEditing:
            removeItems(ids)
        case .focusSearch:
            isSearchFocused = true
        case .showItemInFinder(let id):
            withExistingURL(ofItemWithID: id) { FinderReveal.reveal($0) }
        case .showItemInFileBrowser(let id):
            withExistingURL(ofItemWithID: id) { revealInFileBrowser($0) }
        default:
            break
        }
    }

    /// 本の実体のURLを解決して渡す。見つからなければ「本が見つかりません」を出す(右クリックの各項目と同じ)。
    private func withExistingURL(ofItemWithID id: UUID, perform: @escaping @MainActor (URL) -> Void) {
        guard let item = collectionStore.item(withID: id) else { return }
        withExistingURL(of: item, perform: perform)
    }

    /// 本の実体のURLを解決して渡す。見つからなければ「本が見つかりません」を出す(開く・右クリックの各項目の共通の入口)。
    ///
    /// **解決と在るかの確かめはメインの外で**(2026-09-27、表示の切り替えの監査の 11)。以前はここで
    /// `CollectionStore.resolvedExistingURL(for:purpose: .userOpen)` と `location(for:)`(今の `location(forItemID:)`)をメインで呼んでいて、眠っている・
    /// 応答しない NAS の本を開こうとすると、SMB のタイムアウト(約 30 秒)まで何も出ないまま固まった
    /// (CollectionItemOpenProbe の型コメント)。いまは待つ間もアプリは動き、長引けばカバーに回転表示が出る。
    /// `perform` は待った後に呼ばれるので、**モデル(`CollectionItem`)をそこで読まない** ―― 必要な値は呼ぶ前に写し取る
    /// (待つ間に別のウインドウが外していれば、モデルは使えなくなっている。missingBook のコメントと同じ理由)。
    ///
    /// 待った後は、ライブラリ機能が ON のままか(と、`stillWanted` があればそれ)を確かめる(2026-10-04 の監査 O-8 = SP-10)。
    private func withExistingURL(
        of item: CollectionItemValue, stillWanted: (@MainActor () -> Bool)? = nil,
        perform: @escaping @MainActor (URL) -> Void
    ) {
        let material = CollectionItemOpenProbe.Material(item, store: collectionStore)
        let preferences = preferences
        let appState = appState
        openTracker.resolve(material, stillWanted: {
            preferences.libraryFeatureEnabled && (stillWanted?() ?? true)
        }, onNotFound: { location in
            missingBook = MissingBook(id: material.itemID, title: material.title, reason: location)
        }, onTimedOut: { [weak appState] in
            appState?.postViewerNotice(
                RecentFilesStore.OpenFailure.timedOut.message(name: material.title, locale: preferences.effectiveLocale)
            )
        }, perform)
    }

    private var header: some View {
        // 左に戻るボタン、中央に検索欄、右に操作列(WelcomePaneHeaderLayout参照)。
        //
        // 左と上下の余白は**戻るボタンが自分の押せる範囲として持つ**(backButtonのコメント)ので、
        // 行の余白は右だけ。検索欄の中央は、持たせた左の余白ぶんを勘定に入れて求める
        // (leadingInset)。
        WelcomePaneHeaderLayout(leadingInset: Self.backButtonHitSlop.width) {
            titleArea

            WelcomeSearchField(text: $state.searchText, prompt: "Search Books", focus: $isSearchFocused)

            LibraryPaneControls(
                // フォルダと同期しているコレクションでは、足す・外すを淡色にして理由を出す(BookCollection.isSynced。2026-12-05)。
                addHelp: collection.isSynced ? "This collection is synced with a folder. Books are added by putting them in that folder." : "Add Books…",
                onAdd: {
                    state.addingBooks = .init(
                        collectionID: collection.id, name: collection.name,
                        libraryID: collection.libraryID ?? UUID()
                    )
                },
                canAdd: !collection.isSynced,
                sort: $state.itemSort,
                // 本の行には「更新日時」に相当する情報が無い(CollectionStore.items(inCollectionID:sort:))。
                // 「タイトル」を出すのはこの画面だけ(ユーザー要望 2026-09-10。
                // ItemSortOptionの型コメント参照)。ファイル名と並べて見せるため、
                // 同じ文字の基準どうしを隣に置く。本のファイルの「作成日」「変更日」
                // (ユーザー要望 2026-09-13。Finderと同じ値)も、日付の基準として追加日の後ろに。
                sortFields: [.name, .title, .dateAdded, .dateCreated, .dateModified],
                size: $state.coverSize,
                sizeRange: WelcomeLibraryState.coverSizeRange,
                sizeHelp: "Cover Size",
                collection: collection,
                allowsEditing: allowsEditing,
                home: state,
                isShowingSettings: $isShowingSettings
            )
        }
        .padding(.trailing, 16)
        // 後ろのウインドウでは操作列を薄くする(InactiveWindowDimming)。
        .dimsInInactiveWindow()
        // 「コレクションから削除」は確認を出さない(2026-09-27、監査 34。⌘Z で取り消せるようになったので、Finder の「ゴミ箱に入れる」と
        // 同じく確認なしでその場で外す。以前は 1 冊でも確認を出していた)。
    }

    /// 見出しの左側: 戻るボタン(と、検索で絞り込んでいる間の「出ている数 / 全体」)。
    private var titleArea: some View {
        HStack(spacing: 8) {
            backButton
                // ボタンが右に持った4ptぶん、名前との間隔を詰める(見た目の間隔は従来の8pt)。
                .padding(.trailing, -4)
            // コレクションの名前はここに出さない(2026-12-05、利用者の判断)。どのコレクションに居るかは左ペインの一覧の選択と
            // タイトルバーから読め、同じ情報のために場所を使っていた(ファイルブラウザの操作列からフォルダ名を外したのと同じ)。
            // それまでは名前を出し、編集モード中は押すと名前を変えるシートが出た ―― 名前の変更は、左ペインの行の右クリックと
            // メニューバーの「ホーム」▸「コレクションの名前を変更…」から(シートはこの画面が持つ。isRenaming)。
            // 冊数は、検索で絞り込んでいる間だけ「出ている数 / 全体」を出す ―― 絞り込みが効いていることと、どれだけ残って
            // いるかが見出しだけで読める。絞り込んでいない間の冊数は左ペインの行の右端に出ているので、名前と一緒に外した
            // (戻るボタンの隣に数字だけが残ると、何の数か読めない)。
            if searchQuery != nil {
                Text("\(items.count) / \(collectionStore.itemCount(inCollectionID: collection.id))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .panelOutlinedContent()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 「本が見つかりません」(body)・本の削除(header)とは別の階層に付ける ―― 同じビューに`.alert`を2つ
        // 重ねると片方しか出ないことがある。文言は一覧の右クリックの「削除…」と同じ(CollectionGridView)。
        .alert("Delete the collection “\(collection.name)”?", isPresented: $isDeletingCollection) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                // 先に一覧へ戻す(WelcomeLibraryPaneは消えたコレクションなら黙って一覧を出すが、消した行を
                // この画面が描き直しで読まないよう、idを先に外しておく)。
                let id = collection.id
                state.openedCollectionID = nil
                // 確認を出している間に別のウインドウが消していることがあるので、idから引き直す。
                if let target = collectionStore.collection(withID: id) {
                    DataUndoStack.deleteCollections(collectionIDs: [target.id], in: collectionStore, recordingOn: dataUndo)
                }
            }
        } message: {
            Text("Book files aren’t deleted.")
        }
    }

    /// 一覧へ戻るボタン(ユーザー要望 2026-09-13: 見た目はそのままで、押せる範囲を広げる)。
    ///
    /// 見た目はSidePanelNavButton(32×28のアイコンボタン)と同じ。押せる範囲だけを、見出しの
    /// 行の高さいっぱい(上下の余白ぶん)と左の余白、名前との間まで広げてある ―― 画面の左上の角へ
    /// 向かってポインタを投げたとき、少し外れても押せるように(Fittsの法則。端に近いものほど
    /// 外れにくい)。広げたぶんは透明な余白で、描画は1ptも変えない。
    ///
    /// **余白はレイアウト上の大きさとして持たせる。** 最初は余白を足して`contentShape`を掛け、
    /// 負の余白で元の大きさへ戻す形にしたが、実物では広げたところを押しても何も起きなかった
    /// (実測 2026-09-13)。SwiftUIの当たり判定はビューの枠の外まで伸びない。そのため見出しの行は
    /// 左と上下の余白を持たず、このボタンがその余白ぶん大きくなっている(header参照)。
    /// ホバーの淡い地は出さない ―― 他のアイコンボタンと同じく、押せることは形とツールチップで伝える。
    private var backButton: some View {
        Button {
            // 出てきたコレクションを一覧で選んだ状態にする(⌘↑・Esc と同じ。WelcomeLibraryState.leaveCollection)。
            state.leaveCollection()
        } label: {
            Image(systemName: "chevron.backward")
                .panelIconButtonLabel()
                .padding(.vertical, Self.backButtonHitSlop.height)
                .padding(.leading, Self.backButtonHitSlop.width)
                .padding(.trailing, 4)
                .contentShape(Rectangle())
        }
        // `.borderless`はAppKitのボタンとして描かれ、当たり判定がボタンの枠に閉じる(contentShapeで
        // 外へ広げても効かない)。SwiftUI側で判定させるため、押している間だけ淡くする自前の
        // スタイルにする。
        .buttonStyle(PressDimmingButtonStyle())
        .help("Back to Collections")
    }

    /// 戻るボタンの当たり判定を外へ広げる量(一覧側の見出しの余白 横16・縦8 と同じ)。
    private static let backButtonHitSlop = CGSize(width: 16, height: 8)

    /// 本をコレクションから外す(確認なし。⌘Z で取り消せる ―― DataUndoStack)。
    private func removeItems(_ ids: [UUID]) {
        // メニューからの要求は別のウインドウの操作の後に届くことがあるので、idから引き直す。**いま並んでいる本だけ**
        // (メニューの値を作った後で検索・別のウインドウの操作で隠れた本を外さない。監査 H-1)。
        let shown = Set(items.map(\.id))
        let targets = ids.filter(shown.contains).compactMap { collectionStore.item(withID: $0) }
        // 1 冊も残らなければ鳴らす(押したのに黙って何もしない、にしない。2026-10-04 のレビューの R2-6)。
        guard !targets.isEmpty else { return UserFeedback.beep() }
        // フォルダと同期しているコレクションからは、手では外さない(BookCollection.isSynced。ボタンと右クリックは淡色に
        // してあるが、メニューバーの項目やキーから来たときのために、ここでも断って理由を知らせる)。外す相手があるときだけ
        // 言う(何も選ばずに Delete を押しただけなら、上で鳴らすだけ)。
        guard !collection.isSynced else {
            UserFeedback.beep()
            appState.postViewerNotice(CollectionStore.syncedRemoveRefusal(collectionName: collection.name, locale: locale))
            return
        }
        DataUndoStack.removeItems(targets, in: collectionStore, recordingOn: dataUndo)
        state.clearSelection()
    }

    /// 帳簿の下限セル数: 画面内に収まりうるカバーの数(列数 × 見えている行数 + 先読み分)の3倍
    /// (CollectionGridView.minimumCellCountと同じ理由・同じ見積もり方。以前は定数24だった)。
    private var minimumCellCount: Int {
        LazyCellImageBudget.minimumCellCount(
            visibleSize: gridSize,
            cellWidth: state.coverSize,
            cellHeight: state.coverSize / library.coverAspectRatio.value + captionHeight,
            spacing: Self.spacing, padding: Self.gridPadding
        )
    }

    /// カバーの下の文字のぶんの高さ(出さない設定なら0)。1行ぶんの概算 + VStackの間隔で、
    /// 見えている行数の見積もり(上のminimumCellCount)にだけ使う
    /// (ThumbnailGridViewがキャプションのぶんを見込むのとまったく同じ式)。
    private var captionHeight: CGFloat {
        guard appearance.collectionCoverCaptionStyle != .none else { return 0 }
        return (appearance.collectionCoverCaptionFontSize * 1.3).rounded(.up) + 4
    }

    /// グリッドの作り直しの鍵(下の`.id`とマーキーの控えの捨て方の両方が使う)。
    private var gridID: String {
        "\(collection.id.uuidString)-\(cellImageBudget.epoch)"
    }

    private var grid: some View {
        // 列はスライダーの値ちょうどの幅で並べる(CollectionGridView.gridと同じ理由・同じ作り。
        // WelcomeGridColumns参照)。
        GeometryReader { proxy in
            let columns = WelcomeGridColumns(
                availableWidth: proxy.size.width, itemWidth: state.coverSize,
                spacing: Self.spacing, padding: Self.gridPadding
            )
            ScrollView {
                LazyVGrid(columns: columns.gridItems(alignment: .top), spacing: Self.spacing) {
                    ForEach(items, id: \.id) { item in
                        cell(for: item)
                            // 帯の当たり判定に使う矩形を知らせる(MarqueeSelection参照)。
                            .marqueeCell(item.id, in: marquee)
                    }
                }
                // 列数ぶんに絞って中央へ(CollectionGridView.gridの同じ箇所のコメント参照)。
                .frame(width: columns.contentWidth)
                .frame(maxWidth: .infinity)
                .padding(Self.gridPadding)
                // 余白(カバーの隙間・外周・最後の行より下)から帯を引いてまとめて選べる。カバーの上で押し始めたドラッグは
                // カバーのもの(本の運び出し)。いつでも・選び直し・余白のクリックで外す(CollectionGridView の同じ箇所のコメント)。
                .marqueeSelectable(
                    marquee,
                    isEnabled: true,
                    minimumHeight: gridSize.height,
                    selection: $state.selectedItemIDs,
                    shownIDs: { Set(items.map(\.id)) },
                    mode: .replacing,
                    onBackgroundClick: {
                        state.selectedItemIDs = []
                        isGridFocused = true
                    }
                )
                // コレクションが変わったときも作り直して、前のコレクションのカバーを手放す
                // (CollectionGridViewの同じ`.id`のコメント参照)。
                .id(gridID)
            }
            // 本を開いて戻ってきたときは、離れたときの位置から(2026-09-27。HomeScrollMemory)。
            .homeScrollRestoration(state.scrollMemory, key: WelcomeLibraryState.scrollKey(collection: collection.id))
        }
        // ピンチでカバーの大きさを変える(ユーザー要望 2026-09-13。welcomeGridPinch参照)。
        .welcomeGridPinch(scrollBox: marquee.scrollBox) { [weak state] magnification in
            state?.resizeCovers(byMagnification: magnification)
        }
        // 物理マウスホイール1ノッチで「設定したグリッドの行数」ぶん動かす(ユーザー要望 2026-09-23。
        // HomeWheelScroll)。1行ぶん = カバーの高さ + 下の文字 + 行間(高さの式は minimumCellCount と同じ)。
        .homeGridWheelScroll(
            scrollBox: marquee.scrollBox,
            distancePerNotch: (state.coverSize / library.coverAspectRatio.value + captionHeight + Self.spacing)
                * CGFloat(appearance.homeGridWheelScrollRows)
        )
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            gridSize = size
        }
        // 「編集」▸「コピー」(⌘C。2026-09-23、利用者の指示)。選んでいる本をコピーする(2026-09-27 からは編集モードに関係なく)。
        // 焦点の枠は描かない(選択の枠がある。スマートライブラリのグリッドと同じ)。キーは動かない外枠で受ける
        // (CollectionGridView の同じ箇所のコメント)。
        .focusable()
        .focusEffectDisabled()
        .focused($isGridFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKey(press)
        }
        .onCommand(#selector(NSText.copy(_:))) {
            copySelectedItems()
        }
        // 「編集」▸「すべてを選択」(⌘A)。いま出ているぶんだけ。
        .onCommand(#selector(NSResponder.selectAll(_:))) {
            state.itemSelection.selectAll(order: items.map(\.id))
        }
        // 選び直したら(帯でまとめて選ぶ・「すべてを選択」のボタンも)、そのまま ⌘C が効くようにグリッドへ焦点を移す。
        // 右クリックの「メタデータの編集…」で選び直したときは移さない(インスペクタの題の欄が焦点を取る。2026-09-30)。
        .onChange(of: state.selectedItemIDs) { _, selection in
            // 左の一覧にキーの行き先が在る間は取らない(左の矢印キーで移ってきたとき)。ただし**帯を引いて選んでいる最中**
            // (マウスのボタンを押したまま選択が変わった)なら取る ―― 左の行を押して入った後に帯で選ぶと、Delete・矢印・⌘A が
            // 左の一覧へ行ったままだった(15 回目のコードレビュー)。
            let isMarqueeing = NSEvent.pressedMouseButtons & 1 != 0
            if !selection.isEmpty, !state.isInspectorTakingFocus(), !state.isCollectionSidebarFocused || isMarqueeing {
                isGridFocused = true
            }
        }
        // 画面に出たらキーの行き先にする(コレクションへ入った・一覧へ戻った直後から矢印キー・Return・⌘↑ が効くように。
        // Finder がウインドウの一覧に焦点を置くのと同じ)。
        // 左の一覧を矢印キーで動かして入ってきたときは取らない(WelcomeLibraryState.isCollectionSidebarFocused)。
        .onAppear { if !state.isCollectionSidebarFocused { isGridFocused = true } }
        // 左の一覧で Tab を押した(焦点をこちらへ)。
        .onChange(of: state.collectionContentFocusSerial) { _, _ in isGridFocused = true }
        // 並ぶものが総入れ替えになったら、帯が覚えている矩形を捨てる(コレクションの
        // 切り替え・グリッドの作り直し)。`.id`より外に付ける理由はCollectionGridView参照。
        .onChange(of: gridID) { marquee.forgetFrames() }
        // 右クリックの「本の書き出し」(2026-09-23)。ほかのシートとは別の階層に付ける ―― 同じビューに2つの.sheetを重ねると、
        // 片方しか出ないことがある(SwiftUIの既知の癖)。
        .background {
            Color.clear.homeBookExportSheet($exportRequest, allowsCoverSelection: allowsEditing)
        }
        // 同期の見つからない本・フォルダの一覧(帯の「確認…」)。書き出しのシートとも別の階層に付ける(上と同じ理由)。
        .background {
            Color.clear
                .sheet(item: $syncSweep) { sweep in
                    MissingBooksCleanupSheet(
                        sweep: sweep,
                        // 閉包は積み場所と状態を弱く掴む(シートの部品が閉じた後も最後の閉包を持つことがある ―― ContentView の
                        // 起動時の一覧と同じ。2026-10-25 のリークの点検)。
                        onRemove: { [collectionStore, weak undo = dataUndo, weak home = state, openedID = collection.id] books, collections in
                            // 開いているこのコレクションを削除するなら、先に一覧へ戻す(消した行で描き直さない ―― 左ペインの
                            // 「削除…」と同じ順番)。
                            // 削除が決まったもの(今も同期フォルダが見つからないもの)だけを見る ―― 一覧を出している間にフォルダが
                            // 戻ったコレクションは削除されない。
                            let deleting = collectionStore.missingBookSweepPlan(sweep, books: [], collections: collections)
                                .collectionIDs
                            if deleting.contains(openedID) { home?.leaveCollection() }
                            DataUndoStack.applyMissingBookSweep(
                                sweep, books: books, collections: collections,
                                in: collectionStore, recordingOn: undo)
                        },
                        onCancel: {},
                        onLocate: { [collectionStore, weak undo = dataUndo, locale] book in
                            await FileLocating(
                                fileRecords: collectionStore.fileRecords, collectionStore: collectionStore, undo: undo, locale: locale
                            ).locate(bookID: book.path, name: book.title).relocatedFromPaths
                        }
                    )
                }
        }
    }

    private func cell(for item: CollectionItemValue) -> some View {
        let isSelected = state.selectedItemIDs.contains(item.id)
        let shape = RoundedRectangle(
            cornerRadius: CollectionCoverThumbnail.cornerRadius(forWidth: state.coverSize),
            style: .continuous
        )
        return VStack(spacing: 4) {
            CollectionCoverThumbnail(
                item: item,
                coverStore: collectionStore.coverStore,
                aspectRatio: library.coverAspectRatio,
                anchor: cropAnchor(for: item),
                fit: library.coverFit,
                displayWidth: state.coverSize,
                exists: collectionStore.cachedFileExists(forItemID: item.id),
                isExtracting: coverExtractor.inFlightItemIDs.contains(item.id),
                coverRevision: collectionStore.coverRevision(forItemID: item.id),
                onImageRetained: { image in
                    cellImageBudget.note(retaining: image, minimumCellCount: minimumCellCount)
                }
            )
            // 選択中の枠と印(CollectionTileと同じ形・同じ理由。輪郭の扱いは
            // SelectionEmphasisBorder の型コメント参照)。**カバーにだけ掛ける** ――
            // 下の文字まで枠で囲むと、選んだ範囲がカバー1枚に見えなくなる。
            .overlay {
                SelectionEmphasisBorder(shape: shape, isFocused: isGridFocused)
                    .opacity(isSelected ? 1 : 0)
            }
            .panelOutlinedAccent(in: shape, isEnabled: isSelected)
            // 右クリックの相手の枠(常に置いたまま色だけ変える ―― HomeContextMenuTargetBorder)。
            .overlay {
                HomeContextMenuTargetBorder(shape: shape, isTarget: isContextTarget(item))
            }
            // 開く前の確かめが長引いている本(眠っている NAS へ繋ぎに行っている等)。以前は何も出ないまま固まっていた
            // (withExistingURL(of:) のコメント。2026-09-27、表示の切り替えの監査の 11)。カバーの上に置くのですりガラス面の
            // 輪郭は要らないが、どんな絵の上でも見えるように不透明な地の上に描く。
            .overlay {
                if openTracker.resolvingItemID == item.id {
                    ProgressView()
                        .controlSize(.small)
                        .padding(8)
                        .background(Color(nsColor: .windowBackgroundColor), in: Circle())
                }
            }

            // カバーの下の文字(設定が「表示しない」なら行ごと出さない)。すりガラス面に
            // 直接置く文字なので輪郭が要る(CLAUDE.mdの表)。
            if let caption = caption(for: item) {
                Text(caption)
                    .font(.system(size: appearance.collectionCoverCaptionFontSize))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .panelOutlinedContent()
            }
        }
        .contentShape(Rectangle())
        .help(help(for: item))
        // クリックで選び、ダブルクリックで開く(HomeGridInteraction。編集モードでも同じ)。
        .onTapGesture { clicked(item) }
        .contextMenuHover(id: item.id.uuidString, in: contextHighlight)
        // Finder などへ運ぶと本がコピーされる(2026-09-23、利用者の指示。HomeBookTransfer.swift の冒頭)。
        .homeBookDragSource { beginDrag(from: item) }
        .contextMenu {
            // 相手(表示中 ∩ 選択)は押したときに求める。メニューの中身はセルの body と一緒に組まれるので、ここで求めると
            // すべて選択の後は見えているセルの数 × 全冊の絞り込みになった(2026-10-05 の効率の監査 B8)。
            // 1冊を相手にする操作は、複数選んでいる間は**選べないようにする**(ユーザー指摘
            // 2026-09-09)。押せてしまうと、右クリックした1冊だけに効くのか選んだ全部に効くのかが
            // 画面から読めない。まとめてできるのは「コレクションから削除」だけ。
            let isSingle = isSingleContextTarget(item)
            BookOpenContextMenuItems(
                onOpen: { open(item) },
                onOpenIn: { destination in
                    // 並びは押した時点のもの(待つ間に並びが変わっても、見ていた並びをたどる)。
                    let sequence = BookSequence.collection(items, opening: item)
                    withExistingURL(of: item) { url in
                        BookWindowOpener.open(
                            BookOpenRequest(url, sequence: sequence),
                            to: destination, from: appState,
                            launchCoordinator: launchCoordinator, openWindow: openWindow
                        )
                    }
                }
            )
            .disabled(!isSingle)
            openWithMenu(for: item, isEnabled: isSingle)
            Divider()
            // 「コピー」(2026-09-23、利用者の指示)。選んだ本をまとめてコピーできる(Finder へ貼るとコピーになる)。
            // 編集モードを条件にしない(棚をいじる操作ではない)。シークレットウインドウでも使える(何も記録しない)。
            Button("Copy") { copy(contextTargets(for: item)) }
            Divider()
            // 「Finderで開く」(ユーザー要望 2026-09-09)。**編集モードを条件にしない** ――
            // 棚をいじる操作ではなく、その本がどこにあるかを見るだけの操作なので。
            //
            // 実体のURLはここで解決する。コレクションが持っているのはセキュリティスコープ付きの
            // ブックマークで、`isDirectory`を控えてはいない(履歴と違う点)。解決したURLを
            // そのまま渡せば`FinderReveal`の既定の経路が種別を判定できる
            // (FinderReveal.reveal(_:isDirectory:)のコメント参照)。
            Button("Show in Finder") {
                withExistingURL(of: item) { FinderReveal.reveal($0) }
            }
            .disabled(!isSingle)
            // 環境設定「ファイルブラウザを有効にする」がOFFの間は出さない(RevealInFileBrowserAction.isFeatureEnabled)。
            if revealInFileBrowser.isFeatureEnabled {
                Button("Show in File Browser") {
                    withExistingURL(of: item) { url in
                        // 待つ間に「ファイルブラウザを有効にする」が OFF になっていたら何もしない(CLAUDE.md: await の後で確かめ直す)。
                        guard preferences.fileBrowserFeatureEnabled else { return }
                        revealInFileBrowser(url)
                    }
                }
                .disabled(!isSingle)
            }

            // 「メタデータの編集」は**編集モードを条件にしない**(ユーザー指摘 2026-09-09)。
            // 棚から本を出し入れする操作ではなく、その1冊の中身を整える操作なので、モードの
            // 奥に置く理由が無い(コレクショングループの名前の変更と同じ判断。CollectionGroupDialogs.allowsEditing参照)。
            // シークレットウインドウでは淡色(保存データへの書き込み。項目ごと消すのは機能が OFF のときだけ ―― 利用者の決定 2026-09-23。
            // 以前はシークレットウインドウでは消していた)。
            Divider()
            // 押すと、その本を選んでインスペクタ(右ペイン)を出し、題の欄へ焦点を入れる(2026-09-30、利用者の指示。以前は 1 冊ぶんの
            // シートを出していた)。見つからない本でも欄は直せる(DB の行はパスで引く。場所はインスペクタの情報が「見つかりません」と出す)。
            Button("Edit Metadata…") {
                guard allowsEditing else { return }
                state.itemSelection.select(item.id)
                state.revealInspector(editingMetadataOf: item.bookID)
            }
            .disabled(!allowsEditing || !isSingle)
            // 「本の書き出し」(2026-09-23、ファイルブラウザ・ビューアの右クリックと同じ)。書き出し自体は保存データを書かないので、
            // シークレットウインドウでも使える(カバーの選択は淡色、ページ一覧のディスクキャッシュも読み書きしない)。
            BookExportMenu(isEnabled: isSingle && exportRequest == nil) { format in startExport(item.id, format: format) }
            // コレクションから外す操作は、いつでも出す(2026-12-05 に編集モードを無くした。確認は出さず、⌘Z で取り消せる)。
            // 書き込みなので、シークレットウインドウでは淡色。フォルダと同期しているコレクションでも淡色(手では外せない)。
            //
            // **「別のコレクションへ移す」は置かない**(2026-09-09に一度入れて同日に撤回した)。
            // 自動登録フォルダを持つコレクションから本を移しても、次の走査でそのまま戻ってくる
            // ―― 移動が成立したりしなかったりする操作は、右クリックの一項目としては読めない。
            // 移したいときは、移す先へ本を足してから元から外す(左ペインの行へドラッグすれば足せる)。
            Divider()
            Button("Remove from Collection", role: .destructive) {
                removeItems(contextTargets(for: item).map(\.id))
            }
            .disabled(!allowsEditing || collection.isSynced)
        }
    }

    // MARK: - このアプリケーションで開く

    /// 「このアプリケーションで開く」(2026-09-14、ユーザー要望。ファイルブラウザの右クリックと同じ中身)。
    ///
    /// **候補は名前だけで引く**(`.contextMenu` の中身はセルの本体評価の一部として組まれるので、ここでディスクに触らない。
    /// BookOpenContextMenuItems の型コメント)。本は書庫・PDF・EPUB のファイルか、画像のフォルダのどちらかなので、
    /// 記録してあるパスの拡張子で見分ける。ブックマークの解決は選ばれてから。
    /// 複数選んでいる間は押せない(ほかの 1 冊向けの項目と同じ)。`.contextMenu` の中の `Menu` には `.disabled` が
    /// 効かないので、押せない `Button` で描く(FileBrowserDisabledSubmenu の型コメント)。
    @ViewBuilder
    private func openWithMenu(for item: CollectionItemValue, isEnabled: Bool) -> some View {
        let title = String(localized: "Open With", language: locale)
        if isEnabled {
            let path = item.bookID
            let name = (path as NSString).lastPathComponent
            let isFile = isArchiveFile(name) || isPDFFile(name) || isEpubFile(name)
            // `URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する(2026-10-11 の規約監査)。向きは名前で決めたものを渡す。
            let applications = OpenWithApplications.shared.applications(
                for: URL(filePath: path, directoryHint: isFile ? .notDirectory : .isDirectory), isDirectory: !isFile, isPackage: false
            )
            let itemID = item.id
            Menu(title) {
                FileBrowserMenuNodeItems(nodes: OpenWithApplications.shared.menuNodes(
                    for: applications, locale: locale,
                    open: { application in openItem(itemID, withApplicationAt: application) },
                    chooseOther: {
                        OpenWithApplications.chooseApplication(locale: locale, itemNames: [name]) { application in
                            openItem(itemID, withApplicationAt: application)
                        }
                    }
                ))
            }
        } else {
            FileBrowserDisabledSubmenu(title: title)
        }
    }

    /// 選んだアプリで本を開く。コレクションが持つのはセキュリティスコープ付きのブックマークなので、スコープを開けたまま
    /// 渡し、アプリが受け取り終えてから閉じる(開けていないと、サンドボックスが相手のアプリへ読み取りの許可を渡せない)。
    /// 失敗はアラートで知らせる(HomeBookOpenWith.open。スマートライブラリの右クリックと共有)。
    private func openItem(_ itemID: UUID, withApplicationAt application: URL) {
        guard let item = collectionStore.item(withID: itemID) else { return }
        withExistingURL(of: item) { url in
            HomeBookOpenWith.open(url, withApplicationAt: application, scoped: true, locale: locale)
        }
    }

    /// 「本の書き出し」▸ 形式。保存先の決め方はファイルブラウザ・ビューアの右クリックと同じ(FileBrowserBookSheet.Export.make)。
    /// 本はブックマークから解決した URL で渡す(書き出しがスコープを開けて読む。BookExportViewModel.exportOne)。
    private func startExport(_ itemID: UUID, format: BookExportFormat) {
        guard exportRequest == nil, let item = collectionStore.item(withID: itemID) else { return }
        let bookID = item.bookID
        withExistingURL(of: item) { url in
            // 待つ間に別の書き出しを始めていたら重ねない(下の Task の後の確かめと同じ)。
            guard exportRequest == nil else { return }
            startExport(url: url, bookID: bookID, format: format)
        }
    }

    private func startExport(url: URL, bookID: String, format: BookExportFormat) {
        let name = url.lastPathComponent
        Task {
            guard let export = await FileBrowserBookSheet.Export.make(
                url: url, bookID: bookID, isDirectory: !(isArchiveFile(name) || isPDFFile(name) || isEpubFile(name)),
                format: format, preferences: preferences, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                metadataStore: metadataStore, readingStates: readingStates, collectionStore: collectionStore,
                usesPageListCache: allowsEditing
            ), exportRequest == nil else { return }
            // ウインドウを閉じたら取り消す(TW-6。AppState.trackHomeBookExport)。
            appState.trackHomeBookExport(export.viewModel)
            exportRequest = HomeBookExportRequest(export: export)
        }
    }

    // MARK: - コピー・ドラッグ(2026-09-23)

    /// 「編集」▸「コピー」(⌘C)。選んでいる本(いま出ているぶん)。選んでいなければ鳴らす。
    private func copySelectedItems() {
        let targets = items.filter { state.selectedItemIDs.contains($0.id) }
        guard !targets.isEmpty else {
            UserFeedback.beep()
            return
        }
        copy(targets)
    }

    /// 本の実体をペーストボードへ(HomeBookPasteboard)。ブックマークの解決と在るかの確かめは FileIO の上で(何冊もあり、
    /// ボリュームへの問い合わせになる。StoredBookLocator)。見つかった本だけを載せ、1冊も無ければ
    /// 「本が見つかりません」。
    private func copy(_ targets: [CollectionItemValue]) {
        let requests = targets.map {
            (id: $0.id, material: collectionStore.locatorMaterial(forItemID: $0.id)
                ?? StoredBookLocator.Material(bookID: $0.bookID, bookmarks: []))
        }
        Task { @MainActor in
            let resolved = await FileIO.perform {
                let context = FileJudgement.Context.current()
                return requests.map {
                    (id: $0.id, url: StoredBookLocator.resolveNow($0.material, purpose: .userOpen, context: context))
                }
            }
            let urls = resolved.compactMap(\.url)
            guard !urls.isEmpty else {
                // 理由の割り出しもメインの外で(withExistingURL(of:) と同じ。2026-09-27、表示の切り替えの監査の 11)。
                if let item = requests.first.flatMap({ collectionStore.item(withID: $0.id) }) {
                    let material = CollectionItemOpenProbe.Material(item, store: collectionStore)
                    let location = await FileIO.perform { CollectionItemOpenProbe.location(of: material) }
                    missingBook = MissingBook(id: material.itemID, title: material.title, reason: location)
                }
                return
            }
            // コレクションの本の許可はブックマークが持つので、書くあいだスコープを開けておく。
            HomeBookPasteboard.copy(urls, scopedURLs: urls, fileBrowser: appState.fileBrowser)
        }
    }

    /// カバーを引きずり始めた。右クリックと同じく、選んでいる本を掴んだなら選んだ本の全部を運ぶ(contextTargets)。
    ///
    /// **ここではファイルに触らない**(2026-09-23 の 3 回目の監査の中 8)。ドラッグは出来事の中で始めるので待てず、以前はここで
    /// 選んだ全冊のブックマークの解決と実在確認をメインで行い、1 冊も見つからないとマウスが動くたびにやり直した(寝ている NAS の
    /// 本を選んで引きずると固まった)。いまは実在確認(`CollectionStore.scheduleExistenceRefresh`。メインの外)が控えた場所を使う:
    /// 見つかっている本はその URL(ブックマークを解いた URL なので、スコープを開ける)、まだ確かめていない本は記録したパス、
    /// 見つからない・繋がっていないボリュームの本は運ばない。
    private func beginDrag(from item: CollectionItemValue) {
        guard !HomeBookDragSource.isDragging else { return }
        let urls = contextTargets(for: item).compactMap { target -> URL? in
            // まだ確かめていない本は記録したパスから作るだけ ―― `URL(fileURLWithPath:)`(isDirectory 無し)はここで lstat していた
            // (2026-10-06 の応答性の点検 R3-13)。
            guard let location = collectionStore.cachedLocation(forItemID: target.id) else { return URL(filePath: target.bookID) }
            return location.url
        }
        HomeBookDragSource.begin(
            books: urls.map { url in
                let name = url.lastPathComponent
                return (url, !(isArchiveFile(name) || isPDFFile(name) || isEpubFile(name)))
            },
            scopedURLs: urls, appState: appState
        )
    }

    /// カバーの下に出す文字。設定が「表示しない」(既定)ならnilで、行そのものを出さない。
    private func caption(for item: CollectionItemValue) -> String? {
        switch appearance.collectionCoverCaptionStyle {
        case .none: return nil
        case .fileName: return item.title
        case .title: return metadataTitle(for: item)
        }
    }

    /// セルを指したときの説明。ファイル名に加え、カバーの下にタイトルを出していればその全体も(1 行で中間を省略しているので、
    /// 省略されたタイトルの全体を見る手段がほかに無い。2026-10-12 ―― 以前はファイル名だけだった)。
    private func help(for item: CollectionItemValue) -> String {
        guard let caption = caption(for: item), caption != item.title else { return item.title }
        return caption + "\n" + item.title
    }

    /// 「メタデータの編集」がこの本に出すのと同じタイトル(登録済みならDBの値、未登録なら
    /// ファイル名からの推測値。決め方はBookTitleResolverの型コメント参照)。
    ///
    /// 以前はここで毎回その場で推測していた ―― 1冊ぶんならメインアクター上でも一瞬で終わり、
    /// LazyVGridが組み立てるのは見えているセルだけだったため。並び順に「タイトル」が増えて
    /// (ユーザー要望 2026-09-10)、見えていない本ぶんも要るようになったので、覚えておく役を
    /// BookTitleResolverへ移した。**表示と並べ替えが同じ関数を通る**ようにもなる。
    private func metadataTitle(for item: CollectionItemValue) -> String {
        collectionStore.titleResolver.title(forBookID: item.bookID)
    }

    /// この右クリックが相手にする本(Finderと同じ規則。CollectionGridView.contextTargetsと同じ)。
    ///
    /// **選んである本を右クリックしたなら、選んだぶん全部。選択の外を右クリックしたなら、
    /// その1冊だけ**(選択は変えない)。これでゴミ箱と右クリックの「コレクションから削除」が
    /// 同じものを相手にする ―― 以前は右クリックだけが常に1冊きりだった。
    /// `contextTargets(for:)` がちょうど 1 冊か。選んだ本を 2 冊見つけたところで止める(全冊を絞らない)。
    private func isSingleContextTarget(_ item: CollectionItemValue) -> Bool {
        let selected = state.selectedItemIDs
        guard selected.count > 1, selected.contains(item.id) else { return true }
        var found = 0
        for other in items where selected.contains(other.id) {
            found += 1
            if found > 1 { return false }
        }
        return found == 1
    }

    private func contextTargets(for item: CollectionItemValue) -> [CollectionItemValue] {
        guard state.selectedItemIDs.count > 1,
              state.selectedItemIDs.contains(item.id)
        else { return [item] }
        return items.filter { state.selectedItemIDs.contains($0.id) }
    }

    /// フォルダと同期しているコレクションで、利用者に決めてもらうことがあるときの帯(docs/14「同期」の尋ね方 ―― 判定が誤りうるものは
    /// 尋ねる ―― 外すものはすべて確認の一覧を通す)。いまの判定結果からその場で作る(「出したか」を覚えない)。「確認…」で、同期している
    /// 全コレクションのフォルダの外の本・見つからない本・フォルダの一覧(既存の「見つからない本の掃除」と同じ部品)を出す。シークレットウインドウでは書き込めないので、ボタンは淡色。
    @ViewBuilder
    private var syncAttention: some View {
        if collectionStore.needsSyncAttention(collectionID: collection.id) {
            SyncAttentionBar(
                message: String(localized: "Some books or folders don’t match the synced folder.", language: locale),
                actionTitle: String(localized: "Review…", language: locale),
                isEnabled: allowsEditing
            ) {
                syncSweep = collectionStore.syncReviewSweep(first: collection.id)
            }
        }
    }

    private var emptyMessage: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            Text("No books in this collection")
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            // 案内は本の入れ方を言う(ここへ落とした本は、コレクションに入らず開く ―― 2026-12-05 から、足すのは「＋」か
            // 左ペインの行へのドロップ)。
            // フォルダと同期しているコレクションは、手では足せない(落としても入らない)。入れ方を言う。
            // シークレットウインドウでは足せない(「＋」は淡色で、左の行は受け口を持たない)ので、できること ―― 落とせば
            // 開く ―― だけを言う(10 回目のコードレビュー)。
            Text(
                collection.isSynced
                    ? "Books put in the synced folder appear here"
                    : allowsEditing
                        ? "Add books with ＋, or drop them on this collection in the left pane"
                        : "You can also open by dragging and dropping here"
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
            .panelOutlinedContent()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - クリックとキー(2026-09-27、ホームの操作の統一。HomeGridInteraction)

    private var columnCount: Int {
        WelcomeGridColumns(
            availableWidth: gridSize.width, itemWidth: state.coverSize, spacing: Self.spacing, padding: Self.gridPadding
        ).count
    }

    /// カバーのクリック。ふつうは選び、ダブルクリックで開く(環境設定「クリック 1 回で開く」なら 1 回で開く)。
    private func clicked(_ item: CollectionItemValue) {
        isGridFocused = true
        switch HomeGridInteraction.currentClickAction(opensWithSingleClick: preferences.homeOpensWithSingleClick) {
        case .open:
            open(item)
        case .select(let click):
            state.itemSelection.click(item.id, click, order: items.map(\.id))
        case .ignore:
            break
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        // Tab は左ペインの一覧へ焦点を移す(CollectionGridView.handleKey と同じ)。
        // ⇧Tab は受けない(標準のキーの巡回へ渡す。Tab を全部ここで取ると、検索欄やインスペクタの欄へキーで行けなくなる ――
        // 8 回目のコードレビュー)。
        if press.key == .tab, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) {
            state.requestCollectionSidebarFocus()
            return .handled
        }
        // Delete(⌫ / ⌦)は、選んでいる本をコレクションから外す(⌘Z で取り消せる。2026-12-05 ―― 編集モードのゴミ箱の代わり)。
        // 断る場合(シークレットウインドウ・同期しているコレクション・何も選んでいない)は removeItems が鳴らして理由を知らせる。
        if press.key == .delete || press.key == .deleteForward,
           press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) {
            if allowsEditing {
                removeItems(items.map(\.id).filter(state.selectedItemIDs.contains))
            } else {
                UserFeedback.beep()
            }
            return .handled
        }
        guard let command = HomeGridInteraction.keyCommand(
            key: press.key, characters: press.characters, modifiers: press.modifiers
        ) else { return .ignored }
        let shown = items
        let order = shown.map(\.id)
        var target: UUID?
        switch command {
        case .open:
            let selected = shown.filter { state.selectedItemIDs.contains($0.id) }
            guard let only = selected.first else { return .handled }
            // 複数を選んでいるときに 1 冊だけ開くと、どれが開いたのか読めない(スマートライブラリと同じ)。
            guard selected.count == 1 else {
                UserFeedback.beep()
                return .handled
            }
            open(only)
            return .handled
        case .leave:
            state.leaveCollection()
            return .handled
        case .move(let direction, let extending):
            target = state.itemSelection.move(direction, extending: extending, order: order, columns: columnCount)
        case .jump(let kind, let extending):
            let step = HomeGridReveal.rowsPerPage(marquee: marquee, spacing: Self.spacing) * columnCount
            target = state.itemSelection.jump(kind.gridJump(step: step), extending: extending, order: order)
        case .typeSelect(let characters):
            // 頭文字はカバーの下に出している文字(出していなければファイル名)で見る。
            let current = state.itemSelection.cursor.flatMap { order.firstIndex(of: $0) }
            let names = shown.map { caption(for: $0) ?? $0.title }
            if let index = typeSelect.match(characters, names: names, current: current) {
                state.itemSelection.select(order[index])
                target = order[index]
            }
        }
        if let target, let index = order.firstIndex(of: target) {
            HomeGridReveal.reveal(row: index / columnCount, marquee: marquee, padding: Self.gridPadding, spacing: Self.spacing)
        }
        return .handled
    }

    /// この本が右クリックの相手か(枠を描く)。右クリックした本が選択の中なら選んだ本の全部(contextTargets と同じ規則)。
    private func isContextTarget(_ item: CollectionItemValue) -> Bool {
        guard let highlighted = contextHighlight.highlightedRowID else { return false }
        if highlighted == item.id.uuidString { return true }
        let selection = state.selectedItemIDs
        return selection.count > 1 && selection.contains(item.id)
            && selection.contains(where: { $0.uuidString == highlighted })
    }

    private func open(_ item: CollectionItemValue) {
        // 見えている並び(検索・並べ替えの後)を渡す ―― 「次の本へ」「前の本へ」がこの並びをたどる(BookSequence)。
        // 押した時点の並びを写しておく(確かめを待つ間に並びが変わっても、見ていた並びをたどる)。
        let sequence = BookSequence.collection(items, opening: item)
        // 確かめを待つ間にこの窓で別の本を頼んでいたら、後から置き換えない(O-8。待ち始めるここで開く意図を進める ――
        // 後から頼んだ方が勝つ。AppState.OpenIntent、2026-10-04 のレビューの R6-1)。
        let appState = appState
        let intent = appState.beginOpenIntent()
        withExistingURL(of: item, stillWanted: { [weak appState] in appState?.isStillWanted(intent) == true }) { url in
            appState.open(request: BookOpenRequest(url, sequence: sequence), intent: intent)
        }
    }
}

/// 押している間だけ淡く描く、地を持たないボタンのスタイル(戻るボタン用。backButtonのコメント参照)。
private struct PressDimmingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// 同期しているコレクションの中の上部に出す、決めてほしいことの 1 行(自動登録フォルダの欄の「そのフォルダが見つかりません。」と
/// 「アクセスを許可」と同じ形 ―― 文と押しボタン)。すりガラスの面の上なので、文と印には輪郭を付ける(ボタンは自前の地を持つ)。
private struct SyncAttentionBar: View {
    let message: String
    let actionTitle: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(verbatim: message)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    // フォルダの名前が切れうる(CLAUDE.md「切れうる名前はホバーで全文」)。
                    .help(message)
            }
            .font(.callout)
            .panelOutlinedContent()
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .controlSize(.small)
                .disabled(!isEnabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        // 後ろのウインドウでは、ホームの帯と同じく薄くする(CLAUDE.md「後ろのウインドウで薄くするもの」)。
        .dimsInInactiveWindow()
    }
}
