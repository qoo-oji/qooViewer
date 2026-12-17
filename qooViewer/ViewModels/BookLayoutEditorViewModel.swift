import Foundation
import CoreGraphics
import Combine
import SwiftUI

/// 「ブックマーク・レイアウトの編集」ウインドウの右ペイン(4.2節)で、選択中の1冊分の
/// ページ一覧・サムネイル読み込み・並べ替え・レイアウト変更を担当する。
///
/// 今開いている本のViewerViewModelとは完全に独立した、この編集ウインドウ専用の軽量な読み込み
/// 経路を持つ(この本を今開いているウインドウ/タブがあるかどうかに関わらず動作する必要があるため。
/// 実際にビューアウインドウを開くわけではなく、サムネイル表示・並べ替え・レイアウト編集の
/// ためだけにBookLoader.load(from:)で本を独自に読み込む)。
///
/// 除外(非表示)設定のページも、通常の読書フローとは異なりここでは常に一覧に表示する
/// (設計コンセプト2.2節: 「除外ページは...4節の編集ウインドウからは常に見え、いつでも
/// 解除できる」)。そのためViewerViewModel.book.pages(除外ページを除去済み)とは異なり、
/// rowsは常に全ページを含む。パリティ計算(3.3節)の対象からは、ViewerViewModelと同じく
/// 除外ページを明示的に取り除く(readableKeys参照)。
@MainActor
final class BookLayoutEditorViewModel: ObservableObject {
    /// 右ペインの1行。安定した識別子はpageKey(PageRef.sortKey)。
    struct Row: Identifiable, Equatable {
        let pageKey: String
        /// BookLoaderが返す自然順のbook.pages内でのインデックス。PageLoader.thumbnail(at:)は
        /// この自然順インデックスを基準にするため、並べ替え後の表示位置とは別に保持する。
        let rawIndex: Int
        let displayName: String
        /// この画像が入っているフォルダ/書庫の、本の直下からの相対パス(PageLocation.folderPath)。
        /// 本の直下にある画像ではnil。
        let folderPath: String?
        /// 除外ページを取り除いた「読書順」でのインデックス(ViewerViewModel.currentIndexと
        /// 同じ空間)。ジャンプ先・＋で作るブックマークの番号に使う。除外ページはnil。
        /// ブックマークとの突き合わせは番号ではなく鍵(pageKey)で行う(bookmarksByRowKey。監査 BE-1)。
        let effectiveReadingIndex: Int?
        var id: String { pageKey }

        /// ツールチップ等、1つの文字列で「本の中のどこの画像か」を示したいときに使う
        /// (PageLocation.fullPathと同じ組み立て)。
        var fullPath: String {
            guard let folderPath else { return displayName }
            return "\(folderPath)/\(displayName)"
        }
    }

    /// rebuildRowsが必要とするページ情報だけを抜き出したもの。
    ///
    /// 行の組み立てにはPageRef.sortKeyとdisplayName、それにその画像の居場所(folderPath)しか
    /// 要らない。MangaBookから作る経路と、ディスクキャッシュ(BookPageListCache)から作る経路の
    /// 両方でこの型を使うことで、本体の読み込みを待たずに同じ行を組み立てられるようにしている。
    struct PageDescriptor: Equatable, Sendable {
        let sortKey: String
        let displayName: String
        /// PageLocation.folderPath。キャッシュがこの項目を持たない古い版だった場合はnilになり、
        /// 本体の読み込み完了後に行が組み立て直されて埋まる。
        let folderPath: String?
    }

    enum LoadState: Equatable {
        case loading
        case loaded
        case failed
    }

    let bookID: String
    private let layoutStore: LayoutStore
    private let preferences: AppPreferences
    /// ページの並びを変えたとき、既存のブックマークの番号を鍵から振り直す(ページ番号(スロット)ではなくファイルに
    /// 追従させる。renumberBookmarks参照。ユーザー報告・監査 BE-1)。
    private let bookmarkStore: BookmarkStore

    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var rows: [Row] = []
    /// この本の現在のページ単位レイアウト設定(pageKey→state)のスナップショット。
    ///
    /// 以前はPageRowView(右ペインの各行)が自分のcurrentLayoutStateを表示するたびに
    /// layoutStore.pageOverride(forBookID:pageKey:)でSwiftDataへ直接フェッチしていたが、
    /// 「あるページのレイアウトを変更すると無関係な他のページまで変わって見える/レイアウトなしに
    /// 戻ってしまう」という不具合が報告された(ユーザー報告)。1回のレイアウト変更の中で
    /// 複数ページへの書き込み(anchorPinStates + LayoutAutoCalculator.recalculateの結果の反映)が
    /// 連続して発生する際、各行が「今この瞬間のSwiftDataの状態」を都度フェッチしに行くと、
    /// 書き込みの合間の一時的な状態を拾ってしまう余地があった。そのため、書き込みが完了した
    /// 後にこのViewModelが1回だけ確定させたスナップショットをPublishし、各行はそれだけを
    /// 参照する形に統一する(currentOverridesByKey/refreshEffectiveIndices参照)。
    @Published private(set) var pageLayoutStates: [String: PageLayoutState] = [:]
    /// 4.3節: 並べ替えの結果、隣接関係が変わった見開き右/見開き左の設定を削除した場合に表示する
    /// 警告バナーの文言。nilなら非表示。表示中に他の操作をしても自動では消えない
    /// (呼び出し側が明示的にdismissWarning()を呼ぶまで残す。誤って見落とさないため)。
    @Published private(set) var reorderWarningMessage: String?
    /// PageLoaderが用意できた回数。右ペインの各行は、この値をサムネイル取得タスクの識別子に
    /// 含めている(BookmarkListView.PageRowViewの.task(id:)参照)。
    ///
    /// キャッシュから先に行だけを描いた時点ではPageLoaderがまだ存在せず、その状態で走った
    /// サムネイル取得は空振りする。本体の読み込みが終わってPageLoaderができたときにこの値を
    /// 進めることで、各行のタスクが自動的に走り直してサムネイルが後から埋まる。
    @Published private(set) var pageLoaderGeneration = 0
    /// 本体(MangaBook)の読み込みが終わり、レイアウトの変更・並べ替えが行える状態かどうか。
    ///
    /// ページ一覧のキャッシュだけで先に行を描いている間はfalse。この間、レイアウト設定の
    /// 書き込み(LayoutStore.setPageLayoutStateなど)はMangaBookを必要とするため実行できない。
    /// 押しても何も起きないボタンを見せるほうが不親切なので、呼び出し側(BookmarkListView)は
    /// この値を見て該当する操作を明示的に無効化する。
    @Published private(set) var isBookReady = false

    private var book: MangaBook?
    private var pageLoader: PageLoader?

    /// この本へ書くときに窓口へ渡す値(2026-12-16、要求 Q38・例外なし)。本のパスか、読み込みで解決した場所のどちらかが**書く瞬間に**
    /// シークレットフォルダの中なら `.discarded`(どちらも `Recording.of` に通す ―― 以前はキャッシュだけを止め、保存データは編集できた)。
    var recording: Recording {
        if let location = book?.sourceURL.path, Recording.of(bookID: location, leavesNoRecord: false) == .discarded {
            return .discarded
        }
        return Recording.of(bookID: bookID, leavesNoRecord: false)
    }

    /// 追加・変更の操作を使えるか(淡色と「シークレットフォルダの本のため、保存しません。」の判定)。削除の操作はこれを見ない。
    var canEdit: Bool { recording == .kept }
    private var secretFoldersObserver: NSObjectProtocol?
    /// シークレットフォルダの一覧の変わった知らせを聞く先(`AppState.init(secretFolderChanges:)` と同じ)。
    private let secretFolderChanges: NotificationCenter

    /// load()でstartAccessingSecurityScopedResource()に成功したURL(していなければnil)。
    ///
    /// このViewModelは、読み込みが終わった後もサムネイル・フル解像度画像の取得のために
    /// pageLoader経由で元のファイルを読み続けるため、load()の中でアクセスを閉じることはできず、
    /// このインスタンスが生きている間ずっと開いたままにしておく必要がある。そのため対になる
    /// stopAccessingSecurityScopedResource()はdeinitで呼ぶ。
    ///
    /// 以前は`_ = url.startAccessingSecurityScopedResource()`と開きっぱなしにしており、
    /// 左ペインで本を選び替えるたび(このViewModelは右ペインごと.id(bookID)で作り直される)に
    /// 1つずつアクセス権がリークしていた。
    private var securityScopedURL: URL?

