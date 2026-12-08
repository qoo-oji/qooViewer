import AppKit
import SwiftUI

/// 起動時、まだ何も開いていないときに表示する画面(改善要望5で全面的に作り直した)。
///
/// 以前は「開く…」ボタンと、最近開いたファイル/最近のお気に入りの2列を中央に置いただけの
/// 画面だった。いまは**本棚**を持つ ―― 左ペインでコレクショングループ(コード上はライブラリ)を選び、中央にコレクション(本を
/// 束ねた棚)をカバー付きのタイルで並べ、タイルをクリックすると中の本が並ぶ。従来どおり
/// ドラッグ&ドロップやボタンから直接開くこともでき、履歴は「履歴から開く」(左ペインの最上部)へ畳んだ。
///
/// ■ 編集モードは無い(2026-12-05、利用者の判断)
/// それまでは右上の鉛筆ボタンの編集モードが、ドロップの意味(開く / 登録する)を切り替え、削除(ゴミ箱・右クリックの削除)を
/// 出していた。左ペインができて、登録するドロップの落とし先(コレクションの行・一覧)が中央(開く)と別に在るようになり、
/// 削除は確認と ⌘Z があるので、モードを無くした: 中央へのドロップはいつでも開き、左ペインへのドロップは登録し、削除は
/// 右クリック・Delete キー・メニューバーの「ホーム」からいつでもできる。
///
/// ■ シークレットウインドウ
/// 書き込む操作はできない(`allowsEditing == false`)。コレクションの登録はDBへの書き込みで、
/// 「シークレットウインドウは何も記録しない」という約束から外れるため(AppState.isPrivateWindow
/// のコメント参照)。閲覧と、そこから本を開くことは通常どおりできる。
///
/// ■ すりガラス面の決まりごと
/// この画面全体が`PanelSurface.welcome`。文字・アイコンには`.panelOutlinedContent()`、
/// 選択中のライブラリのようにアクセント色で状態を示すものには`.panelOutlinedAccent(in:)`、
/// スライダーには`.panelControlWell()`を掛けてある(各部品のコメント参照)。
struct WelcomeView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var preferences: AppPreferences
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var autoFolderScanner: CollectionAutoFolderScanner
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @ObservedObject var state: WelcomeLibraryState
    /// ファイルブラウザの閲覧状態(改善要望7 段階3)。ウインドウに1つ(ContentViewが持つ)。
    let fileBrowser: FileBrowserState
    /// スマートライブラリの表示の状態。ウインドウに1つ(ContentViewが持つ。開いている束へ戻れるように)。
    let smartLibrary: SmartLibraryViewState

    /// 編集操作を許すか。シークレットウインドウでは常にfalse(型コメント参照)。
    private var allowsEditing: Bool { !appState.isPrivateWindow }
    /// ホームの下に短く出す知らせ(AppState.viewerNotice。ドロップで開かなかった・登録しなかったもの。2026-09-27)。
    @State private var noticeMessage: String?
    @State private var noticeDismissTask: Task<Void, Never>?
    /// インスペクタの幅をドラッグしている間の幅(離したときに状態へ書く。毎フレーム保存しない)。
    @State private var liveInspectorWidth: CGFloat?

    /// いま見ているライブラリ。保存されていたidの実体が無ければ先頭へ読み替える
    /// (別のウインドウで削除された場合。ライブラリは必ず1つ以上ある ――
    /// CollectionStore.ensureDefaultLibrary)。
    private var library: BookLibraryValue? {
        // ライブラリ機能がOFFの間は引かない(名前を訊くシートも出さない)。
        guard state.isLibraryFeatureEnabled else { return nil }
        return WelcomeDropHandling.resolvedLibrary(state: state, collectionStore: collectionStore)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 画面いちばん上の帯(トップバー)は 2026-12-05 に無くした(利用者の指示)。並んでいたものは、どの画面にもある
            // 左ペインの最上部(HomeLeftPaneHeader)へ、インスペクタの出し入れだけは中央の操作列の右端へ移した。
            // 中央の中身の右に、インスペクタ(右ペイン。2026-09-30。HomeInspectorPane)。出し入れは 3 つの画面で共通の 1 つの値
            // (WelcomeLibraryState.isInspectorShown)で、3 つとも OFF のホーム(.classic)には出さない。
            HStack(spacing: 0) {
                modeContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.showsInspector {
                    let width = liveInspectorWidth ?? state.inspectorWidth
                    // 中央との境目。標準の Divider はすりガラスの上で薄い(WelcomeSeparator参照)。
                    WelcomeSeparator(axis: .vertical)
                        .overlay { inspectorWidthDragHandle(currentWidth: width) }
                    HomeInspectorPane(
                        home: state, fileBrowser: fileBrowser, smartLibrary: smartLibrary, allowsEditing: allowsEditing
                    )
                    .frame(width: width)
                }
            }
            .coordinateSpace(.named(Self.inspectorCoordinateSpace))
            // ファイル操作の進捗の帯は、ふだんはファイルブラウザのペインの中(パスバーの上)に出る。**操作の最中にペインが消えても**
            // (本棚へ切り替えた・環境設定でファイルブラウザを OFF にした)操作は最後まで続くので、帯と中止ボタンはここへ引き継ぐ
            // (2026-09-21 の監査 docs/plans/feature-toggle-audit.md §4 ―― 以前は進捗も中止の手段もペインごと消えた)。動いていなければ何も描かない。
            // 地は不透明(controlBackgroundColor)なので、すりガラス面の輪郭は掛けない(FileBrowserProgressBar の型コメント)。
            if state.mode != .browser {
                FileBrowserProgressBar(operations: fileBrowser.operations)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // ⌘= でも「拡大」(表示メニューの ⌘+ は US 配列の ⌘= で届かない。HomeZoomInEqualsKeyMonitor)。
        .homeZoomInEqualsKey(appState: appState)
        // 環境設定「外観」の「ウェルカム画面」に従う背景。「ウインドウの背後を透かす」
        // (welcomeGlass。既定OFF)がONのときだけ、背後のウインドウ/デスクトップが
        // わずかに透けるすりガラス+重ね色を敷く(ユーザー要望: のっぺりして見える。
        // ただし既定では従来どおり、ウインドウの地の色のまま何も敷かない ―― 従来からの
        // ユーザーは設定を変更しなければ見た目が変わらないこと、というユーザーの指定)。
        // .underWindowBackgroundは「ウインドウのコンテンツ背景」用のいちばん控えめな
        // マテリアルで、メモ.appの本文背景などと同じもの。2層の構成の意味は
        // panelSurfaceBackgroundと同じだが、画面全体に敷くため安全領域も無視して広げる。
        .panelContentOutline(
            width: appearance.welcomeGlass
                ? PanelContentShadow.outlineWidth(
                    forLevel: appearance.welcomeSurfaceStyle.contentShadowLevel
                )
                : 0
        )
        .background {
            if appearance.welcomeGlass {
                ZStack {
                    BehindWindowVisualEffectView(material: .underWindowBackground)
                        .opacity(appearance.welcomeSurfaceStyle.materialOpacity)
                    appearance.welcomeSurfaceStyle.resolvedTint
                }
                .ignoresSafeArea()
            }
        }
        // 知らせ(AppState.viewerNotice)。ビューアと同じく下に浮かべ、クリックは下へ通す。本を開く前に出した知らせも拾う(isFresh)。
        .overlay(alignment: .bottom) {
            ZStack {
                if let noticeMessage {
                    OverlayToast(message: noticeMessage)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 48)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: noticeMessage)
        }
        .onChange(of: appState.viewerNotice) { _, notice in
            if let notice { showNotice(notice.message) }
        }
        .onAppear {
            if let notice = appState.viewerNotice, notice.isFresh { showNotice(notice.message) }
        }
        // コレクショングループの作成・名前の変更・削除のシートと確認(どの画面を出していても「ホーム」メニューから届く)。
        .background {
            CollectionGroupDialogs(state: state, allowsEditing: allowsEditing)
        }
        // 「ホーム」▸「見つからない項目…」(同じビューに .sheet を 2 つ付けないため、別の背景)。
        .background {
            MissingItemsDialog(state: state, allowsEditing: allowsEditing)
        }
        // 名前を訊くシート。棚をまとめてドロップすると複数たまるので、1枚を開いたまま中身だけ
        // 差し替えて順に処理し、行列が空になった時点で閉じる(CollectionNameSheet.
        // dismissesOnFinishのコメント参照)。
        //
        // 出すのは**作る先のライブラリを解決できる間だけ**(監査 H-3)。以前は待ち行列の有無だけで出していたので、振り分けを待つ間に
        // ライブラリ機能を OFF にすると、作る先の無い中身の空のシートが(ファイルブラウザへ押し込まれた後も)残った。解決できなく
        // なったら待ち行列も捨てる。
        .sheet(
            isPresented: Binding(
                get: { pendingCreationLibrary != nil },
                set: { if !$0 { state.pendingCreations = [] } }
            )
        ) {
            creationSheet
        }
        .onChange(of: !state.pendingCreations.isEmpty && pendingCreationLibrary == nil, initial: true) { _, isStale in
            if isStale { state.pendingCreations = [] }
        }
        // 見ているはずのライブラリが消えて先頭へ読み替えたら、状態の id もそちらへ書き換える(監査 H-1 (b)。§1-1 の方針 (4))。
        // 以前は表示だけを読み替え、`selectedLibraryID` の didSet が走らないので、消えたライブラリで選んだ棚・編集モード・
        // 検索文字列が残り、メニューの「名前を変更…」「本を追加…」が有効なまま空振りした。
        .onChange(of: hasStaleSelectedLibrary, initial: true) { _, isStale in
            if isStale, let library { state.selectedLibraryID = library.id }
        }
        .onAppear {
            // コレクションの機能がOFFの間は、下の2つは呼んでも何もしない(それぞれの isLibraryFeatureEnabled)。
            coverExtractor.refill()
            // 自動登録フォルダを見に行く契機のひとつ(CollectionAutoFolderScannerの型コメント
            // 参照。監視の取りこぼしを、この画面を見にきた時点で回収する)。
            autoFolderScanner.scheduleScan()
        }
    }

    /// 中央の中身。`mode` で決まる。環境設定で機能をOFFにしている間は、そのモードを出さない
    /// (WelcomeLibraryState.constrained): 出せないモードは、本棚 → ファイルブラウザ → スマートライブラリの順で最初に出せるものへ読み替え、
    /// 3つともOFFなら本棚を足す前のウェルカム画面。
    @ViewBuilder
    private var modeContent: some View {
        if state.mode == .classic {
            ClassicWelcomeView()
        } else if state.mode == .browser {
            FileBrowserPane(state: fileBrowser, home: state)
        } else if state.mode == .smart, state.isSmartLibraryFeatureEnabled {
            SmartLibraryPane(home: state, state: smartLibrary, allowsEditing: allowsEditing)
        } else if let library {
            WelcomeLibraryPane(state: state, library: library, allowsEditing: allowsEditing)
        } else {
            Spacer(minLength: 0)
        }
    }

    private static let inspectorCoordinateSpace = "welcome.inspector"

    /// インスペクタの左の区切り線の上の、幅を変える掴みどころ(PaneWidthDragHandle)。右のペインなので、左へ引くと広がる。
    private func inspectorWidthDragHandle(currentWidth: CGFloat) -> some View {
        PaneWidthDragHandle(
            currentWidth: currentWidth, range: WelcomeLibraryState.inspectorWidthRange, growth: .leading,
            coordinateSpace: Self.inspectorCoordinateSpace, liveWidth: $liveInspectorWidth,
            onCommit: { [state] width in state.inspectorWidth = width }
        )
    }

    private func showNotice(_ message: String) {
        noticeDismissTask?.cancel()
        noticeMessage = message
        noticeDismissTask = Task { @MainActor in
            try? await Task.sleep(for: ToastDuration.duration(for: message))
            guard !Task.isCancelled else { return }
            noticeMessage = nil
        }
    }

    /// 保存されていた「見ているライブラリ」の実体が無い(別のウインドウ・このウインドウで消した)。ライブラリ機能が ON の間だけ見る。
    private var hasStaleSelectedLibrary: Bool {
        guard state.isLibraryFeatureEnabled, let id = state.selectedLibraryID else { return false }
        return collectionStore.library(withID: id) == nil && !collectionStore.libraries.isEmpty
    }

    /// 名前を訊くシートの先頭の作成が作る先のライブラリ: ファイルブラウザのサブメニューで選んだライブラリ
    /// (PendingCollectionCreation.libraryID)、無ければ選んでいるライブラリ。ライブラリ機能が OFF なら無い(`library` が nil)。
    private var pendingCreationLibrary: BookLibraryValue? {
        guard let creation = state.pendingCreations.first, state.isLibraryFeatureEnabled else { return nil }
        return creation.libraryID.flatMap { collectionStore.library(withID: $0) } ?? library
    }

    @ViewBuilder
    private var creationSheet: some View {
        if let creation = state.pendingCreations.first, let library = pendingCreationLibrary {
            CollectionNameSheet(
                kind: .newCollection,
                initialName: creation.defaultName,
                isDuplicate: { collectionStore.hasCollectionNamed($0, inLibraryID: library.id) },
                autoFolder: .init(initial: creation.autoFolder),
                onCommit: { name, autoFolder in
                    finishCreation(creation, name: name, autoFolder: autoFolder, in: library)
                },
                onCancel: { dropFirstPendingCreation() },
                dismissesOnFinish: false
            )
            // 次の1件へ差し替わったときに、名前欄と検証の状態を作り直す。
            .id(creation.id)
        }
    }

    // MARK: - 作成

    /// - Parameter autoFolder: シートで選ばれた自動登録フォルダ(未選択ならnil)。
    private func finishCreation(
        _ creation: WelcomeLibraryState.PendingCollectionCreation, name: String,
        autoFolder: URL?, in library: BookLibraryValue
    ) {
        dropFirstPendingCreation()
        let order = preferences.siblingBookOrder
        // 自動登録フォルダの走査・ブックマークの作成を待つ間は札を出す(2026-10-06 の応答性の点検 R2-10)。
        let appState = appState
        let wait = appState.beginOpenWait(.adding)
        Task { [weak appState] in
            defer { appState?.endOpenWait(wait) }
            var books = creation.books
            // 自動登録フォルダは共通の登録の確かめに通してから使う(CollectionStore.AutoFolder.prepared。走査で拾う本のパスも実体の
            // パスになる)。リンクそのもの・ゴミ箱の中は断って知らせ、自動登録フォルダ無しで続ける。
            var canonicalFolder: CollectionStore.AutoFolder?
            if let autoFolder {
                switch await CollectionStore.AutoFolder.prepared(autoFolder, registeringIn: collectionStore.fileRecords) {
                case .accepted(let accepted):
                    canonicalFolder = accepted
                case .refused(let refusal):
                    if let message = CollectionStore.refusedRegistrationMessage([refusal], locale: preferences.effectiveLocale) {
                        appState?.postViewerNotice(message)
                    }
                }
            }
            // 「＋」から作って自動登録フォルダだけを選んだ場合は、そのフォルダに並んでいる本で
            // 棚を作る ―― 指定した瞬間に中身が入るほうが素直で、そうしないと「空の棚は作らない」
            // 方針(CollectionStore.createCollection)に阻まれて、行が作られないまま
            // 「本を追加」パネルだけが開くことになる。
            if books.isEmpty, let folder = canonicalFolder?.url, folderAccess.isPathCovered(folder) {
                // フォルダを列挙するので FileIO の上で(R7。以前は `Task.detached`)。
                books = await FileIO.perform {
                    CollectionAutoFolderScan.books(in: folder, order: order)
                }
            }
            // ブックマークの生成はメインアクターの外で(CollectionStore.makePendingItemsのコメント参照)。
            let registration = await CollectionStore.makePendingItemsReportingRefusals(for: books)
            var pending = registration.items
            let refused = registration.refused
            // ブックマークを作れなかった本のうち、ほかのコレクションに登録済みのものは、その登録のブックマークを引き継ぐ
            // (中央から運んできた本を一覧の余白へ落として新しいコレクションを作るとき。運び出しの間だけ開けていた許可は
            // 落とし終えた時点で閉じるので、フォルダの許可が無い場所の本はここで作り直せない ―― 9 回目のコードレビュー:
            // 名前を入れても何も作られず、知らせも出なかった)。
            // **ホームから運んできた本で始めた作成だけ**(PendingCollectionCreation.reusesRegisteredRows。11 回目のコードレビュー):
            // Finder から落としたファイルが、名前を訊いている間に置き換わった・消えた場合に、同じパスの古い行のブックマークと
            // 同一性(前の実体を指す)を写さない。
            let made = Set(pending.map(\.url.path))
            let missed = creation.reusesRegisteredRows
                ? books.filter { !made.contains($0.path) }.compactMap { collectionStore.items(forBookID: $0.path).first }
                : []
            pending.append(contentsOf: collectionStore.pendingItems(reusingItemIDs: missed.map(\.id)))
            // シークレットフォルダの本は入れない(makePendingItems が外す)。入れなかったことを知らせる。
            let skippedSecret = books.filter(SecretFolderStore.isSecretAppWide).count
            // 登録を断った本(リンク・エイリアス・ゴミ箱の中。仕様 docs/plans/file-identity-spec-2026-12-06.md §2)も知らせる。
            let notices = [
                skippedSecret > 0
                    ? CollectionStore.secretBooksNotAddedMessage(count: skippedSecret, locale: preferences.effectiveLocale) : nil,
                CollectionStore.refusedRegistrationMessage(refused, locale: preferences.effectiveLocale),
            ].compactMap { $0 }
            if !notices.isEmpty { appState?.postViewerNotice(notices.joined(separator: " ")) }
            // 札の「中止」で打ち切ったら作らない。
            guard appState?.isOpenWaitCancelled(wait) == false else { return }
            // 本の入っていない作成(「＋」から)は、行を作らずに「本を追加」パネルへ進む。
            // 1冊目が入った時点でCollectionStore.createCollectionが行を作る ―― 選ばれていた
            // 自動登録フォルダも、そのときに書き込めるようパネルへ持たせる。
            //
            // ドロップから来た作成では、ここへ来るのは落とされたものが1つも本にならなかった
            // ときだけ。空のパネルを出しても入れるものが無いので、何もせず終わる。
            guard !pending.isEmpty else {
                guard !creation.fromDrop else {
                    // 名前まで入れたのに何も起きない、にしない(シークレットフォルダの本だけなら、上でもう知らせてある)。
                    if skippedSecret == 0 {
                        appState?.postViewerNotice(WelcomeDropHandling.noBooksMessage(locale: preferences.effectiveLocale))
                    }
                    return
                }
                presentAddBooks(
                    .init(
                        collectionID: nil, name: name, libraryID: library.id,
                        libraryName: library.displayName(language: preferences.effectiveLocale),
                        autoFolder: canonicalFolder
                    )
                )
                return
            }
            // 作る先のグループは id で今の行を引く(2026-12-08、段 5e)。名前を確定してから作るまでの待ち(走査・ブックマーク作り)の間に
            // 消えていたら、作らずに知らせる(段 5e の決定 3 ―― CLAUDE.md「断る入口は知らせる」。以前は待つ前に取った行に作っていた)。
            let outcome = WelcomeDropHandling.createCollection(
                named: name, inLibraryID: library.id, libraryName: library.displayName(language: preferences.effectiveLocale),
                items: pending, store: collectionStore, locale: preferences.effectiveLocale)
            if let notice = outcome.notice { appState?.postViewerNotice(notice) }
            guard let created = outcome.collection else { return }
            coverExtractor.enqueue(collectionStore.items(inCollectionID: created.id, sort: .dateAddedAscending))
            if let autoFolder, let canonicalFolder {
                collectionStore.setAutoFolder(canonicalFolder, forCollectionID: created.id)
                // 棚のフォルダを落として作ったときは、そのフォルダの許可も預ける(2026-09-27)。落としたフォルダにはドロップの
                // 許可が付いているが、自動登録フォルダを走査するのは FolderAccessStore が覆う場所だけなので、預けないと
                // 「アクセスを許可」待ちのまま止まっていた(docs/14 の「フォルダをドロップ → 権限も付いてくる」はこれで本当になる)。
                // シートで別のフォルダへ変えたときは、そのフォルダの許可は付いてこないので預けない。
                // 許可の追加は確かめを待つ(断れば警告も待つ)ので、表紙の抽出はその前に頼んである(待ちの後でコレクション・機能の
                // 旗を確かめ直さずに済むように。PR #5 の 10 回目のレビュー)。
                if creation.fromDrop, creation.fromShelf, autoFolder == creation.autoFolder,
                   !folderAccess.isPathCovered(autoFolder) {
                    await FolderAccessStore.report(await folderAccess.add(url: autoFolder), name: autoFolder.lastPathComponent, locale: preferences.effectiveLocale)
                }
            }
            // **ドロップで作ったときはパネルを出さない**(ユーザー指示 2026-09-09)。
            // 入れたい本はドロップで渡し終えているので、そのうえで空の「本を追加」パネルが
            // 出るのは、棚を1つ作るたびに閉じるだけの手間が増えるということでしかない。
            // 「＋」から作ったときだけは、本を入れる場がそこにしか無いので開く
            // (作成の直後は本が入った状態で開き、そのまま足せる)。
            guard !creation.fromDrop else { return }
            presentAddBooks(
                .init(
                    collectionID: created.id, name: created.name, libraryID: library.id,
                    autoFolder: canonicalFolder
                )
            )
        }
    }

    private func dropFirstPendingCreation() {
        guard !state.pendingCreations.isEmpty else { return }
        state.pendingCreations.removeFirst()
    }

    /// 閉じかけのシートの上へ次のシートを重ねないよう、1回だけ実行を遅らせる。
    private func presentAddBooks(_ target: WelcomeLibraryState.AddBooksTarget) {
        DispatchQueue.main.async {
            state.addingBooks = target
        }
    }
}