    /// この本の実効的な読み方向。「見開き右/見開き左」を実際の画面上の右/左と一致させるため、
    /// anchor(forPageKey:explicitState:in:)/anchorPinStates/setPageLayoutの計算にこれを使う。
    /// 優先順位はビューアで開いたときと同じ: 本ごとの上書き(BookLayoutSettings) > まだ取り込んでいない
    /// ファイル自身(EPUB/PDF/ComicInfo)の指定 > 最後にビューアで表示していた向き(BookReadingState) > 環境設定の既定値。
    ///
    /// ■ 2026-09-26 に直した2点(「暗黙の既定値」の点検)
    /// 以前はファイルの指定を上書きより**先に**見ていた(ファイルの指定が常に勝った頃の名残。CLAUDE.md
    /// 「EPUB/PDF layout is a seed」)。EPUB の向きを変えたあとも、見開き右/左の計算だけがファイルの向きで行われていた。
    /// ファイルの指定は初めて開いたときに上書きとして取り込まれる(LayoutStore.importSourceLayoutIfNeeded)ので、
    /// 取り込み済みの本では見ない。
    /// また BookReadingState を見ておらず、「ビューアの r キーで切り替えただけの本(上書きは作られない)では
    /// ずれるが、実用上は一致する」としていたが、実際には上書きの無い本ではいつもずれていた。
    /// (以前はprivateだったが、ユーザー報告: 編集ウインドウの読み方向ドロップダウンが
    /// 上書き未設定のときに常に「既定」と表示され、実際に画面がどちら向きで開かれるのか
    /// 分からなかったため、BookmarkListView.swift側のPickerがこの実効値を直接表示できるよう
    /// 公開した。)
    var effectiveReadingDirection: ReadingDirection {
        let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
        if let override = settings?.readingDirectionOverride { return override }
        if settings?.didImportSourceLayout != true, let hint = book?.sourceLayoutHint?.pageProgressionDirection {
            return hint
        }
        return lastShownReadingDirection ?? preferences.defaultReadingDirection
    }

    /// 最後にビューアで表示していた読み方向(LayoutStore.lastShownDisplaySettings)。effectiveReadingDirection は
    /// ページごとの計算で何度も読まれるので、DB の全件フェッチを毎回しないよう控えておく。作ったときと load()、
    /// この本宛ての layoutDataDidChange と lastShownDisplaySettingsDidChange で読み直す(2026-10-04 の監査 BE-5 まで、
    /// BookReadingState の変化は誰も知らせず、ビューアの r キーで向きを変えても右ペインは古い向きのままだった)。
    /// 値が変わったら描き直させる(読み方向の表示は effectiveReadingDirection を直に読む)。
    private var lastShownReadingDirection: ReadingDirection? {
        didSet { if lastShownReadingDirection != oldValue { objectWillChange.send() } }
    }
    private var lastShownDisplayObserver: NSObjectProtocol?

    /// この本のレイアウトデータが、このViewModel自身の書き込みメソッドを経由せずに変更された
    /// 場合(例: BookmarkListView.swift「レイアウトを全削除」ボタンがlayoutStore.
    /// discardPageLayout(forBookID:)を直接呼ぶ経路)に気づくための監視トークン。
    ///
    /// 以前はこのViewModelに通知の購読が無く、自分自身のsetPageLayout/clearPageLayout等の
    /// 書き込みメソッドの最後でrefreshEffectiveIndices()を呼ぶことでしか状態を更新しなかった。
    /// そのため「レイアウトを全削除」した直後は表示(pageLayoutStates/rows)が変わらないまま
    /// (どれか1ページを手動で変更して初めて、その書き込みのrefreshEffectiveIndices()経由で
    /// 一斉に正しい状態へ更新される)という不具合(ユーザー報告)があった。ViewerViewModelの
    /// layoutDataChangeObserverと同じ考え方で、この本(bookID)宛ての変更通知を購読し、
    /// 気づいたら都度refreshEffectiveIndices()で読み直す。
    private var layoutDataChangeObserver: NSObjectProtocol?

    /// ページ一覧・サムネイルのディスクキャッシュの置き場所(BookDiskCaches。テストは一時フォルダのものを渡す)。
    private let diskCaches: BookDiskCaches

    init(
        bookID: String, layoutStore: LayoutStore, preferences: AppPreferences, bookmarkStore: BookmarkStore,
        diskCaches: BookDiskCaches = .shared, secretFolderChanges: NotificationCenter = .default
    ) {
        self.bookID = bookID
        self.secretFolderChanges = secretFolderChanges
        self.diskCaches = diskCaches
        self.layoutStore = layoutStore
        self.preferences = preferences
        self.bookmarkStore = bookmarkStore
        self.lastShownReadingDirection = layoutStore.lastShownDisplaySettings(forBookID: bookID)?.readingDirection

        let ownBookID = bookID
        // シークレットフォルダの一覧が変わったら、編集の可否を決め直して描き直させる(canEdit は書く瞬間の一覧を読む)。
        secretFoldersObserver = secretFolderChanges.addObserver(
            forName: SecretFolderStore.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        layoutDataChangeObserver = NotificationCenter.default.addObserver(
            forName: .layoutDataDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            // queue: .mainを指定しているため実行時には必ずMainActor上で呼ばれるが、クロージャ
            // 自体の型はMainActorに分離されていないため、コンパイラは静的にそれを保証できない
            // (ViewerViewModel.layoutDataChangeObserver/BookmarkStore.changeObserverの
            // 同種のコメント参照)。
            MainActor.assumeIsolated {
                let changedBookID = notification.userInfo?["bookID"] as? String
                guard changedBookID == nil || changedBookID == ownBookID else { return }
                self?.reloadLastShownReadingDirection()
                self?.refreshEffectiveIndices()
            }
        }
        lastShownDisplayObserver = NotificationCenter.default.addObserver(
            forName: LayoutStore.lastShownDisplaySettingsDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard notification.userInfo?["bookID"] as? String == ownBookID else { return }
                self?.reloadLastShownReadingDirection()
            }
        }
        #if DEBUG
        DebugLiveInstances.didCreate("BookLayoutEditorViewModel")
        #endif
    }

    deinit {
        #if DEBUG
        DebugLiveInstances.didRelease("BookLayoutEditorViewModel")
        #endif
        if let layoutDataChangeObserver {
            NotificationCenter.default.removeObserver(layoutDataChangeObserver)
        }
        if let lastShownDisplayObserver {
            NotificationCenter.default.removeObserver(lastShownDisplayObserver)
        }
        if let secretFoldersObserver {
            secretFolderChanges.removeObserver(secretFoldersObserver)
        }
        // load()で開いたセキュリティスコープ付きアクセスを閉じる(securityScopedURLのコメント参照)。
        // pageLoaderが既に開いているファイルハンドルはこの呼び出しでは無効にならないため、
        // 読み込み中のサムネイル取得が残っていても影響しない(どのみち結果はもう表示されない)。
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }

    /// 右ペインが画面から外れた(左ペインで別の本へ切り替えた、またはウインドウを閉じた)ときに、
    /// PageLoaderのメモリキャッシュ・走行中の読み込み・書庫のファイルハンドルを明示的に手放す
    /// (監査で指摘)。deinitに任せると、ViewerViewModel.releaseResourcesと同じ理由
    /// (SwiftUIが古い@StateObjectを1世代抱えたままにすることがある)で、切り替え前の本の
    /// サムネイル・ページ画像キャッシュが残留する。呼び出し元はBookmarkDetailPaneの.onDisappear。
    func releaseResources() {
        guard !hasReleasedResources else { return }
        hasReleasedResources = true
        let loader = pageLoader
        Task { await loader?.releaseAllResources() }
    }

    private func reloadLastShownReadingDirection() {
        lastShownReadingDirection = layoutStore.lastShownDisplaySettings(forBookID: bookID)?.readingDirection
    }

    /// releaseResources()が既に走ったか(二重の後始末を避ける。ViewerViewModelと同じ形)。
    private var hasReleasedResources = false

    /// この本を読み込む。resolvedURL(セキュリティスコープ付きブックマーク、またはbookIDの
    /// 素のパス)が解決できない、または読み込み自体に失敗した場合は.failedになる
    /// (呼び出し側はContentUnavailableView等で案内する)。
    /// ユーザー報告: 左ペインで本を選び直すたびに、右ペイン全体がBookLoader.load(from:)の
    /// 完了を待たされていた。この読み込みは書庫の全走査(入れ子書庫があれば展開まで)を伴う
    /// ため、本を行き来するだけで毎回そのぶん待たされる。
    ///
    /// 右ペインの行が本体に依存しているのはページの並び順とファイル名だけで、レイアウト状態も
    /// ブックマークもDB(SwiftData)から即座に引ける。そこで次の2段構えにした。
    /// 1. 前回のページ一覧がキャッシュ(BookPageListCache)にあれば、それだけで行を組み立てて
    ///    すぐに表示する(この時点でレイアウト列・ブックマーク列・並べ替えは操作できる)。
    /// 2. 本体の読み込みは裏で続け、終わったらPageLoaderを用意してサムネイルを後追いで埋める
    ///    (pageLoaderGeneration参照)。ページ一覧がキャッシュと食い違っていた場合(本体が
    ///    差し替えられた等)だけ、行を組み立て直す。
    func load() async {
        loadState = .loading
        isBookReady = false
        reloadLastShownReadingDirection()

        let cached = await diskCaches.pageLists.pageList(forBookID: bookID)
        let cachedDescriptors = cached?.pages.map {
            PageDescriptor(sortKey: $0.sortKey, displayName: $0.displayName, folderPath: $0.folderPath)
        }
        if let cachedDescriptors, !cachedDescriptors.isEmpty {
            rebuildRows(from: cachedDescriptors)
            loadState = .loaded
        }

        // URLの解決(セキュリティスコープ付きブックマーク)自体もメインスレッドを止めうるため、
        // DBを読む部分だけをここで済ませ、解決はメインアクターの外(FileSystem、期限つき)で行う。
        // 手がかりはブックマーク → レイアウトの順(StoredBookLocator。2026-10-04 の監査 BE-12 ―― 以前はレイアウトの行の
        // ブックマークだけを見たので、ブックマークしか持たない本(許可の無い場所の本を直接開いてブックマークだけ付けた)は素のパスが
        // サンドボックスの外で読めず「見つかりません」になった。左ペインのダブルクリックでは開けるのに)。裏の読み込みなので
        // 繋がっていないボリュームへは繋ぎに行かない(.background)。
        let material = await StoredBookLocator.material(forBookID: bookID, records: layoutStore.records)
        guard case .found(let url) = await StoredBookLocator.resolve(material, purpose: .background) else {
            // キャッシュから描けていても、本体が見つからないことに変わりはないので
            // 素直にエラー表示へ倒す(サムネイルもジャンプも機能しないため)。
            loadState = .failed
            return
        }
        // 万一load()が複数回呼ばれた場合に備えて、前回のアクセスを閉じてから開き直す
        // (startAccessingSecurityScopedResourceは参照カウント式のため、開いた回数と同じだけ
        // 閉じないと解放されない)。
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = url.startAccessingSecurityScopedResource() ? url : nil
        // シークレットフォルダの本は、ページ一覧とサムネイルのディスクキャッシュも保存データも書かない(SecretFolderStore。要求 Q38・
        // 例外なし)。材料は本のパスと解決した場所の 2 つ: 解決した場所は BookLoader.load と PageLoader が、本のパスはここで
        // `Recording.of` に通す。
        let isSecret = Recording.of(bookID: bookID, leavesNoRecord: false) == .discarded
        guard var loaded = try? await BookLoader.load(from: url, cachesPageList: !isSecret, caches: diskCaches) else {
            loadState = .failed
            return
        }
        // レイアウトの行を作る書き込み(並べ替え・除外・読み方向)が使う居場所の事実(識別子・指紋・ブックマーク)を、メインの外で
        // 求めておく(`MangaBook.sourceFacts`。2026-10-11 の規約監査 ―― 以前は行を作るときにメインで問い合わせていた)。
        let sourceURL = loaded.sourceURL
        loaded.sourceFacts = await BookSourceFacts.gather(sourceURL, makesBookmark: true)
        // 読み込み中に右ペインが画面から外れて解放済みになっていたら、ここで新しい
        // PageLoaderを作らない(作っても使われないまま1世代ぶん抱え込まれるだけのため。
        // releaseResources()のコメント参照)。
        guard !hasReleasedResources else { return }
        book = loaded
        // 本をめくる画面なので、ネットワークボリューム上の本は残りを裏で取り寄せる(PageLoader.init のコメント)。
        // サムネイルのディスクキャッシュは PageLoader が本の場所で決める(要求 Q38)。ここで渡すのは本のパスの側だけ。
        // リソースモニタに題を出さないのは書き込みではないので、2 つの材料のどちらかで今どおり決める。
        let hidesTitle = isSecret || SecretFolderStore.isSecretAppWide(url)
        pageLoader = PageLoader(book: loaded, usesThumbnailDiskCache: !isSecret, diskCaches: diskCaches,
                                imageCacheLimitBytes: preferences.pageImageCacheLimitBytes, stagesWholeFile: true,
                                memoryUsageRole: .bookmarkEditor(title: hidesTitle ? nil : loaded.title),
                                rotationOverrides: loadedRotations())
        pageLoaderGeneration &+= 1
        isBookReady = true

        let descriptors = loaded.pages.map {
            PageDescriptor(
                sortKey: $0.sortKey,
                displayName: $0.displayName,
                folderPath: $0.location(inBookAt: loaded.sourceURL).folderPath
            )
        }
        // キャッシュから描いた内容と同じなら組み立て直さない(無駄な再描画とちらつきを避ける)。
        // キャッシュへの書き戻しはBookLoader.load(from:)側で一括して行うため、ここでは不要
        // (BookLoader.loadのコメント参照)。
        if descriptors != cachedDescriptors {
            rebuildRows(from: descriptors)
        } else {
            // 行はキャッシュから組んだまま。本体が揃ったので、ブックマークの番号をこの並びへ振り直す(renumberBookmarks)。
            renumberBookmarks()
        }
        loadState = .loaded
    }

    /// 読み込み済みの本から行を組む。**テストのための口**で、通常の経路は上の`load()`。
    ///
    /// `load()` はディスクキャッシュを読み、その先の `BookLoader.load(from:)` はそこへ書き戻す。`load()` を通すテストは
    /// init の `diskCaches` に一時フォルダのものを渡す(2026-10-11)。こちらは本を自分で用意したいテストのためのもので、
    /// 行の組み立てと `PageLoader` の用意は `load()` と同じ。
    ///
    /// - Parameter usesDiskCaches: `PageLoader` が共有のディスクキャッシュ(サムネイル・
    ///   ページ寸法)を使うか。既定はこれまでどおり使う。
    func load(book loaded: MangaBook, usesDiskCaches: Bool = true) {
        reloadLastShownReadingDirection()
        book = loaded
        pageLoader = PageLoader(
            book: loaded, usesThumbnailDiskCache: usesDiskCaches, diskCaches: diskCaches,
            imageCacheLimitBytes: preferences.pageImageCacheLimitBytes, stagesWholeFile: true,
            memoryUsageRole: .bookmarkEditor(title: usesDiskCaches ? loaded.title : nil),
            rotationOverrides: loadedRotations()
        )
        pageLoaderGeneration &+= 1
        isBookReady = true
        rebuildRows(from: loaded)
        loadState = .loaded
    }

    /// pageOrderOverride(2.3節)を反映した表示順でrowsを組み立て直す。
    private func rebuildRows(from book: MangaBook) {
        rebuildRows(from: book.pages.map {
            PageDescriptor(
                sortKey: $0.sortKey,
                displayName: $0.displayName,
                folderPath: $0.location(inBookAt: book.sourceURL).folderPath
            )
        })
    }