/// コレクションへ登録するドロップの振り分け(左ペインの行・一覧の受け口と、ファイルブラウザの右クリックが使う)。
///
/// Viewの外にあるのは、受け口の閉包に**Viewの値を捕まえさせない**ため。状態は持たず、要るものはすべて引数で受ける。
@MainActor
enum WelcomeDropHandling {
    /// いま見ているライブラリ。保存されていたidの実体が無ければ先頭へ読み替える
    /// (別のウインドウで削除された場合。ライブラリは必ず1つ以上ある ――
    /// CollectionStore.ensureDefaultLibrary)。
    static func resolvedLibrary(
        state: WelcomeLibraryState, collectionStore: CollectionStore
    ) -> BookLibraryValue? {
        state.selectedLibraryID.flatMap { collectionStore.library(withID: $0) }
            ?? collectionStore.libraries.first
    }

    /// 左ペインのコレクションの一覧(行の無い所・見出し)へ落とされたものから、新しいコレクションを作る(名前を訊く作成待ちへ積む)。
    /// ばらの本はまとめて 1 つ、棚(本が並んだフォルダ)はフォルダごとに 1 つ(`queueCreations`)。
    ///
    /// 2026-12-05 までは、ウインドウのどこへ落としても**編集モードの間だけ**ここへ回り、コレクションの中に居れば
    /// そのコレクションへ足していた。編集モードを無くし、落とした**場所**で決めるようにした: 中央はいつでも「開く」、
    /// 左ペインの行は「そのコレクションへ足す」(`addDropped`)、左ペインの一覧の余白は「新しく作る」(ここ)。
    ///
    /// 本にならなかったものは `notify` で知らせる(2026-09-27。以前は黙っていた)。
    ///
    /// - Returns: 引き受けたか(シークレットウインドウ・コレクションの機能が OFF・落とすものが無いときは false)。
    /// - Parameter onFinished: 振り分け(フォルダの列挙を伴うのでメインアクターの外で走る)が
    ///   終わり、結果を積み終えたときに呼ぶ(**テストのための口**。画面は渡さない)。
    /// - Parameter waitHost: 振り分けを待つ間、札(「本を追加しています…」)を出す窓(2026-10-06 の応答性の点検 R2-10)。札の
    ///   「中止」で打ち切ったら、積まない。
    @discardableResult
    static func createCollections(
        fromDropped urls: [URL], allowsEditing: Bool, state: WelcomeLibraryState,
        collectionStore: CollectionStore, preferences: AppPreferences,
        notify: @escaping @MainActor (String) -> Void = { _ in },
        isFromHome: Bool = false,
        waitHost: AppState? = nil, onFinished: (@MainActor () -> Void)? = nil
    ) -> Bool {
        guard allowsEditing, !urls.isEmpty, state.isLibraryFeatureEnabled,
              let droppedOnLibraryID = resolvedLibrary(state: state, collectionStore: collectionStore)?.id
        else { return false }
        // ホームから運んできた本(どれもコレクションに登録済み)は、ファイルを調べずに 1 つのコレクションの作成として積む
        // (15 回目のコードレビュー): 運び出しの間だけ開けていた許可は落とし終えた時点で閉じるので、フォルダの許可が無い場所の本は
        // 振り分けで「本ではない」になり、名前を訊く前に「本がありません」で終わった。ブックマークは finishCreation が登録から引き継ぐ。
        if isFromHome, urls.allSatisfy({ !collectionStore.items(forBookID: $0.path).isEmpty }) {
            queueCreations(from: urls.map { .book($0) }, into: state, reusesRegisteredRows: true)
            onFinished?()
            return true
        }
        let order = preferences.siblingBookOrder
        let locale = preferences.effectiveLocale
        let wait = waitHost?.beginOpenWait(.adding)
        let epoch = state.creationEpoch
        Task { [weak waitHost] in
            defer { if let wait { waitHost?.endOpenWait(wait) } }
            let classified = await CollectionDropClassifier.classifyAsync(urls, order: order)
            defer { onFinished?() }
            if let wait, waitHost?.isOpenWaitCancelled(wait) == true { return }
            // 振り分け(フォルダの列挙)を待つ間にコレクションの機能が OFF になった・ホームから離れた(本を開いた ―― endEditing が
            // 待ち行列を空にした)・ほかの画面へ移ったなら、名前を訊く作成は積まない(監査 H-3。編集モードを無くす前は、
            // 編集モードの解除がこの歯止めだった ―― 2 回目のコードレビュー: 戻ってきたときに、覚えのないシートが出た)。
            // 落としたときのグループから別のグループへ移っていても積まない(名前のシートは、その時点で選んでいるグループに
            // 作る ―― 落とした先と違うグループにコレクションができた。6 回目のコードレビュー)。
            guard state.isLibraryFeatureEnabled, state.creationEpoch == epoch, state.mode == .shelf,
                  resolvedLibrary(state: state, collectionStore: collectionStore)?.id == droppedOnLibraryID
            else {
                // 札(「本を追加しています…」)を出していたのに何も起きない、にしない(断るなら鳴らす)。
                UserFeedback.beep()
                return
            }
            let skipped = classified.filter { if case .ignored = $0 { true } else { false } }.count
            if queueCreations(from: classified, into: state, reusesRegisteredRows: isFromHome) {
                if skipped > 0 { notify(skippedMessage(skipped, locale: locale)) }
            } else {
                notify(noBooksMessage(locale: locale))
            }
        }
        return true
    }