    /// この本のページ順の由来。本体を読み込めた後はMangaBookの値そのもの。キャッシュから
    /// 行を組み立てる段階では本体が無いため、bookID(パス)の拡張子から推定する
    /// (PDF/EPUBは.document。BookExportViewModel.resolveDefaultCoverNameと同じ判定)。
    private var pageOrderSource: PageOrderSource {
        book?.pageOrderSource ?? ((isPDFFile(bookID) || isEpubFile(bookID)) ? .document : .fileName)
    }

    /// 最後に行を組んだページの材料(自然順)。他所でページ順が変わったときに組み直すため(`refreshEffectiveIndices`)。
    private var pageDescriptors: [PageDescriptor] = []

    /// 保存されているページ順で並べたときの鍵の並び(除外ページを含む。`rebuildRows` と同じ式)。
    private func storedOrderKeys(for pages: [PageDescriptor]) -> [String] {
        EffectivePageOrder.orderedPages(
            for: pages, pageOrderSource: pageOrderSource,
            pageOrderOverride: layoutStore.bookLayoutSettings(forBookID: bookID)?.pageOrderOverride, excludedKeys: []
        ).map(\.sortKey)
    }

    private func rebuildRows(from pages: [PageDescriptor]) {
        pageDescriptors = pages
        let overrideOrder = layoutStore.bookLayoutSettings(forBookID: bookID)?.pageOrderOverride
        // ビューアと同じ実効順で並べる(EffectivePageOrderが唯一の適用点)。以前はpageOrderOverrideの
        // 並べ替えだけをここに別実装で持っていて、当時あった環境設定「並び順をFinderに揃える」を
        // 見ておらず、並びが実際に入れ替わる命名の本では右ペインの行順・読書順の番号がビューアと
        // 食い違っていた。
        // 除外ページもこの一覧には(読書順の番号なしで)表示するため、excludedKeysは空で呼ぶ。
        let orderedPages = EffectivePageOrder.orderedPages(
            for: pages, pageOrderSource: pageOrderSource,
            pageOrderOverride: overrideOrder, excludedKeys: []
        )
        // sortKeyをキーにする辞書は、uniqueKeysWithValues(重複キーで実行時トラップ)ではなく
        // 「最初の1件を採る」形で組み立てる。PageRef.sortKeyは、書庫の中に`a.zip`という
        // ファイルと`a.zip/`というフォルダが同居しているような作りの本では、入れ子書庫の
        // 展開結果("a.zip/01.jpg")とフォルダ内の画像のパスが偶然一致しうる
        // (BookLoader.collectPagesのsortKeyPrefix参照。PageRef.idは区切り文字が異なるため
        // 衝突しない)。稀なケースだが、本を開いただけでクラッシュする理由にはならない。
        let rawIndexByKey = Dictionary(
            pages.enumerated().map { ($1.sortKey, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let baseRows = orderedPages.map { page in
            Row(
                pageKey: page.sortKey,
                rawIndex: rawIndexByKey[page.sortKey] ?? 0,
                displayName: page.displayName,
                folderPath: page.folderPath,
                effectiveReadingIndex: nil
            )
        }
        let overridesByKey = currentOverridesByKey()
        pageLayoutStates = overridesByKey
        rows = recomputeEffectiveIndices(for: baseRows, overridesByKey: overridesByKey)
        renumberBookmarks()
    }

    /// この本のPageLayoutOverrideを、pageKeyをキーにした辞書として一括取得する。
    /// 以前はrecomputeEffectiveIndices/readableKeysの内部で1ページずつlayoutStore.pageOverride
    /// (SwiftDataへの個別のpredicateフェッチ)を呼んでいたが、ページ数が多い本では
    /// 1回のレイアウト変更につき数百回ものフェッチが発生していた。ViewerViewModel.
    /// reloadLayoutDataと同じく、1回の一括取得(pageOverrides(forBookID:))で辞書を組み立てて
    /// 使い回す形に統一する(setPageLayout実行中に個々のページの除外状態の判定がぶれる余地を
    /// なくす副次的な効果もある)。
    private func currentOverridesByKey() -> [String: PageLayoutState] {
        var result: [String: PageLayoutState] = [:]
        for override in layoutStore.pageOverrides(forBookID: bookID) {
            result[override.pageKey] = override.state
        }
        return result
    }

    /// 除外ページにnilを割り当てながら、順にeffectiveReadingIndexを振り直す。
    /// overridesByKeyは呼び出し元が(currentOverridesByKey()で)1回だけ取得したスナップショットを
    /// 渡す(この関数自体はSwiftDataへ問い合わせない。pageLayoutStatesのコメント参照)。
    private func recomputeEffectiveIndices(for rows: [Row], overridesByKey: [String: PageLayoutState]) -> [Row] {
        var counter = 0
        return rows.map { row in
            guard overridesByKey[row.pageKey] != .excluded else {
                return Row(
                pageKey: row.pageKey,
                rawIndex: row.rawIndex,
                displayName: row.displayName,
                folderPath: row.folderPath,
                effectiveReadingIndex: nil
            )
            }
            let index = counter
            counter += 1
            return Row(
                pageKey: row.pageKey,
                rawIndex: row.rawIndex,
                displayName: row.displayName,
                folderPath: row.folderPath,
                effectiveReadingIndex: index
            )
        }
    }

    /// サムネイル(軽量)を取得する。rawIndexはPageLoaderの自然順インデックス
    /// (Row.rawIndex参照。表示順のインデックスではないので注意)。
    func thumbnail(rawIndex: Int) async -> CGImage? {
        await pageLoader?.thumbnail(at: rawIndex)
    }

    /// 行のサムネイルにカーソルをホバーしたときの拡大プレビュー(ユーザー要望)用の画像。
    /// thumbnail(rawIndex:)は進捗バー用の軽量版(240px程度)で、そのまま拡大表示すると
    /// 粗くなるため、こちらはポップオーバーの枠に合わせた解像度
    /// (AppPreferences.thumbnailHoverPreviewPixelSize。以前はビューアと同じ原寸を読んでいた)
    /// で返す。ホバーしたときだけ呼ばれる想定(常時読み込むと本によっては重くなるため)。
    func previewImage(rawIndex: Int) async -> CGImage? {
        await pageLoader?.gridThumbnail(
            at: rawIndex, maxPixelSize: preferences.thumbnailHoverPreviewPixelSize, usesDiskCache: false
        )
    }

    func dismissReorderWarning() {
        reorderWarningMessage = nil
    }

    // MARK: - 並べ替え(4.3節)

    /// ドラッグ&ドロップ並べ替え(4.3節、BookmarkListView.pageListContentの.onMove)。
    ///
    /// source/destinationは、SwiftUIのList/ForEachが実際に描画している配列
    /// (displayedPageKeys。除外ページを一覧末尾へファイル名順で回す表示専用の並べ替えを
    /// 適用済みのもの。BookmarkListView.displayedRows参照)の中でのインデックスを指す。
    /// これはrows(pageOrderOverrideとして永続化される「真の」並び順)とは別のインデックス
    /// 空間のため、そのままrowsへ適用すると誤った位置に並べ替えてしまう
    /// (以前はこれを避けるため、除外ページが1件でもある間はドラッグ自体を丸ごと無効化して
    /// いたが、上下ボタン(movePageUp/movePageDown)はpageKeyでrows自体を直接操作するため
    /// 除外ページがあっても問題なく動作しており、ドラッグだけ使えないのは不自然だという
    /// ユーザー報告を受けて、この関数側でインデックス空間の変換を行うように修正した)。
    ///
    /// 除外ページ自身は、並べ替え前にrows上で直前にあった「読める(除外されていない)」ページに
    /// 付随したまま、そのページと一緒に新しい位置へ移動する(先頭にある除外ページは「先頭
    /// グループ」として扱う)。除外ページ同士やそれ単体の「正しい位置」という概念自体が
    /// 意味を持たないため、これは実用上十分な近似であり、読めるページの新しい相対順だけを
    /// 正しく反映することを優先している。
    func movePages(displayedPageKeys: [String], fromOffsets source: IndexSet, toOffset destination: Int) {
        // ドラッグでつまんだ(=ユーザーが直接操作した)ページを、更新後のビューア画面の表示に
        // 含めるための対象として通知する(ユーザー要望。postLayoutFocusChange参照)。
        // 複数選択のドラッグは現状のUIでは起こらない想定だが、念のため最初の1件を使う。
        let focusPageKey = source.first.flatMap { displayedPageKeys.indices.contains($0) ? displayedPageKeys[$0] : nil }

        var displayedOrder = displayedPageKeys
        displayedOrder.move(fromOffsets: source, toOffset: destination)

        let readableKeys = Set(rows.compactMap { $0.effectiveReadingIndex != nil ? $0.pageKey : nil })
        // displayedOrderのうち、読める(除外されていない)ページだけを取り出した新しい相対順。
        let newReadableOrder = displayedOrder.filter { readableKeys.contains($0) }

        // 並べ替え前(rows)の時点で、各除外ページが直前のどの読めるページに付いていたかを
        // 記録しておく(先頭にある除外ページはleadingExcludedへ)。
        var leadingExcluded: [String] = []
        var trailingExcludedByAnchor: [String: [String]] = [:]
        var currentAnchor: String?
        for row in rows {
            if readableKeys.contains(row.pageKey) {
                currentAnchor = row.pageKey
            } else if let currentAnchor {
                trailingExcludedByAnchor[currentAnchor, default: []].append(row.pageKey)
            } else {
                leadingExcluded.append(row.pageKey)
            }
        }

        var newOrder = leadingExcluded
        for key in newReadableOrder {
            newOrder.append(key)
            newOrder.append(contentsOf: trailingExcludedByAnchor[key] ?? [])
        }

        // rebuildRowsと同じ理由で「最初の1件を採る」形にする(Row.pageKeyはPageRef.sortKeyそのもの)。
        let rowsByKey = Dictionary(rows.map { ($0.pageKey, $0) }, uniquingKeysWith: { first, _ in first })
        let reordered = newOrder.compactMap { rowsByKey[$0] }
        applyNewOrder(reordered, focusPageKey: focusPageKey)
    }

    /// 上へ/下へ(選んだ行を 1 つ動かす)。**読めるページの並びで 1 つ**動かす(除外ページは、ドラッグと同じく直前の読めるページに
    /// 付いたまま動く ―― `movePages`)。
    ///
    /// 以前は真の並び(`rows`。除外ページを含む)で隣と入れ替えていたので、隣が除外ページだと表示は何も変わらないのに並びと
    /// 見開きの指定だけが書き換わり、除外ページを選んで押すと、読めるページの隣り合いは変わっていないのに見開き左右が外れた
    /// (2026-10-04、監査 BE-8)。除外ページ(読書順の番号を持たない行)は動かさない(画面の上へ/下へも淡色 ―― BookmarkListView)。
    func movePageUp(at index: Int) {
        moveReadablePage(at: index, by: -1)
    }

    func movePageDown(at index: Int) {
        moveReadablePage(at: index, by: 1)
    }

    /// 上へ(`offset` が -1)/下へ(+1)で、このページを動かせるか: 読めるページで、読めるページの並びの端でないとき(2026-10-04 の
    /// レビュー R2-5。以前は端の行でも押せて、黙って何もしなかった)。`moveReadablePage` と同じ判定。
    func canMovePage(withKey pageKey: String, by offset: Int) -> Bool {
        let readable = rows.filter { $0.effectiveReadingIndex != nil }.map(\.pageKey)
        guard let position = readable.firstIndex(of: pageKey) else { return false }
        return readable.indices.contains(position + offset)
    }

    private func moveReadablePage(at index: Int, by offset: Int) {
        // 押せるか(淡色)と同じ判定で断る(除外ページ・端の行)。
        guard rows.indices.contains(index), canMovePage(withKey: rows[index].pageKey, by: offset) else { return }
        let readable = rows.filter { $0.effectiveReadingIndex != nil }.map(\.pageKey)
        guard let position = readable.firstIndex(of: rows[index].pageKey) else { return }
        let target = position + offset
        // movePages が受け取るのは表示の並び(読めるページ → 除外ページ)。除外ページの位置は movePages が `rows` から求める。
        let displayed = readable + rows.filter { $0.effectiveReadingIndex == nil }.map(\.pageKey)
        // `move(fromOffsets:toOffset:)` の行き先は「取り除く前の並び」での位置(下へ動かすときは 1 つ先の後ろ)。
        movePages(
            displayedPageKeys: displayed, fromOffsets: IndexSet(integer: position),
            toOffset: offset > 0 ? target + 1 : target
        )
    }

    /// 「表示順を初期化する」(4.3節)。自然順ソートへ戻す。
    func resetOrder() {
        guard let book else { return }
        layoutStore.setPageOrderOverride(for: book, nil, recording: recording)
        rebuildRows(from: book)
    }

    /// 見開きの隣り合い(次・前のページ)。**読めるページだけ**で見る(除外ページは読む流れに無いので、除外ページを挟んで
    /// 隣り合う 2 ページは見開きの相手どうし。2026-10-04、監査 BE-8 ―― 以前は除外ページを含めて比べ、除外ページを動かしただけで
    /// 見開き左右を外していた)。
    private func neighborMaps(for rows: [Row]) -> (next: [String: String], previous: [String: String]) {
        let rows = rows.filter { $0.effectiveReadingIndex != nil }
        var next: [String: String] = [:]
        var previous: [String: String] = [:]
        for index in rows.indices {
            if index + 1 < rows.count {
                next[rows[index].pageKey] = rows[index + 1].pageKey
            }
            if index > 0 {
                previous[rows[index].pageKey] = rows[index - 1].pageKey
            }
        }
        return (next, previous)
    }

    /// 並べ替え結果を確定し、隣接関係が変わった「見開き右」「見開き左」の設定を削除する(2.3節)。
    /// 「単一ページ」「除外」は隣接関係に依存しないページ自体の性質のため保持する。
    ///
    /// - Parameter focusPageKey: ユーザーが直接動かしたページ(ドラッグでつまんだ行、または
    ///   上下ボタンで動かした選択中の行)。指定があれば、この本を今開いている他のウインドウ/
    ///   タブへ「更新後の表示にこのページを含めてほしい」と伝える(ユーザー要望。
    ///   postLayoutFocusChange参照)。resetOrder(本全体の並び順初期化)には単一の対象ページが
    ///   無いため、呼び出し元では渡さない。
    private func applyNewOrder(_ newRows: [Row], focusPageKey: String? = nil) {
        guard let book else { return }
        let oldNeighbors = neighborMaps(for: rows)
        // 並べ替え開始時点のスナップショットを1回だけ取得する(以前は下のループ内で行ごとに
        // layoutStore.pageOverride(forBookID:pageKey:)を個別にフェッチしていたが、pageLayoutStates
        // のコメントで説明している不具合と同じ理由で、書き込みの合間の状態を拾う余地があった)。
        let overridesByKey = currentOverridesByKey()
        let reordered = recomputeEffectiveIndices(for: newRows, overridesByKey: overridesByKey)
        let newNeighbors = neighborMaps(for: reordered)

        // 経緯(ユーザー報告): JSONインポートで見つかったのと同じ「1件ごとにSQLiteへコミット」の
        // 問題が、ここ(ページ並べ替え確定時に隣接関係が変わった見開き左/右の設定を削除する処理)
        // にも残っていた。以前はここでlayoutStore.setPageLayoutState(state: nil)を対象ページ数
        // ぶんループで個別に呼んでおり、そのたびに同期save()+reloadLayoutBookIDs()(全件
        // フェッチ)+通知が発生していた。見開きページを多く手動指定している本を大きく並べ替える
        // (先頭のページを末尾近くへ動かす等)と、隣接関係が変わる見開きページの数だけこれが
        // 起きていた。対象ページをいったんpageKeysToClearへ集計し、
        // clearPageLayoutStates(for:pageKeys:)へまとめて渡すことで、この並べ替え1回につき
        // 保存・再フェッチ・通知を1回にまとめる。
        var pageKeysToClear: Set<String> = []
        for row in rows {
            guard let state = overridesByKey[row.pageKey] else { continue }
            switch state {
            case .spreadLeft:
                if oldNeighbors.next[row.pageKey] != newNeighbors.next[row.pageKey] {
                    pageKeysToClear.insert(row.pageKey)
                }
            case .spreadRight:
                if oldNeighbors.previous[row.pageKey] != newNeighbors.previous[row.pageKey] {
                    pageKeysToClear.insert(row.pageKey)
                }
            case .single, .excluded:
                break
            }
        }
        layoutStore.clearPageLayoutStates(for: book, pageKeys: pageKeysToClear)
        let didClearAny = !pageKeysToClear.isEmpty
        rows = reordered
        layoutStore.setPageOrderOverride(for: book, rows.map(\.pageKey), recording: recording)
        // 上で見開きの設定を削除した可能性があるため、公開用スナップショットを取り直す。
        pageLayoutStates = currentOverridesByKey()
        // ブックマークをページ番号(スロット)ではなくファイルに追従させる(ユーザー報告: 「ブックマークがあるページの順番を
        // 入れ替えると、ブックマークが追従しない(画像は入れ替わったのに元のページ順に居座る)」)。鍵から番号を振り直す
        // (renumberBookmarks。以前は並べ替え前後の番号の対応表で書き換えていたが、除外ページのブックマークの古い番号まで
        // 動かしえた ―― 2026-10-04、監査 BE-1)。
        renumberBookmarks()
        if let focusPageKey {
            postLayoutFocusChange(pageKey: focusPageKey)
        }
        if didClearAny {
            reorderWarningMessage = String(localized: "Pages were reordered. Some layout settings need to be redone.", language: preferences.effectiveLocale)
        }
    }

    // MARK: - レイアウト変更(3.2節・3.3節。ビューアと同じ仕組みをこの編集ウインドウ用に再構成)

    /// pageKey自身が新たに除外される場合を除いた、除外ページ抜きの読書順キー列
    /// (ViewerViewModel.book.pagesに相当する空間)。伝播範囲(3.3節。「本全体」「このページより
    /// 前/後」)を伴う一括更新は、常にこの戻り値(readable)だけを対象に計算する
    /// (LayoutAutoCalculator.recalculateへそのままorderedPageKeysとして渡す)ため、既に
    /// 「除外(非表示)」設定済みのページはここで確実に取り除かれ、一括更新の対象からも
    /// レイアウト計算(パリティ判定)からも除外される。
    ///
    /// overridesByKeyは呼び出し元(setPageLayout)がcurrentOverridesByKey()で一括取得したものを
    /// そのまま渡す(以前はこの関数の中で1ページずつlayoutStore.pageOverviewを呼んでいたが、
    /// ページ数が多い本では1回のレイアウト変更につき数百回のSwiftDataフェッチが発生していた)。
    private func readableKeys(
        currentPageKey: String, newState: PageLayoutState, overridesByKey: [String: PageLayoutState]
    ) -> [String] {
        rows.compactMap { row -> String? in
            if row.pageKey == currentPageKey {
                return newState == .excluded ? nil : row.pageKey
            }
            return overridesByKey[row.pageKey] == .excluded ? nil : row.pageKey
        }
    }

    /// 「見開き右/見開き左」を実際の画面上の右/左と一致させるため、どちらのページと組むか
    /// (前のページ/次のページ)の判定を読み方向(effectiveReadingDirection)で入れ替える
    /// (ViewerViewModel.anchor(forPageAtIndex:explicitState:)の同種のコメント参照)。
    private func anchor(forPageKey pageKey: String, explicitState: PageLayoutState, in readableKeys: [String]) -> LayoutAutoCalculator.Anchor {
        guard explicitState != .excluded, let index = readableKeys.firstIndex(of: pageKey) else {
            return LayoutAutoCalculator.Anchor(pageKeys: [pageKey])
        }
        let pairsWithNextPage: Bool
        switch explicitState {
        case .spreadRight:
            pairsWithNextPage = effectiveReadingDirection == .rightToLeft
        case .spreadLeft:
            pairsWithNextPage = effectiveReadingDirection != .rightToLeft
        case .single, .excluded:
            return LayoutAutoCalculator.Anchor(pageKeys: [pageKey])
        }
        if pairsWithNextPage {
            guard index + 1 < readableKeys.count else { return LayoutAutoCalculator.Anchor(pageKeys: [pageKey]) }
            return LayoutAutoCalculator.Anchor(pageKeys: [pageKey, readableKeys[index + 1]])
        } else {
            guard index - 1 >= 0 else { return LayoutAutoCalculator.Anchor(pageKeys: [pageKey]) }
            return LayoutAutoCalculator.Anchor(pageKeys: [readableKeys[index - 1], pageKey])
        }
    }

    /// anchor.pageKeysは常に[先に読むページ, 2番目に読むページ]の順(anchor(forPageKey:
    /// explicitState:in:)参照)。どちらに「見開き右」「見開き左」を割り当てるかは読み方向による。
    ///
    /// 以前(writeAnchorPin)はこの場でlayoutStore.setPageLayoutStateを直接呼んでいたが、
    /// 呼び出し元が直前にsetPageLayoutStates(まとめ書き)を済ませているため、1回のレイアウト
    /// 操作でsave()+通知が最大3回発生していた。値を返すだけにして呼び出し元でplannedへ
    /// マージしてもらう(ViewerViewModel.anchorPinStatesと同じ修正・同じ理由)。
    private func anchorPinStates(
        _ anchor: LayoutAutoCalculator.Anchor, explicitState: PageLayoutState
    ) -> [String: PageLayoutState] {
        if anchor.pageKeys.count >= 2, let earlier = anchor.pageKeys.first, let later = anchor.pageKeys.dropFirst().first {
            let isRTL = effectiveReadingDirection == .rightToLeft
            // 辞書リテラルにしないのはViewerViewModel.anchorPinStatesと同じ理由(コメント参照)。
            var states: [String: PageLayoutState] = [:]
            states[earlier] = isRTL ? .spreadRight : .spreadLeft
            states[later] = isRTL ? .spreadLeft : .spreadRight
            return states
        } else if let only = anchor.pageKeys.first {
            return [only: explicitState]
        }
        return [:]
    }

    private func isWideImage(width: Int, height: Int) -> Bool {
        guard height > 0 else { return false }
        let ratio = Double(width) / Double(height)
        return ratio >= preferences.singlePageAspectRatioThreshold
    }

    /// 対象ページが「横長画像(見開き表示中でも単ページ扱いにすべき)」かどうかを判定する。
    ///
    /// 以前はthumbnail(rawIndex:)で1ページずつサムネイルを実際にデコードして幅・高さを見て
    /// いたが、判定に必要なのは縦横比だけで、デコードしたピクセルは一切使っていなかった。
    /// 伝播範囲が「本全体」の場合はこれを全ページに対して行うため、ページ数の多い本では
    /// レイアウトの変更操作そのものが目に見えて遅くなっていた。ビューア側の同名メソッド
    /// (ViewerViewModel.wideImageAspectRatios)は既に、ピクセルデコードを伴わない
    /// PageLoader.pageSize(at:)(フォーマットのヘッダーだけを読む)へ置き換え済みで、
    /// この編集ウインドウ側だけが古いままだった。同じ方式に揃える。
    private func wideImageAspectRatios(for pageKeys: [String]) async -> [String: Bool] {
        let keySet = Set(pageKeys)
        var result: [String: Bool] = [:]
        for row in rows where keySet.contains(row.pageKey) {
            guard let size = await pageLoader?.pageSize(at: row.rawIndex) else { continue }
            result[row.pageKey] = isWideImage(width: size.width, height: size.height)
        }
        return result
    }

    /// 4.2節の「レイアウト」ドロップダウンで、レイアウトなし以外に変更した際に呼ぶ。
    /// ビューアのViewerViewModel.setPageLayout(atIndex:to:scope:)と同じアルゴリズムを、
    /// この編集ウインドウのrows(除外ページも含む)向けに再構成したもの。
    ///
    /// overridesByKeyは、起点ページ自身への書き込み(anchorPinStates)より前の時点で1回だけ
    /// 取得したスナップショットを使う。そちら自体が「他のページ」の除外状態を変えることは無い
    /// (起点ページ自身の状態しか書き込まない)ため、この後のreadableKeys/
    /// wideImageAspectRatios/recalculateの計算中に除外状態が変化する心配はない。
    func setPageLayout(pageKey: String, to state: PageLayoutState, scope: LayoutPropagationScope) async {
        guard let book else { return }
        let overridesByKey = currentOverridesByKey()

        // 除外(非表示)から除外以外の状態に変わる場合、ファイル名基準の自然順で想定される位置へ
        // 並び順を補正する(ユーザー要望)。除外中はrows内の位置がそのまま保持される
        // (exclusion自体はrowsを並べ替えない)ため、解除しても元あった無関係な位置に取り残されて
        // しまう。readable/anchorの計算より前に行うことで、以降のパリティ計算・見開き相手の
        // 判定もこの補正後の位置を基準にする(repositionExcludedPageByFilename参照)。
        if overridesByKey[pageKey] == .excluded, state != .excluded {
            repositionExcludedPageByFilename(pageKey: pageKey, overridesByKey: overridesByKey)
        }

        guard scope != .thisPageOnly else {
            // 「このページだけ」は、ユーザーが直接操作したページ自身の行だけを書き換える。
            // 以前はここでもwriteAnchorPin(見開き左/右の相方ページへの書き込みを含む)を
            // 呼んでいたが、「ページ2を見開き左に設定すると、指示していないページ3まで
            // 見開き右に変わる」というユーザー報告により、相方ページへは触れない仕様に変更した。
            // 見開き左/右は、相方ページに明示的な設定が無くても表示時に自動でペアと判定される
            // (ViewerViewModel.shouldPairWithNextPage/layoutHint参照: 隣接する2ページの
            // どちらか一方でも明示指定があれば、もう一方がcenter/left(またはcenter/right)相当
            // でない限りペア表示になる)ため、相方ページの行を書き換える必要は無い。
            layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: book.pages.map(\.sortKey), recording: recording)
            layoutStore.setPageLayoutState(for: book, pageKey: pageKey, state: state, recording: recording)
            // 除外状態が変わった可能性がある(このページ自身が除外される/除外から戻る)ため、
            // effectiveReadingIndexを振り直す。
            refreshEffectiveIndices()
            postLayoutFocusChange(pageKey: pageKey)
            return
        }

        let readable = readableKeys(currentPageKey: pageKey, newState: state, overridesByKey: overridesByKey)
        let pageAnchor = anchor(forPageKey: pageKey, explicitState: state, in: readable)
        let wideness = await wideImageAspectRatios(for: readable)
        let planned = LayoutAutoCalculator.recalculate(
            orderedPageKeys: readable, anchor: pageAnchor, scope: scope,
            isWideImage: { wideness[$0] ?? false }, isRightToLeft: effectiveReadingDirection == .rightToLeft
        )
        // plannedはreadable(既に除外ページを取り除いた読書順キー列)の範囲内でしか計算されない
        // ため、この書き込みが「除外」設定済みのページに触れることは無い(3.3節・要望)。
        // 1件ずつsetPageLayoutStateを呼ぶのではなく、まとめて1回のトランザクションとして
        // 書き込む(setPageLayoutStatesのコメント参照。連続した個別書き込みが原因と思われる
        // 不具合(ユーザー報告)への対策)。起点ページ自身への書き込み(anchorPinStates)も、
        // 別の書き込みとして分けずにここへマージして1回で済ませる。
        //
        // マージの向きは「anchorPinStatesがplannedを上書きする」。これは以前
        // writeAnchorPinをplannedの適用より後に呼んでいたのと同じ意味になる
        // (ViewerViewModel.setPageLayoutと同じ修正・同じ理由)。
        //
        // 経緯(ユーザー報告): 本の先頭ページを「見開き左」に設定しても、実際には「単一
        // ページ」に置き換わってしまう不具合があった。原因は書き込み順序にあった:
        // writeAnchorPinを先に呼ぶと、いったんは正しくspreadLeftが書き込まれるが、
        // scope==.wholeBookの場合、直後にLayoutAutoCalculator.recalculateが内部で
        // anchorPin(起点の組み合わせをそのまま固定する処理。本来はViewerViewModel.
        // autoLayoutFromCurrentView()向けに「現在表示されている組み合わせ」から起点の状態を
        // 再構成するための関数で、ユーザーが直接指定したstateそのものは知らない)を再計算し、
        // plannedに含めてしまう。先頭ページは相方(1つ前のページ)が存在しないためAnchorが
        // 1件だけになり、この場合anchorPinの実装は常に.singleを返す(2ページ揃った通常の
        // ケースでは「見開き左/右」を返すため、この不具合は表面化しなかった)。この.singleが
        // 後からlayoutStore.setPageLayoutStates(planned)で書き込まれ、直前にwriteAnchorPinが
        // 書いた正しいspreadLeftを上書きしてしまっていた。writeAnchorPinをplannedの適用
        // より後に呼ぶことで、ユーザーが直接指定したstateが常に最終的な書き込みとして
        // 勝つようにする(2ページ揃った通常のケースでは、planned側のanchorPinと
        // anchorPinStatesが同じ値を書くため、どちらが勝っても結果は変わらない)。
        var merged = planned
        for (pinnedPageKey, pinnedState) in anchorPinStates(pageAnchor, explicitState: state) {
            merged[pinnedPageKey] = pinnedState
        }
        layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: book.pages.map(\.sortKey), recording: recording)
        layoutStore.setPageLayoutStates(for: book, merged, recording: recording)
        // 除外状態が変わった可能性があるため、effectiveReadingIndex(ブックマークの突き合わせに
        // 使う空間)を振り直す。並び順自体(rowsの順序)は変わらない。
        refreshEffectiveIndices()
        postLayoutFocusChange(pageKey: pageKey)
    }

    /// 4.2節の「レイアウト」ドロップダウンで「レイアウトなし」に戻した場合。伝播範囲の選択は
    /// 行わない(このページ自体を未設定に戻すだけの操作のため。ViewerViewModel.clearPageLayoutと
    /// 同じ考え方)。
    func clearPageLayout(pageKey: String) {
        guard let book else { return }
        let overridesByKey = currentOverridesByKey()
        let wasExcluded = overridesByKey[pageKey] == .excluded
        layoutStore.setPageLayoutState(for: book, pageKey: pageKey, state: nil, recording: recording)
        // 「レイアウトなし」に戻す操作も、除外からの解除に当たる場合はsetPageLayoutと同じく
        // ファイル名基準の位置へ補正する(repositionExcludedPageByFilename参照)。
        if wasExcluded {
            repositionExcludedPageByFilename(pageKey: pageKey, overridesByKey: overridesByKey)
        }
        refreshEffectiveIndices()
        postLayoutFocusChange(pageKey: pageKey)
    }

    /// 除外(非表示)から除外以外の状態に変更されたページを、ファイル名基準の自然順で想定される
    /// 位置へ挿入し直す(ユーザー要望: 「除外からそれ以外の状態に設定変更した場合、ページの
    /// 並び順はファイル名から想定される位置に自動で移動してください」)。
    ///
    /// 除外中はrows(=pageOrderOverride)内の位置がそのまま保持される(除外の設定・解除自体は
    /// 並び順を変更しないため)。そのため、並べ替え済みの本で一部ページを除外→解除すると、
    /// 除外前にたまたま置かれていた無関係な位置に取り残されてしまう(4.3節の編集ウインドウでは
    /// 除外ページを常に一覧末尾にファイル名順で表示している(Round5)ため、解除した瞬間に
    /// 無関係な位置へワープして見えるのを防ぐ狙いもある)。
    ///
    /// book.pages(BookLoaderが返す自然順=ファイル名/アーカイブ内パス順)上で、対象ページの
    /// 直前にあたり、かつ現在除外されていない(=表示上visibleな)ページを探し、現在のrows
    /// (カスタム並び替え後の順序でもよい)上でのそのページの直後に挿入する。該当する直前の
    /// ページが見つからない場合(自然順で最初のページ、またはそれより前が全て除外中)は、
    /// rowsの先頭に挿入する。
    ///
    /// - overridesByKey: 呼び出し元がこのページ自身の状態変更より前に取得したスナップショット
    ///   (他ページの除外状態の判定に使う。このページ自身の除外状態はここでは参照しない)。
    private func repositionExcludedPageByFilename(pageKey: String, overridesByKey: [String: PageLayoutState]) {
        guard let book else { return }
        let naturalOrderKeys = book.pages.map(\.sortKey)
        guard let naturalIndex = naturalOrderKeys.firstIndex(of: pageKey) else { return }

        var predecessorKey: String?
        var cursor = naturalIndex - 1
        while cursor >= 0 {
            let candidate = naturalOrderKeys[cursor]
            if overridesByKey[candidate] != .excluded {
                predecessorKey = candidate
                break
            }
            cursor -= 1
        }

        guard let targetIndex = rows.firstIndex(where: { $0.pageKey == pageKey }) else { return }
        var reordered = rows
        let targetRow = reordered.remove(at: targetIndex)
        if let predecessorKey, let predecessorIndex = reordered.firstIndex(where: { $0.pageKey == predecessorKey }) {
            reordered.insert(targetRow, at: predecessorIndex + 1)
        } else {
            reordered.insert(targetRow, at: 0)
        }
        rows = reordered
        layoutStore.setPageOrderOverride(for: book, rows.map(\.pageKey), recording: recording)
    }

    /// この本のレイアウト設定を、この編集ウインドウから直接操作したページ(pageKey)込みで
    /// 変更したことを、この本を今開いているウインドウ/タブ(ビューア)へ伝える。
    /// layoutStore.setPageLayoutState/setPageOrderOverride自体が既にbookIDのみの通知
    /// (.layoutDataDidChange)を投げているが、userInfoに"focusPageKey"を追加したこの通知を
    /// 別途投げることで、ViewerViewModel.layoutDataChangeObserverが「どのページを更新後の
    /// 表示に含めるべきか」を判定できるようにする(ユーザー要望: 「更新後のビューア画面は、
    /// 直接操作されたページを表示に含める」。ViewerViewModel.postLayoutFocusChangeと対になる)。
    private func postLayoutFocusChange(pageKey: String) {
        guard let book else { return }
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: nil, userInfo: ["bookID": book.id, "focusPageKey": pageKey]
        )
    }