    /// 左ペインのコレクションの行の上に落とされた本を、そのコレクションへ足す(CollectionSidebar.row。2026-12-05 までは、
    /// 編集モードの間に中央の札の上へ落としたとき)。
    /// - Parameter onFinished: 足し終えたときに呼ぶ(**テストのための口**)。
    static func addDropped(
        _ urls: [URL], toCollection collectionID: UUID, collectionStore: CollectionStore,
        coverExtractor: CollectionCoverExtractor, preferences: AppPreferences,
        notify: @escaping @MainActor (String) -> Void, waitHost: AppState? = nil,
        onFinished: (@MainActor () -> Void)? = nil
    ) {
        guard !urls.isEmpty else { return }
        let order = preferences.siblingBookOrder
        let locale = preferences.effectiveLocale
        // フォルダと同期しているコレクションなら、落とされたものを調べる前に断る(4 回目のコードレビュー: 以前は NAS の大きな
        // フォルダを全部読んでから断っていた)。待った後の `add` でも確かめ直す(待つ間に同期を ON にされた場合)。
        if let target = collectionStore.collection(withID: collectionID), target.isSynced {
            notify(CollectionStore.syncedAddRefusal(collectionName: target.name, locale: locale))
            onFinished?()
            return
        }
        // 待つ間は札を出す(`handle` の waitHost と同じ。R2-10)。
        let wait = waitHost?.beginOpenWait(.adding)
        Task { [weak waitHost] in
            defer { if let wait { waitHost?.endOpenWait(wait) } }
            let classified = await CollectionDropClassifier.classifyAsync(urls, order: order)
            await add(
                classified, toCollection: collectionID,
                collectionStore: collectionStore, coverExtractor: coverExtractor, locale: locale, notify: notify,
                isCancelled: { wait.map { waitHost?.isOpenWaitCancelled($0) ?? false } ?? false }
            )
            onFinished?()
        }
    }

    /// 落とされたものが**どれもコレクションに登録済みの本**(中央から運んできた本)なら、その登録のブックマークを引き継いで足す
    /// (8 回目のコードレビュー)。ファイルには触らない: 運び出しの間だけ開けていた許可は、落とし終えた時点で閉じられる
    /// (HomeBookDragSource)ので、フォルダの許可が無い場所の本(1 冊だけ落として登録した本)は、そこからブックマークを作り
    /// 直せない。登録済みの行は、もう使えるブックマークを持っている。
    ///
    /// **呼ぶのは、ホームから始まったドラッグを受けたときだけ**(`CollectionTileDropTarget` の `isFromHome`。10 回目の
    /// コードレビュー): パスが登録済みかだけで決めると、Finder から落としたファイルにも古い行のブックマークと同一性を写す。
    ///
    /// - Returns: 引き受けたか。1 つでも登録の無いものが混ざっていれば false(外から運んできたファイル。`addDropped` へ)。
    static func addKnownBooks(
        _ urls: [URL], toCollection collectionID: UUID, collectionStore: CollectionStore,
        coverExtractor: CollectionCoverExtractor, locale: Locale, notify: @MainActor (String) -> Void
    ) -> Bool {
        let sources = urls.compactMap { collectionStore.items(forBookID: $0.path).first }
        guard !urls.isEmpty, sources.count == urls.count else { return false }
        guard let collection = collectionStore.collection(withID: collectionID) else {
            notify(collectionGoneMessage(locale: locale))
            return true
        }
        // フォルダと同期しているコレクションへは、手では足さない(BookCollection.isSynced)。
        guard !collection.isSynced else {
            notify(CollectionStore.syncedAddRefusal(collectionName: collection.name, locale: locale))
            return true
        }
        // シークレットフォルダの本は入れない(登録した後でそのフォルダをシークレットフォルダにした本。ほかの入口の
        // makePendingItems と同じ ―― 9 回目のコードレビュー)。
        let pending = collectionStore.pendingItems(reusingItemIDs: sources.map(\.id))
        let skippedSecret = sources.count - pending.count
        guard !pending.isEmpty else {
            if skippedSecret > 0 { notify(CollectionStore.secretBooksNotAddedMessage(count: skippedSecret, locale: locale)) }
            return true
        }
        let added = collectionStore.add(pending, toCollectionID: collection.id)
        coverExtractor.enqueue(added)
        notify(FileBrowserActions.addedToCollectionMessage(
            addedTitles: added.map(\.title), requestedCount: pending.count, collectionName: collection.name, locale: locale,
            skippedSecretCount: skippedSecret))
        return true
    }