    /// ページごとの画像の向き(PageRotationOverride。2026-11-23)。サムネイルをビューアで見たとおりの向きにする。
    private var shownRotations: [String: Int] = [:]

    private func loadedRotations() -> [String: Int] {
        shownRotations = layoutStore.pageRotations(forBookID: bookID)
        return shownRotations
    }

    /// 向きの記録が変わっていたら PageLoader へ渡し、サムネイルを読み直させる(行のタスクは pageLoaderGeneration を見る)。
    private func refreshRotations() {
        let rotations = layoutStore.pageRotations(forBookID: bookID)
        guard rotations != shownRotations, let pageLoader else { return }
        shownRotations = rotations
        Task { [weak self] in
            await pageLoader.setRotationOverrides(rotations)
            self?.pageLoaderGeneration &+= 1
        }
    }

    /// レイアウト変更の書き込みがすべて完了した後に1回だけ呼ぶ。pageLayoutStates
    /// (Picker表示用の公開スナップショット)とrows[].effectiveReadingIndexの両方を、
    /// この時点のSwiftDataの状態から同時に更新する。
    ///
    /// **保存されているページ順が行の順と違えば、行を組み直す**(2026-10-04、監査 BE-4)。以前は除外の番号だけを振り直していたので、
    /// 他所(「レイアウトをすべて削除」・保存データの読み込みの上書き・ビューアが古い本で並びを固定する)でページ順が変わっても行の順が
    /// 古いまま残り、その状態で上へ/下へを押すと、消したはずの並びが新しいページ順として保存された。
    /// 最後にブックマークの番号を今の並びへ振り直す(`renumberBookmarks`。監査 BE-1)。
    private func refreshEffectiveIndices() {
        refreshRotations()
        if !pageDescriptors.isEmpty, storedOrderKeys(for: pageDescriptors) != rows.map(\.pageKey) {
            rebuildRows(from: pageDescriptors)
            return
        }
        let overridesByKey = currentOverridesByKey()
        pageLayoutStates = overridesByKey
        rows = recomputeEffectiveIndices(for: rows, overridesByKey: overridesByKey)
        renumberBookmarks()
    }