    /// 振り分けたものをコレクションへ足し、結果を知らせる(棚は中の本に展開する)。
    private static func add(
        _ classified: [CollectionDropClassifier.Item], toCollection collectionID: UUID,
        collectionStore: CollectionStore, coverExtractor: CollectionCoverExtractor,
        locale: Locale, notify: @MainActor (String) -> Void, isCancelled: @MainActor () -> Bool = { false }
    ) async {
        guard !isCancelled() else { return }
        // フォルダと同期しているコレクションへは、手では足さない(理由を知らせる。BookCollection.isSynced。2026-12-05)。
        if let target = collectionStore.collection(withID: collectionID), target.isSynced {
            notify(CollectionStore.syncedAddRefusal(collectionName: target.name, locale: locale))
            return
        }
        let books = CollectionDropClassifier.booksToAdd(from: classified)
        let skipped = classified.filter { if case .ignored = $0 { true } else { false } }.count
        guard !books.isEmpty else {
            notify(noBooksMessage(locale: locale))
            return
        }
        // ブックマークの生成はメインアクターの外で(CollectionStore.makePendingItemsの
        // コメント参照)。待っている間に消されたコレクションには足さないよう、戻ってから
        // idで引き直す。
        let (pending, refused) = await CollectionStore.makePendingItemsReportingRefusals(for: books)
        guard !isCancelled() else { return }
        // シークレットフォルダの本は入れない(makePendingItems が外す)。
        let skippedSecret = books.filter(SecretFolderStore.isSecretAppWide).count
        guard let collection = collectionStore.collection(withID: collectionID) else {
            // 待つ間に消えた。黙って捨てずに知らせる(監査 H-9)。
            notify(collectionGoneMessage(locale: locale))
            return
        }
        // 待つ間に同期を ON にされていたら、足さない(待つ前の確認だけでは足りない ―― 7 回目のコードレビュー)。
        guard !collection.isSynced else {
            notify(CollectionStore.syncedAddRefusal(collectionName: collection.name, locale: locale))
            return
        }
        guard !pending.isEmpty else {
            // 登録を断った本(リンク・エイリアス・ゴミ箱の中。仕様 §2)も知らせる。
            let notices = [
                skippedSecret > 0 ? CollectionStore.secretBooksNotAddedMessage(count: skippedSecret, locale: locale) : nil,
                CollectionStore.refusedRegistrationMessage(refused, locale: locale),
            ].compactMap { $0 }
            if !notices.isEmpty { notify(notices.joined(separator: " ")) }
            return
        }
        let added = collectionStore.add(pending, toCollectionID: collection.id)
        coverExtractor.enqueue(added)
        var message = FileBrowserActions.addedToCollectionMessage(
            addedTitles: added.map(\.title), requestedCount: pending.count, collectionName: collection.name, locale: locale,
            skippedSecretCount: skippedSecret, refusedRegistrations: refused
        )
        if skipped > 0 { message += " " + skippedMessage(skipped, locale: locale) }
        notify(message)
    }

    /// 落としたものに本が 1 つも無かった(ばらの画像・中間フォルダ・空のフォルダ・対応しないファイル)。
    static func noBooksMessage(locale: Locale) -> String {
        String(
            localized: "Nothing was added. Archives, PDF and EPUB files, and folders of images can be used as books.",
            language: locale
        )
    }

    /// 名前を確定したコレクションを作る(ホームの「＋」・ドロップからの作成 ―― `WelcomeView.finishCreation` の待ちの後)。作る先のグループは
    /// id で今の行を引き、名前を確定してから作るまでの待ち(走査・ブックマーク作り)の間に消えていたら、作らずに知らせの文を返す
    /// (2026-12-08、保存データの読み書きの共通化の段 5e の決定 3 ―― CLAUDE.md「断る入口は知らせる」。以前は待つ前に取った行に作っていた)。
    /// 名前の重なりなど、ほかの理由で作れなかったときは今までどおり何も返さない。
    /// グループは id と表示名で受ける(本を追加するパネルは、開いたときのグループの id と表示名しか持たない ―― レビュー R5eL-6)。
    static func createCollection(
        named name: String, inLibraryID libraryID: UUID, libraryName: String, items: [CollectionStore.PendingItem],
        store: CollectionStore, locale: Locale
    ) -> (collection: BookCollectionValue?, notice: String?) {
        if let created = store.createCollection(name: name, inLibraryID: libraryID, items: items) { return (created, nil) }
        guard store.library(withID: libraryID) == nil else { return (nil, nil) }
        return (nil, CollectionStore.libraryMissingForCreationMessage(libraryName: libraryName, locale: locale))
    }