    // MARK: - ブックマークの番号(2026-10-04、監査 BE-1・V-4)

    /// この本のブックマークの番号(`Bookmark.pageIndex`)を、今の読書順(除外ページを除いた行の順)へ振り直す。
    ///
    /// ブックマークの真の識別子は鍵(`Bookmark.pageKey`)で、番号は「今の並びでの位置」の写し。番号を振り直すのは以前は
    /// ビューアが本を開いたとき・レイアウトを読み直したとき(`ViewerViewModel.reloadBookmarks`)だけで、どのビューアでも開いていない本を
    /// この画面で除外・並べ替え・初期化すると番号が古いまま残り、一括リネームの連番・「先頭ページを表紙に」の判定・ビューアの「次の
    /// ブックマーク」が別のページを見た。計算はビューアと同じ `BookmarkStore.resolveKeys`(鍵の無い古い行は従来順で鍵を埋める)。
    ///
    /// **本体を読み込めてから**(`book` がある間)だけ行う。キャッシュから組んだ行は本体と食い違いうるので、鍵の無い行へ古い並びの鍵を
    /// 焼き込まない(鍵を焼き込んだら元へ戻せない ―― EffectivePageOrder.legacyOrderedPageKeys のコメント)。
    private func renumberBookmarks() {
        guard let book else { return }
        let currentOrderedKeys = rows.filter { $0.effectiveReadingIndex != nil }.map(\.pageKey)
        let bookmarkStore = bookmarkStore
        let layoutStore = layoutStore
        let bookID = bookID
        bookmarkStore.renumberBookmarks(forBookID: bookID, currentOrderedKeys: currentOrderedKeys) {
            let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
            let excludedKeys = Set(layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey))
            return EffectivePageOrder.legacyOrderedPageKeys(
                for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
            )
        }
    }

    /// 右ペインの行とブックマークの突き合わせ(行の鍵 → ブックマーク)。**鍵で結ぶ**(`Bookmark.pageKey` ↔ `Row.pageKey`)。
    ///
    /// 以前は行の読書順の番号(`effectiveReadingIndex`)と `Bookmark.pageIndex` で結んでいたので、除外・並べ替え・初期化で番号が
    /// 詰まると、ブックマークが別のページの行に出て、本当のページの行の ＋ は同じページに 2 件目を作り、出ている行の ＋ は番号の
    /// 重複で黙って何もしなかった(2026-10-04、監査 BE-1)。鍵を持たない古い行(1.36 以前。本体を読み込めば `renumberBookmarks` が
    /// 鍵を埋める)だけは番号で読める行に結ぶ。同じページに複数あれば、渡した並び(画面の並べ方)の先のもの。
    static func bookmarksByRowKey(_ bookmarks: [BookmarkRow], rows: [Row]) -> [String: BookmarkRow] {
        var result: [String: BookmarkRow] = [:]
        let rowKeys = Set(rows.map(\.pageKey))
        for bookmark in bookmarks {
            guard let key = bookmark.pageKey, rowKeys.contains(key), result[key] == nil else { continue }
            result[key] = bookmark
        }
        let keyless = bookmarks.filter { $0.pageKey == nil }
        guard !keyless.isEmpty else { return result }
        var rowKeyByReadingIndex: [Int: String] = [:]
        for row in rows {
            if let index = row.effectiveReadingIndex { rowKeyByReadingIndex[index] = row.pageKey }
        }
        for bookmark in keyless {
            guard let key = rowKeyByReadingIndex[bookmark.pageIndex], result[key] == nil else { continue }
            result[key] = bookmark
        }
        return result
    }

    // MARK: - 本全体の設定(4.2節上部の読み方向ドロップダウン)

    /// 読み方向の上書き(未設定ならnil、環境設定の既定値/BookReadingStateに従う)。
    /// bookをこのクラスの外に公開せず、LayoutStore呼び出しをここに閉じ込めるためのラッパー。
    func setReadingDirectionOverride(_ direction: ReadingDirection?) {
        guard let book else { return }
        layoutStore.setReadingDirectionOverride(for: book, direction, recording: recording)
    }
}