    /// 足す先のコレクションがもう無い(別のウインドウで消された。監査 H-9)。
    static func collectionGoneMessage(locale: Locale) -> String {
        String(localized: "Nothing was added because the collection no longer exists.", language: locale)
    }

    /// 本でないので登録しなかった数。
    static func skippedMessage(_ count: Int, locale: Locale) -> String {
        count == 1
            ? String(localized: "1 item wasn’t added because it isn’t a book.", language: locale)
            : String(format: String(localized: "%lld items weren’t added because they aren’t books.", language: locale), count)
    }

    /// 一覧へのドロップ。ばらの本はまとめて1つのコレクションに、棚(本が並んだフォルダ)は
    /// フォルダ名を既定の名前にしたコレクションに、それぞれ1件ずつ名前の入力待ちへ積む。
    ///
    /// ファイルブラウザの右クリック「コレクションを作成」も同じ振り分けで積む(改善要望7 段階 8。
    /// 名前を訊くシートはこの画面が持つので、ファイルブラウザを出したままでも出る)。
    ///
    /// - Returns: 1件でも積んだか(何も本にならなかったら false)。
    @discardableResult
    static func queueCreations(
        from classified: [CollectionDropClassifier.Item], into state: WelcomeLibraryState, libraryID: UUID? = nil,
        reusesRegisteredRows: Bool = false
    ) -> Bool {
        var queued: [WelcomeLibraryState.PendingCollectionCreation] = []
        let looseBooks = classified.compactMap { item -> URL? in
            if case .book(let url) = item { return url }
            return nil
        }
        if !looseBooks.isEmpty {
            queued.append(
                .init(
                    defaultName: "", books: looseBooks, fromShelf: false, fromDrop: true,
                    // ホームから運んできた本では、その本が入っていたフォルダを自動登録フォルダに提案しない(15 回目のコード
                    // レビュー: 3 冊を運んで作ったコレクションに、そのフォルダの 200 冊が全部入った)。
                    autoFolder: reusesRegisteredRows ? nil : commonParentFolder(of: looseBooks), libraryID: libraryID,
                    reusesRegisteredRows: reusesRegisteredRows
                )
            )
        }
        for item in classified {
            guard case .shelf(let folder, let books) = item else { continue }
            queued.append(
                .init(
                    defaultName: folder.lastPathComponent, books: books, fromShelf: true,
                    fromDrop: true, autoFolder: folder, libraryID: libraryID,
                    reusesRegisteredRows: reusesRegisteredRows
                )
            )
        }
        guard !queued.isEmpty else { return false }
        state.pendingCreations.append(contentsOf: queued)
        return true
    }

    /// 落とされた本が全部同じフォルダに入っていたなら、そのフォルダ。
    ///
    /// **1つに定まらないときはnil**(空欄)にする ―― 別々の場所から集めた本で棚を作ったときに、
    /// そのうちの1つのフォルダだけが自動登録フォルダとして選ばれていると、なぜそこなのかが
    /// 画面から読めない。
    ///
    /// ここで返るフォルダには**列挙する権限が付いてこない**(サンドボックスが許すのは落とされた
    /// ファイルそのものだけ。CLAUDE.md)。初期値としてパスを出すだけで、実際に走査が始まるのは
    /// ユーザーがアクセスを許可してから(CollectionAutoFolderRow参照)。
    private static func commonParentFolder(of books: [URL]) -> URL? {
        let parents = Set(books.map { $0.deletingLastPathComponent().path })
        guard parents.count == 1, let path = parents.first else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
