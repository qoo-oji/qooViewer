import SwiftUI
import SwiftData
import AppKit
import Combine
import StackNestViewerKit

/// アプリ構造体自体を明示的に@MainActorにしておく。SwiftUIのAppプロトコル自体、bodyなどの
/// 要求はもともと@MainActorだが、ストアを保存データ付きで組み立てるための独自init()を
/// 追加した際、他の@StateObjectプロパティ(recentFilesなど)の宣言時デフォルト値の評価まわりで
/// 分離状態があいまいになり、「main actor-isolated instance method 'reload()' in a synchronous
/// nonisolated context」のようなビルドエラーが連鎖する事象があったため、型そのものに明示しておく。
@MainActor
@main
struct QooViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// アプリ全体で共有するストア一式。**この型自体は何もpublishしない**(AppStoresの型
    /// コメント参照)ため、@StateObjectとして持っていても、各ストアの@Publishedの発火で
    /// このAppのbodyが再評価されることはない。以前は各ストアを1つずつ@StateObjectとして
    /// 持っていたが、それだと**どれか1つの発火のたびにbody全体(全Scene+.commands)が
    /// 再評価され、開いている最中のメニューバーのメニューまで作り直されて描画が崩れていた**
    /// (メニュー描画崩れの根本原因。詳細はAppStoresとMenuBarMenuGateの型コメント参照)。
    /// **共有ストアを増やすときは@StateObjectをここへ足さず、AppStoresへ足すこと。**
    @StateObject private var stores: AppStores
    /// ストアのどれかが変わったことを、メニューバーが安全なタイミングでだけこのbodyへ
    /// 伝える中継役(MenuBarMenuRefresherの型コメント参照)。このAppが観測する唯一の
    /// オブジェクト。bodyがrevisionを読む必要は無い ―― @StateObjectはbodyが値を読んで
    /// いなくてもobjectWillChangeで再評価をかけるため、保持しているだけで機能する。
    @StateObject private var menuBarRefresher: MenuBarMenuRefresher

    // 以下は、各ストアを個別の@StateObjectとして持っていた頃からのbody内の参照
    // (`preferences.…`など)をそのまま生かすための読み替え。実体はすべてstoresの中にある。
    private var preferences: AppPreferences { stores.preferences }
    private var keyBindingStore: KeyBindingStore { stores.keyBindingStore }
    private var folderAccess: FolderAccessStore { stores.folderAccess }
    private var favoriteLocations: FavoriteLocationStore { stores.favoriteLocations }
    private var smartLibraryStore: SmartLibraryStore { stores.smartLibraryStore }
    private var smartLibraryCatalog: SmartLibraryCatalog { stores.smartLibraryCatalog }
    private var fileBrowserThumbnails: FileBrowserThumbnailProvider { stores.fileBrowserThumbnails }
    private var resourceSampler: ProcessResourceSampler { stores.resourceSampler }
    private var bookmarkStore: BookmarkStore { stores.bookmarkStore }
    private var layoutStore: LayoutStore { stores.layoutStore }
    private var metadataStore: BookMetadataStore { stores.metadataStore }
    private var metadataRulesStore: MetadataRulesStore { stores.metadataRulesStore }
    private var secretFolderStore: SecretFolderStore { stores.secretFolderStore }
    private var collectionStore: CollectionStore { stores.collectionStore }
    private var collectionCoverExtractor: CollectionCoverExtractor { stores.collectionCoverExtractor }
    private var collectionAutoFolderScanner: CollectionAutoFolderScanner {
        stores.collectionAutoFolderScanner
    }
    private var launchCoordinator: LaunchCoordinator { stores.launchCoordinator }
    private var autoRenameStore: AutoRenameStore { stores.autoRenameStore }
    private var autoRenameService: AutoRenameService { stores.autoRenameService }
    private var autoRenameLog: AutoRenameActivityLog { stores.autoRenameLog }
    /// メニューバー(アプリ全体で1つ)から、今アクティブな(キーウインドウの)AppStateを
    /// 参照するための仕組み。詳細はAppState.swiftのFocusedValues拡張のコメント参照。
    /// 受け取るのは AppState を弱く持つ箱(メニューの閉包はこの構造体ごと捕まえるので、AppState を直に持つと、閉じたウインドウの
    /// AppState をメニューが組み直されるまで掴む。AppState.swift の FocusedValues のコメント)。
    @FocusedValue(\.qooViewerAppStateReference) private var focusedAppStateReference
    private var focusedAppState: AppState? { focusedAppStateReference?.appState }
    /// メニューバーのチェックマーク表示専用の値型。AppStateというクラス参照だけを
    /// FocusedValueとして公開していたときはチェックマークが更新されなかったため、
    /// 値型(Equatable)として別途公開したものをこちらで読む(書き込みはfocusedAppState経由の
    /// まま)。詳細はAppState.swiftのMenuCheckmarkStateのコメント参照。
    @FocusedValue(\.qooViewerMenuCheckmarkState) private var menuCheckmarkState
    /// 「新しいウインドウで開く」「新しいタブで開く」で、指定したURLを持つ新しいウインドウを
    /// SwiftUIに作らせるための仕組み(下の"book" WindowGroup参照)。
    @Environment(\.openWindow) private var openWindow
    /// メニューの型へ渡す値(MenuBarContext の型コメント)。
    private var menuBarContext: MenuBarContext {
        MenuBarContext(
            stores: stores, revision: menuBarRefresher.revision, focusedReference: focusedAppStateReference,
            state: menuCheckmarkState, openWindow: openWindow)
    }
    /// "main" WindowGroupの.handlesExternalEventsを起動後に空集合へ切り替えるためのフラグ
    /// (そこのコメント参照)。mainウインドウが最初に表示された時点でtrueになる。
    @State private var suppressesExternalEventWindows = false

    /// ヘルプメニューの「qooViewer ヘルプ」が開く使い方マニュアル(公開リポジトリの MANUAL.md)。
    static let manualURL = URL(string: "https://github.com/qoo-oji/qooViewer/blob/main/MANUAL.md")!

    /// 起動時にmainウインドウを開く大きさ。**前回終了時のフレームの大きさ**で、無ければ
    /// 900x640(この機能を入れる前の固定値)。位置は`defaultMainWindowPosition`。
    ///
    /// ■ なぜ.defaultSizeにも渡すのか(ユーザー報告 2026-09-09)
    /// 位置・サイズの復元は`ContentView.restoreMainWindowFrameIfNeeded`が行うが、あれが
    /// 走るのはウインドウが**表示された後**なので、既定の900x640で一度出てから前回の大きさへ
    /// 広がる様子が見えていた。しかもSwiftUIの中身は900pt幅で一度組まれてから広い幅で組み直され、
    /// ウェルカム画面の一覧の列数が変わるので**中身のレイアウトまでガクッと入れ替わる**
    /// (1930x1409で終了していれば、6列で組んでから14列へ組み直すことになる)。
    /// 最初からその大きさで開けば、どちらも起きない(位置は`defaultMainWindowPosition`)。
    ///
    /// **起動時に1度だけ読む。** `.defaultSize`はSceneの宣言で、bodyの評価ごとに変わる値を
    /// 渡すものではない(この値はウインドウを動かすたびに保存されるので、読み続けると
    /// 「タブバーの＋で足したタブの大きさが直前の操作で変わる」ことになる)。
    ///
    /// これを渡すのは"main"だけ。「新しいウインドウで開く」("normal"/"private")は、
    /// 主ウインドウの大きさとは関係なく開く既定のまま(900x640)にしてある。
    private static let defaultMainWindowSize: CGSize =
        savedMainWindowFrame?.size ?? CGSize(width: 900, height: 640)

    /// 起動時にmainウインドウを開く位置。前回終了時のフレームの原点を、`.defaultPosition`が
    /// 受け取る`UnitPoint`へ翻訳したもの。分からなければ中央(SwiftUIの既定と同じ)。
    ///
    /// ■ 翻訳の式(実測で確かめたもの 2026-09-09)
    /// `.defaultPosition`を付けずに開いたウインドウの原点は、実測で
    /// `visibleFrame.minX + (visibleFrame.width - ウインドウの幅) × 0.5` にぴったり一致した
    /// (画面 {{90, 0}, {2470, 1409}}・幅1930のウインドウが x=360)。つまり
    /// **原点 = 画面の余白 × UnitPoint**。これを逆に解いて、前回の原点になるUnitPointを求める。
    /// yはUnitPointが上向き・AppKitの画面座標が下向きなので反転する。
    ///
    /// ■ なぜ位置まで合わせるのか
    /// 大きさだけ合わせても、中央に出てから前回の位置へ**横に滑る**のが見える(実測で272pt)。
    /// 復元そのものは`ContentView.restoreMainWindowFrameIfNeeded`が引き続き行うので、
    /// ここの見積もりが外れても最終的な位置は変わらない ―― 外れたぶんだけ滑るのが見える、
    /// という今までの挙動に戻るだけ。
    ///
    /// 前回のフレームが今の主画面に掛かっていないとき(別のディスプレイで終了した・その
    /// ディスプレイが今は無い)は中央のまま。`.defaultPosition`が基準にするのは主画面なので、
    /// 別の画面を基準に計算しても合わせようがない。
    private static let defaultMainWindowPosition: UnitPoint = {
        guard let frame = savedMainWindowFrame, let screen = NSScreen.main else { return .center }
        let visible = screen.visibleFrame
        guard visible.intersects(frame) else { return .center }
        let slackX = visible.width - frame.width
        let slackY = visible.height - frame.height
        // 余白が無い(画面いっぱい)方向は、どのUnitPointでも同じ位置になるので0.5のままでよい。
        let x = slackX > 0 ? (frame.minX - visible.minX) / slackX : 0.5
        let y = slackY > 0 ? 1 - (frame.minY - visible.minY) / slackY : 0.5
        return UnitPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }()

    /// 前回終了時のmainウインドウのフレーム(無ければnil)。
    /// キー文字列はContentView.mainWindowFrameDefaultsKeyと同じもの(そちらのコメント参照)。
    private static let savedMainWindowFrame: CGRect? = {
        guard let saved = (SavedSettings.app.value(forKey: "qooViewer.mainWindowFrame") as String?)
        else { return nil }
        let rect = NSRectFromString(saved)
        guard rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }()

    /// ブックマーク・読書履歴(BookReadingState)・ページレイアウト設定・
    /// 書誌メタデータ(BookMetadata)・コレクション(BookLibrary/BookCollection/CollectionItem)
    /// のスキーマ。
    /// BookLayoutSettings/PageLayoutOverrideは、フォルダ・zip/cbz・rar/cbr・7z/cb7・PDFに対して
    /// EPUBのpackage document相当のレイアウト情報をqooViewer自身が保持するための新規モデル
    /// (設計コンセプト2章参照)。追加のみのライトウェイトマイグレーションのため、
    /// 既存ユーザーのストアにも問題なく追加される。
    /// privateではないのは、単体テスト(qooViewerTests)がこのスキーマから**メモリ内の**
    /// ModelContainerを作るため。テストがモデル型の一覧を自前で書き写すと、ここへモデルを
    /// 足したときにテスト側だけ古いスキーマのまま静かにずれるため、同じ値を使わせる。
    static let modelSchema = Schema(modelTypes)

    /// スキーマを作るモデル型の一覧。**ここへモデルを足したり、モデルの属性を変えたりしたら、
    /// StoreSchemaGuard.generationsへ世代を1行足すこと**(忘れるとStoreSchemaGuardTestsが落ちる。
    /// 古いアプリが新しいストアを開いて列を消す事故を止めるための記録。あちらの型コメント参照)。
    static let modelTypes: [any PersistentModel.Type] = [
        // FavoriteFolder / FavoriteBook(お気に入り)は 2026-10-24 に削除した(StoreSchemaGuard の世代 5。
        // 既存のストアからは SwiftData の軽量マイグレーションが表ごと落とす)。
        BookReadingState.self, Bookmark.self,
        // PageRotationOverride(ページごとの画像の向き)は 2026-11-23 に足した(StoreSchemaGuard の世代 6)。
        BookLayoutSettings.self, PageLayoutOverride.self, PageRotationOverride.self, BookMetadata.self,
        BookLibrary.self, BookCollection.self, CollectionItem.self,
        // ItemRecord(項目ごとの居場所の手がかりの記録。窓口 C)は 2026-12-13 に足した(StoreSchemaGuard の世代 8)。
        ItemRecord.self,
        // RecentBook・CoverRedoBook・CorpusBook(本ごとの 3 つの一覧 ―― 履歴・ライブラリ機能が OFF の間に表紙の指定が変わった本・
        // メタデータ生成の母体の記録)は 2026-12-16 に足した(StoreSchemaGuard の世代 10。DB 段 11)。
        RecentBook.self, CoverRedoBook.self, CorpusBook.self,
    ]

    /// スキーマの移行に失敗した場合に、ストアファイルを削除して作り直せるよう、URLを
    /// 参照できる明示的なModelConfigurationを介して構築する(`ModelContainer(for:)`の
    /// 簡易版だと、失敗時に削除すべきファイルのURLを得る手段が無い)。
    /// ResetDataSettingsView(環境設定「リセット」タブ)からもストアの実ファイルを直接削除できる
    /// よう、privateではなく通常のアクセスレベルにしてある(詳細はRecordStoreFiles.deleteStoreFilesのコメント参照)。
    static let modelConfiguration = ModelConfiguration(schema: modelSchema)

    /// SwiftDataのモデルコンテナ。`.modelContainer(for:)`という簡易版ではなく明示的な
    /// インスタンスとして1つだけ持っておくことで、「新しいウインドウで開く」「新しいタブで開く」で
    /// AppKitから直接組み立てる追加ウインドウにも、メインウインドウと同じコンテナ(同じ保存先)を
    /// 渡せるようにしている。
    /// static: ストアの初期化(下のinit()参照)で、StateObject(wrappedValue:)へ渡す
    /// escaping autoclosureの中からこの値を参照する必要がある。インスタンスプロパティ(let)の
    /// ままだと、構造体(QooViewerApp)がまだ初期化を終えていない段階でselfをエスケープする
    /// クロージャに捕まえてしまうことになり、「Escaping autoclosure captures mutating 'self'
    /// parameter」というビルドエラーになった。staticにすることでselfを介さずに参照できるため、
    /// この問題を避けられる(値そのものはアプリ全体で1つだけ、という意図は変わらない)。
    ///
    /// 過去に一度、お気に入り(FavoriteBook/FavoriteFolder。2026-10-24 に削除)へ非Optionalな属性(updatedAt)を追加した際、
    /// 既存ユーザーの端末で「Validation error missing attribute values on mandatory destination
    /// attribute」という移行エラーが発生し、fatalErrorで即座にアプリが起動できなくなったことが
    /// あった(そのときはinit時の`= Date()`というデフォルト値追加で解決したが、根本的には
    /// 「移行に失敗したら二度と起動できない」という設計上の弱点が残っていた)。
    ///
    /// 今後同様に移行エラーが起きた場合に備え、ここで一度だけ失敗をキャッチし、ユーザーに
    /// 確認した上でストアファイルを削除・再作成することで、アプリが起動できなくなる事態を防ぐ。
    /// この時点ではSwiftUIのウインドウはまだ何も表示されていないため、通常のSwiftUIの
    /// `.alert`ではなく、AppKitのNSAlertを同期的(モーダル)に表示する。
    /// (環境設定の「リセット」タブ(ResetDataSettingsView)は、この状況を待たずにユーザーが
    /// 自分の意思で同じことを手動で行うための機能で、こちらは正常に起動できている場合のみ
    /// 使える。両方を用意することで、「起動できる場合」「起動できない場合」のどちらでも
    /// リセットできるようにしている)
    // privateでないのは、Dependencies.live()がこの容れ物を行の窓口へ渡すため。
    static let modelContainer: ModelContainer = {
        // 環境設定「リセット」で予約された削除が、終了前に落ちるなどして残っていれば
        // ここで行う(scheduleStoreReset参照)。併せて、本体の無い`-wal`/`-shm`だけが
        // 残っている状態も片付ける(本体を消した直後の書き込みでSQLiteが作り直したもの。
        // 本体と対応しないWALはSQLiteが無視するが、無用なファイルを残さない)。
        performPendingStoreResetIfNeeded()
        // ストアを開く前の手順は、メインで同期に触ってよい例外(FileSystem の型コメント「例外」)。
        FileSystem.onCurrentThread { RecordStoreFiles.removeOrphanedAuxiliaryStoreFiles(at: modelConfiguration.url, using: $0) }
        // **開く前に**、このストアが新しいqooViewerのものではないかを確かめる
        // (StoreSchemaGuardの型コメント。古いアプリで開くと、SwiftDataが黙って列を消す)。
        confirmOpeningNewerStoreIfNeeded(at: modelConfiguration.url)
        do {
            let container = try ModelContainer(for: modelSchema, configurations: [modelConfiguration])
            StoreSchemaGuard.recordOpened(in: .app)
            return container
        } catch {
            NSLog("qooViewer: ModelContainer creation failed, will ask the user whether to reset the store: \(error)")

            // 空きが無い・保存データのフォルダへ書けないなら、消しても開けない(2026-10-25 のハング・クラッシュの監査 A4-4)。
            // 以前はどんな失敗でも「削除して続行」を勧め、消した後の作り直しもやはり失敗して落ち、保存データは無駄に失われていた。
            // その場合は消さずに理由を伝えて終わる。
            // 開けなかったときの確かめと削除も、ストアを開く所の例外(FileSystem の型コメント「例外」。出すダイアログを決める)。
            if FileSystem.onCurrentThread({ RecordStoreFiles.storeFolderCannotBeWritten(storeURL: modelConfiguration.url, access: $0) }) {
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = String(localized: "Your saved data can’t be opened.", language: AppLanguage.currentLocale)
                alert.informativeText = String(
                    localized: "There isn’t enough free space, or qooViewer can’t write to the folder that holds its saved data.",
                    language: AppLanguage.currentLocale
                )
                alert.addButton(withTitle: String(localized: "Quit", language: AppLanguage.currentLocale))
                alert.runModal()
                exit(1)
            }

            let alert = NSAlert()
            alert.alertStyle = .critical
            // 文は短く(ダイアログの作法 ―― docs/09。2026-10-24 に 197 字から縮めた)。何が起きるかだけを書く。
            alert.messageText = String(localized: "Your saved data can’t be opened.", language: AppLanguage.currentLocale)
            alert.informativeText = String(
                localized: "It may not work with this version of qooViewer. If you continue, all of your saved data is deleted.",
                language: AppLanguage.currentLocale
            )
            // 取り返しのつかない操作の作法(docs/09「ダイアログとシートの作法」): 右に赤い「削除して続行」、**既定のボタンは無い**
            // (2026-09-26 に Return 1 回で保存データが消えないよう既定を「削除せずに終了」へ移し、2026-10-24 に Finder の「すぐに削除」と
            // 同じく既定なしへ揃えた)。左の「削除せずに終了」は Esc。
            let deleteButton = alert.addButton(withTitle: String(localized: "Delete and Continue", language: AppLanguage.currentLocale))
            deleteButton.hasDestructiveAction = true
            deleteButton.keyEquivalent = ""
            let quitButton = alert.addButton(withTitle: String(localized: "Quit Without Deleting", language: AppLanguage.currentLocale))
            quitButton.keyEquivalent = "\u{1b}"
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else {
                // この時点ではSwiftUIのRunLoop/NSApplicationのイベントループがまだ本格的に
                // 始まっていないため、NSApplication.terminate(_:)に頼らずexit(0)で確実に
                // その場でプロセスを終了させる。
                exit(0)
            }

            FileSystem.onCurrentThread { RecordStoreFiles.deleteStoreFiles(at: modelConfiguration.url, using: $0) }
            do {
                let container = try ModelContainer(for: modelSchema, configurations: [modelConfiguration])
                StoreSchemaGuard.recordOpened(in: .app)
                return container
            } catch {
                let failureAlert = NSAlert()
                failureAlert.alertStyle = .critical
                failureAlert.messageText = String(localized: "qooViewer couldn’t start.", language: AppLanguage.currentLocale)
                failureAlert.informativeText = String(
                    localized: "It couldn’t start even after deleting the saved data.", language: AppLanguage.currentLocale
                )
                failureAlert.addButton(withTitle: String(localized: "OK", language: AppLanguage.currentLocale))
                failureAlert.runModal()
                // 理由は伝えたので、クラッシュとしてではなく終わる(以前は fatalError で、起動のたびにクラッシュの報告が出た)。
                NSLog("qooViewer: Failed to create ModelContainer even after resetting the store: \(error)")
                exit(1)
            }
        }
    }()

    /// キーウインドウでテキストを編集中か(編集メニューの「取り消す」をその欄へ流す。改善要望7 段階4)。
    static var isEditingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true
    }

    /// 新しいqooViewerが使ったストアを、このバージョンで開こうとしていたら止めて尋ねる
    /// (StoreSchemaGuardの型コメント)。
    ///
    /// 既定は**開かずに終了**。「それでも開く」を選んだときだけ先へ進む ―― そのとき消えるのは
    /// 新しいバージョンにしか無い情報で、利用者が承知の上なら止める理由は無い(例えば、新しい
    /// バージョンを捨てて古いバージョンへ戻すと決めた場合)。
    ///
    /// ウインドウはまだ1枚も出ていないので、上のストアを開けなかったときと同じくNSAlertを
    /// 同期で出し、終了はexit(0)で行う。
    private static func confirmOpeningNewerStoreIfNeeded(at url: URL) {
        let verdict = StoreSchemaGuard.verdict(
            // ストアのファイルを読む(メインで同期に触ってよい例外 ―― ストアを開く前の手順。FileSystem の型コメント「例外」)。
            storeHashes: FileSystem.onCurrentThread { StoreSchemaGuard.storeHashes(at: url, using: $0) },
            currentHashes: StoreSchemaGuard.currentHashes(for: modelTypes),
            recordedGeneration: StoreSchemaGuard.recordedGeneration(in: .app)
        )
        guard verdict == .newerStore else { return }
        NSLog("qooViewer: the store was written by a newer version; asking before opening it")

        let locale = AppLanguage.currentLocale
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Your saved data was used by a newer qooViewer.", language: locale)
        alert.informativeText = String(
            localized: "If you open it with this version, data only the newer version uses is deleted.", language: locale
        )
        // 取り返しのつかない操作の作法: 右に赤い「それでも開く」(既定なし)、左の「終了」が Esc(docs/09)。
        let openButton = alert.addButton(withTitle: String(localized: "Open Anyway", language: locale))
        openButton.hasDestructiveAction = true
        openButton.keyEquivalent = ""
        let quitButton = alert.addButton(withTitle: String(localized: "Quit", language: locale))
        quitButton.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { exit(0) }
    }

    /// 環境設定「リセット」(ResetDataSettingsView)が「すべて削除」を予約するためのUserDefaultsキー。
    ///
    /// ストアの実ファイルは**アプリを開いたままでは消さない**。ModelContainerが開いている間に
    /// 本体を消すと、その後の書き込み(他のウインドウの読書位置の保存など)がSQLiteに`-wal`を
    /// 作り直させ、本体の無いWALだけが残るといった中途半端な状態を作りうる(監査で指摘)。
    /// ここでは予約だけを残し、実際の削除は終了時(AppDelegate.applicationWillTerminate)と、
    /// 念のため次回起動時(modelContainerを作る前)の2箇所で行う ―― どちらも接続が無い時点。
    static let pendingStoreResetDefaultsKey = "qooViewer.pendingStoreReset"
    /// 上に加えて「このアプリが保存したすべて」(キャッシュ・環境設定を含む)を消す予約。
    ///
    /// 「すべてのデータを削除」は、ストア(ブックマーク・レイアウト・読書位置・
    /// メタデータ)だけでなく、2つのディスクキャッシュとUserDefaults(環境設定・キー/マウスの
    /// 割り当て・履歴・ウインドウの位置など)も対象にする(ユーザーの指示。以前はストアと
    /// キャッシュと履歴だけで、環境設定が残る中途半端な範囲だった)。**フォルダのアクセス権だけは
    /// 残す**(FolderAccessStore.defaultsKey。ユーザーの指示)。
    ///
    /// UserDefaultsもストアと同じく**終了時**に消す。開いたまま消すと、ウインドウを閉じるときの
    /// フレームの保存やAppPreferencesのdidSetが、消した直後に書き戻してしまうため。
    static let pendingFullResetDefaultsKey = "qooViewer.pendingFullReset"

    /// 「すべてのデータを削除」を予約する(ResetDataSettingsView.performReset参照)。
    static func scheduleFullReset() {
        SavedSettings.app.set(true, forKey: pendingStoreResetDefaultsKey)
        SavedSettings.app.set(true, forKey: pendingFullResetDefaultsKey)
    }

    /// 全削除で消す、qooMeta の設定(読み方の規則・除外フォルダ・以前の下書き)とスマートライブラリの一覧のフォルダ
    /// (2026-09-22 の監査。画面は「フォルダのアクセス権を除き、保存したすべてのデータを削除」と約束しているのに、以前は残っていた ――
    /// スマートライブラリの一覧は全冊のパス・書誌・読書の進みを持つ)。
    /// メタデータ生成の母体の記録(`MetadataCorpusStore`。コレクションとスマートライブラリの全冊のパス)も同じく消す
    /// (2026-09-23 の 3 回目の監査の中 11。以前は残っていた)。
    static var metadataAndSmartLibraryFolders: [DocumentFolder] {
        [DocumentFolder.metadataRules] + [DocumentFolder.smartLibrary, DocumentFolder.metadataCorpus].compactMap { $0 }
    }

    /// 予約があればストアの実ファイル(全削除の予約ならキャッシュとUserDefaultsも)を消し、
    /// 予約を取り下げる。接続が無い時点でだけ呼ぶこと(pendingStoreResetDefaultsKeyのコメント参照)。
    /// - Parameters:
    ///   - defaults: 予約を読む保存先。既定は実際のアプリのもの。
    ///   - storeURL: ストア本体のURL。nilなら実際のアプリのストア。
    ///   - folders: 全削除で消す置き場(ディスクキャッシュ・カバー画像・規則・一覧)。nilなら実際のアプリのもの
    ///     (`DocumentFolder.resetTargets`)。
    ///   - replaceBackups: 全削除で消す「置き換える」の退避の記録。nilなら実際のアプリのもの
    ///     (DocumentRef.replaceBackups。テスト中はプロセスごとの一時フォルダを指す)。
    ///
    ///   4つとも**テストのための口**で、既定はこれまでどおり実際のアプリのものを見る
    ///   (通常経路の差分ゼロ)。テストがこれを既定のまま呼ぶと、実物のストアとキャッシュと
    ///   環境設定を消してしまう。
    static func performPendingStoreResetIfNeeded(
        defaults: SavedSettings = .app, storeURL: URL? = nil,
        folders: [DocumentFolder]? = nil, replaceBackups: DocumentRef? = nil
    ) {
        guard let reset = PendingStoreReset(defaults: defaults, storeURL: storeURL, folders: folders, replaceBackups: replaceBackups)
        else { return }
        // 起動の組み立ての中で、ストアを開く前に順に行う(メインで同期に触ってよい例外 ―― FileSystem の型コメント「例外」)。
        FileSystem.onCurrentThread { access in reset.removeFiles(access) }
        reset.finish(defaults)
    }

    /// 終了の時の片付け: この起動が作った一時ファイル(`TemporaryFileStore` のセッションのフォルダ)と、予約した全削除のファイル。
    ///
    /// ファイルに触るのはメインの外(`FileSystem.submit`)で、メインはその終わりを上限付きで待つだけ(要求 Q41。2026-12-17 まではメインで
    /// 同期に消していた ―― 計画 docs/plans/fs-commonization-plan-2026-12-17.md の表 2 の 7)。終了の手続きは同期なので、Task ではなく
    /// 実行先の終わりを待つ(Task.detached へ逃がすと、終了のほうが先に進んで走らないことがある)。上限を過ぎたら全削除の予約を
    /// 取り下げずに終わる ―― 次の起動のストアを開く前にもう一度消す(`performPendingStoreResetIfNeeded`。消すのは同じ置き場なので、
    /// 2 度目は残りを消すだけ)。
    /// - Parameter limit: 待つ上限。置き場はどれもアプリのコンテナと一時フォルダ(この Mac のディスク)の中で、実測で 1 万ファイルずつ
    ///   1.2 秒(2026-12-17)。
    static func cleanUpAtTermination(
        defaults: SavedSettings = .app, storeURL: URL? = nil,
        folders: [DocumentFolder]? = nil, replaceBackups: DocumentRef? = nil,
        sessionDirectory: URL = TemporaryFileStore.sessionDirectory, limit: Duration = terminationCleanupLimit
    ) {
        let reset = PendingStoreReset(defaults: defaults, storeURL: storeURL, folders: folders, replaceBackups: replaceBackups)
        let done = DispatchSemaphore(value: 0)
        FileSystem.submit { access in
            access.removeTemporaryItemsOfThisLaunch(sessionDirectory)
            reset?.removeFiles(access)
            done.signal()
        }
        guard done.wait(timeout: .now() + limit.fileIOSeconds) == .success else {
            NSLog("qooViewer: the cleanup at termination did not finish within %.0f seconds", limit.fileIOSeconds)
            return
        }
        reset?.finish(defaults)
    }

    /// 終了の時の片付けを待つ上限(`cleanUpAtTermination`)。
    nonisolated static let terminationCleanupLimit: Duration = .seconds(10)

    /// 予約された削除 1 回ぶん。読むのはメイン(予約の保存先)、ファイルを消すのは取っ手の上、予約を取り下げるのはメイン。
    private struct PendingStoreReset: Sendable {
        let storeURL: URL
        /// 全削除の予約なら、消す置き場と「置き換える」の退避の記録。ストアだけの予約なら nil。
        let full: (folders: [DocumentFolder], replaceBackups: DocumentRef)?

        @MainActor
        init?(defaults: SavedSettings, storeURL: URL?, folders: [DocumentFolder]?, replaceBackups: DocumentRef?) {
            guard (defaults.value(forKey: QooViewerApp.pendingStoreResetDefaultsKey) as Bool? ?? false) else { return nil }
            self.storeURL = storeURL ?? QooViewerApp.modelConfiguration.url
            full = (defaults.value(forKey: QooViewerApp.pendingFullResetDefaultsKey) as Bool? ?? false)
                ? (folders ?? DocumentFolder.resetTargets, replaceBackups ?? .replaceBackups) : nil
        }

        nonisolated func removeFiles(_ access: borrowing FileAccess) {
            RecordStoreFiles.deleteStoreFiles(at: storeURL, using: access)
            guard let full else { return }
            // ディスクキャッシュ。ResetDataSettingsViewが予約時にも消しているが、その後の終了までに
            // 書かれたぶん(ページ寸法の書き戻しなど)を取りこぼさないよう、ここでもう一度消す。
            //
            // コレクション表紙の元画像と焼いた札の絵も入れる(ResetDataSettingsView.performResetと
            // 同じ範囲)。以前はこの経路にだけ入っておらず、終了前に落ちた場合の全削除では残っていた
            // (元画像は参照を失って隔離されるだけで、30日間ディスクに残る)。
            for folder in full.folders {
                folder.removeAll(using: access)
            }
            // 「置き換える」の退避の記録(ReplaceBackupJournal)も消す(2026-09-14、ユーザー判断)。記録が消えると、途中で落ちて
            // 隠しフォルダ(.qooViewer-replace-<UUID>/)に残った元の項目は次の起動で戻されず、知らされもしない。それでも
            // 「このアプリが保存したすべて」に含める。予約時(ResetDataSettingsView.performReset)には消さない ――
            // 終了までの間に走る置き換えが記録を必要とするため。AppStores.init でこれを済ませてから ReplaceBackupRecovery が走る。
            full.replaceBackups.folder.remove(full.replaceBackups.name, using: access)
        }

        /// 予約を取り下げる(ファイルを消し終えてから ―― 途中で終わったら次の起動でやり直せるように)。
        @MainActor
        func finish(_ defaults: SavedSettings) {
            defaults.remove(forKey: QooViewerApp.pendingStoreResetDefaultsKey)
            guard full != nil else { return }
            // 設定の保存先を丸ごと消す(環境設定・割り当て・履歴・ウインドウの位置・
            // 表示言語のAppleLanguages上書きなど)。フォルダのアクセス権だけは控えて書き戻す(SavedSettings.removeAll)。
            // 予約のキー自身もドメインごと消えるので、取り下げは要らない。
            defaults.removeAll(keeping: [FolderAccessStore.defaultsKey])
        }
    }

    /// 環境設定「表示言語」を実際のLocaleに変換したもの。「システムに従う」のときはnilを渡し、
    /// SwiftUIにシステムのロケールをそのまま使わせる。
    /// WindowGroup・Settings両方のScene(メニューバーのcommandsを含む)にこれを適用することで、
    /// アプリ内でシステム言語とは独立して表示言語を切り替えられるようにしている。
    private var currentLocale: Locale {
        preferences.displayLanguage.locale
    }

    /// ストアはmodelContainerから作った行の窓口を必要とするため、他のStateObjectと
    /// 違って宣言時のデフォルト値だけでは初期化できない。そのためこのinit()で明示的に組み立てる
    /// (modelContainer自身は宣言時のデフォルト値でそのまま初期化される。他の@StateObjectプロパティも
    /// 同様に、ここで触れていないものは宣言時のデフォルト値がそのまま使われる)。
    ///
    /// ModelContextはアプリ全体で1つで、保存データの行の窓口(`Records`)の実行者だけが持つ(2026-12-16 の段 8。
    /// それまではストアと`@Environment(\.modelContext)`が`QooViewerApp.modelContainer.mainContext`を共有していた)。
    /// ストアと画面は窓口の値の行だけを使う。下は、コンテキストを1つにした経緯。
    ///
    /// 以前はお気に入り(削除済み)/BookmarkStore/LayoutStoreそれぞれに`ModelContext(modelContainer)`で
    /// 専用の(互いに素の)ModelContextを個別に作っていた。この構成では、例えば「編集ウインドウ
    /// (BookmarkStore)で削除したBookmarkを、ビューア側(ViewerViewModel。環境経由のmainContext)の
    /// 一覧が持つ古い参照へ渡してもSwiftData的には削除できない(別コンテキストのオブジェクトの
    /// ため)」といった、コンテキストが分裂していること自体に起因する取り扱い分けが複数の箇所
    /// (ViewerView.toggleCurrentPageBookmark等)で必要になっていた。単一のmainContextに統一する
    /// ことで、同じ行を指すBookmark/BookLayoutSettings等はどこから取得しても同一の
    /// オブジェクトになり、この種の「別コンテキストのオブジェクトを渡すと静かに何も起きない」
    /// クラスの問題が構造的に起きなくなる。またBookOpening.open(request:)が本を開くたびに呼ぶ
    /// layoutStore/bookmarkStoreそれぞれのreconcileBookIDIfMoved(book:)も、
    /// 同じmainContextに対する変更として扱われるようになる。
    ///
    /// なお、一時期(このコメントの旧バージョン当時)「あるページのレイアウトをinsert()して
    /// save()した直後、他の経路から読み直すと消えて見える」という不具合(ユーザー報告)の原因では
    /// ないかと疑い、一度すべてのStoreをcontainerが持つ単一の共有mainContextへ統一したことが
    /// あったが、その時点では実際には無関係と判断して専用ModelContextに分ける構成へ戻した
    /// 経緯がある(真の原因はPageLayoutOverride.compositeKey/BookLayoutSettings.bookIDに
    /// 付けていた@Attribute(.unique)側にあった。詳細はPageLayoutOverride.swift/
    /// BookLayoutSettings.swiftのコメント参照)。今回はその調査の副産物としてではなく、上記の
    /// 「コンテキスト分裂に起因する取り扱い分けの解消」を目的として改めて単一ModelContextへ
    /// 統一している。真因だった@Attribute(.unique)は既に両モデルから外してあり、ModelContextを
    /// 統一したこと自体がその不具合クラスを再発させるわけではないが、将来的に一意制約
    /// (@Attribute(.unique))を再導入する場合は、同一ModelContextに短時間で連続してinsert()+save()
    /// するパターンを避けるよう注意すること(PageLayoutOverride.swiftのコメント参照。単一
    /// ModelContextへ統一した今の構成では、複数ストアの書き込みが同じコンテキストに集約される分、
    /// この条件に該当しうる操作の密度はむしろ従来より上がる)。
    @MainActor
    init() {
        // storesとmenuBarRefresherは同じインスタンスを共有する必要があるため、両方とも
        // ここで組み立てる。@StateObject(wrappedValue:)へ渡した値が実際に採用されるのは
        // 最初の1回だけだが、Appのinit自体が1回しか走らない前提はこの書き換えの前
        // (SwiftData系4ストアをここで生成していた頃)から同じ。
        let stores = AppStores()
        _stores = StateObject(wrappedValue: stores)
        _menuBarRefresher = StateObject(wrappedValue: MenuBarMenuRefresher(observing: stores))
        // 終了の前に保存を待つ窓口(applicationWillTerminate)。以前は主ウインドウの onAppear で渡していて、主ウインドウが出ないまま
        // 終わると待たなかった(2026-12-17 のレビュー)。ここで渡した値が AppKit の呼ぶ delegate に届くことは、テストのホストで
        // onAppear の代入を外して確かめた(SwiftUI の delegate の中の AppDelegate を見て records が入っていた)。
        appDelegate.records = stores.records
        // メニューバーの言語を起動時の値で決めておく(AppLanguage.menuBarLocale のコメント。監査 M-7)。
        _ = AppLanguage.menuBarLocale
        #if DEBUG
        // Debug ビルドだけの制御口(スクリプトから画面を操作せずに動かし、状態を読む。DebugControlPort の型コメント)。
        DebugControlPort.startIfNeeded(stores: stores)
        #endif
    }

    /// 本を表示するウインドウ("main"/"book"/"normal"/"private" の4つのWindowGroup)の中身。
    ///
    /// 4つとも渡すもの(ContentView + 共有ストア一式)は同じで、違うのは
    /// `isPrivateWindow`と、Scene側に付けるリサイズ/状態復元の指定だけなので、
    /// 中身の組み立てだけをここへ切り出してある(環境オブジェクトの追加を4箇所に
    /// 書き忘れる、という事故を無くすため)。
    ///
    /// - Parameter isPrivateWindow: nilなら環境設定「シークレットモードで起動」に従う
    ///   ("main"だけがnilを渡す。ContentView.initのコメント参照)。
    private func contentWindow(
        initialRequest: WindowContentRequest? = nil, isPrivateWindow: Bool? = nil,
        windowValue: Binding<WindowContentRequest?>? = nil
    ) -> some View {
        ContentView(initialRequest: initialRequest, isPrivateWindow: isPrivateWindow, windowValue: windowValue)
            // 表示言語は、Scene側の`.environment(\.locale, ...)`(メニューバーのcommands用)とは
            // 別に、ウインドウの中身にも直接付ける。Sceneに付けただけでは中身の`Text`には届かず、
            // 環境設定ウインドウ(SettingsView自身に付けている)だけが言語を切り替えられて、本の
            // ウインドウはOSの言語のまま残っていた(監査で発覚)。
            .appEnvironment(stores, locale: currentLocale)
    }

    /// 「自動リネームの設定」ウインドウ(2026-09-15、ユーザー要望。docs/plans/auto-rename-study.md)。
    /// 開く場所: ファイルブラウザの右クリック・環境設定「ファイルブラウザ」・ホームメニュー。
    ///
    /// **`Window`シーンは、宣言するだけで「ウインドウ」メニューに項目が並ぶ。** `.commandsRemoved()` は、そのシーンが足す既定の
    /// コマンド ―― この自動のメニュー項目 ―― を取り除く(以前お気に入りの編集ウインドウを隠したときに実機で確かめた。
    /// フラグでSceneの宣言ごと囲むことはできない: SwiftUIの`SceneBuilder`が受け付ける条件分岐は`if #available`だけで、
    /// 普通の`if`を書くと型チェックが通らない(実測: "failed to produce diagnostic for expression"))。
    /// 環境設定「ファイルブラウザを有効にする」が OFF の間、上の 3 つの入り口はどれも消える・淡色になるが、この自動の項目だけは設定を
    /// 見ないので、そこから開けてしまう(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の F1)。`SceneBuilder` は条件分岐できないので、
    /// ON の間も「ウインドウ」メニューには並べない。OFF にした時点で開いていたウインドウは、自分で閉じる(AutoRenameSettingsWindow)。
    /// 開いている間だけメニュー下端のウインドウの一覧に載せる指定も、あちらにある(`.commandsRemoved()` は一覧からも外してしまう)。
    private func autoRenameSettingsScene(locale: Locale) -> some Scene {
        Window(String(localized: "Auto Rename Settings", language: locale), id: AutoRenameSettingsWindow.windowID) {
            AutoRenameSettingsWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1100, height: 820)
        .windowToolbarStyle(.unified)
        .commandsRemoved()
    }

    var body: some Scene {
        // 表示言語のLocaleは全Sceneで共通の値なので、bodyの評価ごとに1回だけ解決して使い回す
        // (以前は各Sceneの`.environment(\.locale, currentLocale)`が9箇所に分散しており、bodyが
        // 再評価されるたびにcurrentLocaleの解決が9回走っていた。値は常に同一なので結果は不変)。
        let locale = currentLocale
        WindowGroup(id: "main") {
            // isPrivateWindowを渡さない唯一のWindowGroup。起動時に作られるこのウインドウだけが
            // 環境設定「シークレットモードで起動」に従う(ContentView.initのコメント参照)。
            contentWindow()
                .onAppear {
                    // 以後、SwiftUIが外部イベントを契機にウインドウを自動生成しないようにする
                    // (下の.handlesExternalEventsのコメント参照)。
                    suppressesExternalEventWindows = true
                    appDelegate.preferences = preferences
                    appDelegate.launchCoordinator = launchCoordinator
                    // Finderから別の本を開こうとしたとき(環境設定「本を開く」の「Finderから」が
                    // 「新しいタブ/ウインドウで開く」の場合)に、AppDelegate自身は持たない
                    // openWindow環境値を使ってウインドウ/タブを作るための橋渡し。
                    appDelegate.openInNewWindowOrTab = { request, destination, source, actsAsPrimaryWindow in
                        BookWindowOpener.open(
                            request, to: destination,
                            // 派生元が分からなければ手前の本のウインドウ。主ウインドウの代わりに開くときは派生元を持たない。
                            from: actsAsPrimaryWindow ? nil : source ?? BookWindowOpener.frontmostBookAppState(launchCoordinator),
                            launchCoordinator: launchCoordinator, openWindow: openWindow, actsAsPrimaryWindow: actsAsPrimaryWindow)
                    }
                    // Dockアイコンの右クリックメニュー(ユーザー要望)からの新規ウインドウ。
                    // 同じ理由(AppDelegateはopenWindow環境値を持てない)での橋渡し。
                    appDelegate.openNewWindowFromDock = { isPrivate in
                        menuBarContext.openNewWindow(isPrivate: isPrivate)
                    }
                }
        }
        // .contentSizeのままだと、SwiftUIがコンテンツ(ContentView)のサイズから毎回ウインドウの
        // フレームを計算し直そうとするため、ContentView側でsetFrameAutosaveNameを使って
        // 復元している「前回終了時の位置・サイズ」と競合し、起動のたびに位置がずれてしまって
        // いた。.automaticにすると今度は初期サイズの手がかりが無くなり、ウインドウが画面
        // いっぱいに広がってしまっていた(v119で確認済み)。.defaultSize(width:height:)で
        // 「保存された状態が無いときの初期サイズ」だけを別途指定した上で.automaticにすることで、
        // 初回起動時は900x640相当のサイズになりつつ、2回目以降はSwiftUI側がフレームに
        // 干渉せず、setFrameAutosaveNameによる復元がそのまま反映されるようにする。
        // その初期サイズは**前回終了時の大きさ**を渡す(defaultMainWindowSizeのコメント参照)
        // ―― 固定の900x640だと、起動のたびにウインドウが広がる様子と中身の組み直しが見えていた。
        .windowResizability(.automatic)
        .defaultSize(Self.defaultMainWindowSize)
        .defaultPosition(Self.defaultMainWindowPosition)
        // バグ修正(ユーザー報告): ウインドウをすべて閉じた状態から外部アプリ等で再アクティブ化
        // すると、macOSの標準ウインドウ状態復元の仕組みが「前回のmainウインドウを復元する」
        // つもりで空のウインドウを自動生成することがあり、これが閉じたはずの古いNSWindow
        // オブジェクトを再利用してしまい、中身(SwiftUIのコンテンツ)が正しく描画されない
        // (何も表示されない壊れたウインドウになる)不具合が実機で確認された。また、この状態復元の
        // 仕組みのせいで、ウインドウを閉じてもその中身(@StateObjectのappState)がすぐには
        // 解放されないという副作用もあった(LaunchCoordinator.primaryAppStateのコメント参照)。
        // "main"ウインドウグループの状態復元を無効化することで、どちらも解消される
        // (本を開いていた場合の「前回の本を自動的に開く」機能は、この仕組みには頼っておらず
        // 独自のLastActiveBookStore/launchOpensLastBook設定で行っているため、影響を受けない。
        // ウインドウの位置・サイズの記憶も、ContentView側の自前のUserDefaultsベースの仕組み
        // 〈restoreMainWindowFrameIfNeeded〉によるもので、こちらも影響を受けない)。
        // バグ修正(ユーザー報告): ウインドウをすべて閉じた状態(環境設定「最後のウインドウを
        // 閉じたら終了」がOFF)で、Dockアイコンへのドロップ/Finderの「開く」で本を渡すと、
        // application(_:open:)が自前で「book」ウインドウを開くのとは別に、SwiftUI自身が
        // この"main" WindowGroupの空ウインドウを自動生成し、それを後始末で閉じるまでの間
        // 一瞬表示されていた。
        // SwiftUIは外部イベント(ファイル/URLの「開く」、NSUserActivity)を受け取ると、
        // 「開いているシーン → .handlesExternalEvents(preferring:)を持つ開いているシーン →
        // .handlesExternalEvents(matching:)が一致するシーン宣言 → **この修飾子を持たない最初の
        // シーン宣言を新規作成**」の順で配送先を決める(handlesExternalEvents(matching:)の
        // 公式ドキュメント参照)。このアプリは外部イベントをすべてAppDelegate.application(_:open:)
        // で自前処理しており、SwiftUI側のonOpenURLには一切頼っていないので、すべてのSceneに
        // この修飾子を付け、最後の「修飾子の無いシーンを新規作成」という既定動作そのものを
        // 成立させなくする(空集合は「何にも一致しない」と明記されている)。
        //
        // ただし"main"だけは起動直後の間、"*"(何にでも一致)にしておく必要がある。
        // ファイルをダブルクリックしてのコールド起動では、SwiftUIはその「開く」外部イベントで
        // 起動時の初期シーンを決めているらしく、最初から全シーンが不一致だと初期ウインドウが
        // 1つも作られず(.defaultLaunchBehavior(.presented)を付けても変わらなかった)、
        // application(_:open:)が頼るopenInNewWindowOrTab(下のonAppearで登録)も未登録の
        // まま本が開かれない状態になった(実機で確認)。そこで、mainウインドウが一度表示された
        // 時点(onAppear)で空集合へ切り替える。それ以降は、ウインドウをすべて閉じてから本を
        // 渡されても空ウインドウは作られず、application(_:open:)内の後始末(suspectBeforeOpenを
        // 閉じる処理)は保険として残るだけになる。
        // Dockアイコンのクリック(再オープン)は外部イベントではなく別経路
        // (applicationShouldHandleReopen)なので、空集合にしてもSwiftUIは従来どおりこの
        // "main"ウインドウを作る(実機で確認済み)。
        .handlesExternalEvents(matching: suppressesExternalEventWindows ? [] : ["*"])
        .restorationBehavior(.disabled)
        .commands {
            // アプリのメニューの「qooViewer について」の下(macOS の慣習の位置。2026-10-10、Sparkle)。
            // 確認の最中・アップデーターが動いていない(Debug・鍵の無いビルド)ときは淡色。読む値は
            // AppUpdater.canCheckForUpdates で、AppStores.allObjectWillChangePublishers 経由で MenuBarMenuGate を通る。
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    stores.appUpdater.checkForUpdates()
                }
                .disabled(!stores.appUpdater.canCheckForUpdates)
            }
            FileMenuCommands(context: menuBarContext)

            ViewMenuCommands(context: menuBarContext)

            GoMenuCommands(context: menuBarContext)

            // 「ホーム」メニュー(2026-09-15、ユーザー決定。名前は画面の名前「ホーム」から。HomeMenuCommands.swift の冒頭のコメント)。
            // 項目は常に同じ並びで、本を読んでいるウインドウでは全部淡色。ショートカットは付けない。
            // 環境設定「ライブラリを有効にする」がOFFの間は、ライブラリとコレクションの項目を丸ごと省く(「サイドパネルを隠す」と同じ省き方。
            // 残るのは「自動リネームの設定…」だけ)。設定の切り替えは環境設定ウインドウで起きるので、メニューを開いている最中には変わらない。
            // ライブラリもファイルブラウザもOFF(本棚を足す前のウェルカム画面)なら、載せる項目が無いのでメニューごと出さない。
            if preferences.libraryFeatureEnabled || preferences.fileBrowserFeatureEnabled {
                CommandMenu("Home") {
                    HomeMenuItems(
                        isLibraryFeatureEnabled: preferences.libraryFeatureEnabled,
                        isFileBrowserFeatureEnabled: preferences.fileBrowserFeatureEnabled,
                        isSmartLibraryFeatureEnabled: preferences.smartLibraryFeatureEnabled,
                        home: menuCheckmarkState?.home ?? HomeMenuState(),
                        selection: menuCheckmarkState?.fileBrowser.selection,
                        directory: stores.homeMenuDirectory.directory,
                        appState: focusedAppState,
                        collectionStore: collectionStore,
                        // メニューバーの文言は起動時の言語で揃える(AppLanguage.menuBarLocale。監査 M-7)。
                        locale: AppLanguage.menuBarLocale,
                        openAutoRenameSettings: { [openWindow] in openWindow(id: AutoRenameSettingsWindow.windowID) }
                    )
                }
            }

            EditMenuCommands(context: menuBarContext)

            // ヘルプメニュー。ヘルプブック(CFBundleHelpBookName)は作らず、GitHub 上の MANUAL.md を開く(2026-09-27、利用者の判断。
            // 監査 26)。置き換えないと既定の「qooViewer ヘルプ」が「ヘルプはありません」を出すだけになる。検索欄は AppKit のもので残る。
            // ⌘? は付けない: macOS がヘルプメニューの検索欄を開くキーとして先に取る(実機で、項目に付けても検索欄が開いた)。
            CommandGroup(replacing: .help) {
                Button("qooViewer Help") {
                    NSWorkspace.shared.open(Self.manualURL)
                }
            }
        }
        .environment(\.locale, locale)

        // 「新しいウインドウで開く」「新しいタブで開く」専用のWindowGroup。URLを値として渡せる
        // (`openWindow(id: "book", value: request)`)ことで、SwiftUIにウインドウ作成そのものを
        // 管理させる。直接AppKitでNSWindow/NSHostingViewを組み立てる方法だと、SwiftUIのScene
        // 管理の外側になってしまい、作成直後は「今アクティブなウインドウ」としてメニューバー側の
        // `.focusedSceneValue`/`@FocusedValue`にすぐには認識されず、Viewerメニューの項目が
        // 一時的にすべてグレーアウトしてしまう不具合があったため、この方式に変更した。
        WindowGroup(id: "book", for: WindowContentRequest.self) { requestBinding in
            // isPrivateWindow: false を明示する。環境設定「シークレットモードで起動」が
            // ONのとき、値を渡さないと"main"と同じくシークレットとして作られてしまうが、
            // このWindowGroupは**常に通常ウインドウ**でなければならない
            // (ContentView.initのコメント参照)。
            contentWindow(initialRequest: requestBinding.wrappedValue, isPrivateWindow: false, windowValue: requestBinding)
        }
        .windowResizability(.contentSize)
        // 「新規ウインドウ/タブ」の行き先を、ウインドウを作る時点で渡す(BookWindowOpener.pendingWindowPlacement。以前は既定の
        // 大きさで一瞬出てから飛んでいた)。控えが無ければ WindowGroup の既定のまま。
        .defaultWindowPlacement { _, _ in
            BookWindowOpener.pendingWindowPlacement()
        }
        // バグ修正(ユーザー報告): "main" WindowGroupと同じ理由で、こちらの状態復元も
        // 無効化する。当初は"main"だけに適用していたが、AppDelegate.application(_:open:)が
        // 再利用できるmainウインドウが無いときに、この"book" WindowGroupを主ウインドウの
        // 代わりとして開く(actsAsPrimaryWindow: true)ようになったことで、"book"ウインドウも
        // 同じ「ウインドウを閉じてもSwiftUI/AppKitが状態復元のつもりで中身を生かしたまま
        // 保持し続け、後から同じウインドウが亡霊のように復活してしまう」不具合の対象になった
        // (実機で確認済み: 閉じたはずのウインドウのonAppearが後から再度発火し、
        // LaunchCoordinator.openAppState(forBookAt:)がそのゾンビ状態のAppStateを「まだ開いている
        // ウインドウ」と誤認してしまい、外部から本を開こうとしても新しいウインドウが正しく
        // 表示されない不具合があった)。
        // SwiftUIに外部イベント(Finder/Dockからの「開く」、URL)を契機としたウインドウの自動生成を
        // させない(下の"main" WindowGroupのコメント参照)。
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .environment(\.locale, locale)

        // シークレットウインドウ(File › 新規シークレットウインドウ)専用のWindowGroup。
        // 中身は"book"と同じContentViewだが、isPrivateWindow: trueで作る点だけが違う
        // (AppState.isPrivateWindowのコメント参照)。値(URL)は省略可能で、メニューからは
        // 値なし(openWindow(id:))でウェルカム画面として開き、シークレットウインドウからの
        // 「新しいウインドウ/タブで開く」はURL付きで開く(BookWindowOpener.open参照)。
        // 状態復元は"book"と同じ理由で無効化する。そもそも次回起動時にシークレットウインドウが
        // 復活してはならない。
        WindowGroup(id: "private", for: WindowContentRequest.self) { requestBinding in
            contentWindow(initialRequest: requestBinding.wrappedValue, isPrivateWindow: true, windowValue: requestBinding)
        }
        // 「新規ウインドウ/タブ」の行き先を、ウインドウを作る時点で渡す(BookWindowOpener.pendingWindowPlacement。以前は既定の
        // 大きさで一瞬出てから飛んでいた)。控えが無ければ WindowGroup の既定のまま。
        .defaultWindowPlacement { _, _ in
            BookWindowOpener.pendingWindowPlacement()
        }
        // ここだけ"book"の`.contentSize`ではなく"main"と同じ`.automatic` + `.defaultSize`に
        // している(ユーザー要望「サイズ・位置を通常の新規ウインドウと同様に」)。シークレット
        // ウインドウは必ずウェルカム画面から始まるため、その後で本を開いた瞬間に
        // `.contentSize`のSwiftUIが新しいコンテンツの大きさに合わせてウインドウのフレームを
        // 作り直してしまい、openNewPrivateWindowで合わせた位置・サイズが失われていた
        // (この「本を切り替えるたびにフレームが作り直される」現象自体は、BookWindowOpener.presentNewWindowの
        // PrimaryWindowFrameKeeper周りのコメントに記録されているものと同じ)。`.automatic`だけだと
        // 今度は初期サイズの手がかりが無くなり画面いっぱいに広がるため、"main"と同様に
        // `.defaultSize`で既定サイズを与える(詳細は"main" WindowGroupのコメント参照)。
        .windowResizability(.automatic)
        .defaultSize(width: 900, height: 640)
        // SwiftUIに外部イベント(Finder/Dockからの「開く」、URL)を契機としたウインドウの自動生成を
        // させない(下の"main" WindowGroupのコメント参照)。
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .environment(\.locale, locale)

        // 「新規ノーマルウインドウ」(File メニュー / Dockアイコンの右クリック)専用の
        // WindowGroup。環境設定「シークレットモードで起動」がONでも、**必ず記録の残る
        // 通常のウインドウ**として開くための入口(ユーザー要望)。
        //
        // ■ なぜ"book"を使い回さないのか
        // "book"は`.windowResizability(.contentSize)`で、SwiftUIが中身の大きさに合わせて
        // ウインドウのフレームを作り直す。この項目はウェルカム画面から始まるため、その後で
        // 本を開いた瞬間にフレームが作り直され、openNewWindow(isPrivate:)で合わせた位置・
        // サイズが失われてしまう ―― これは"private"を`.automatic`にした理由とまったく同じ
        // 現象である(すぐ上の"private" WindowGroupのコメント参照)。同じ性質の入口なので、
        // Sceneの指定も"private"に完全に揃えてある。
        WindowGroup(id: "normal", for: WindowContentRequest.self) { requestBinding in
            contentWindow(initialRequest: requestBinding.wrappedValue, isPrivateWindow: false, windowValue: requestBinding)
        }
        // 「新規ウインドウ/タブ」の行き先を、ウインドウを作る時点で渡す(BookWindowOpener.pendingWindowPlacement。以前は既定の
        // 大きさで一瞬出てから飛んでいた)。控えが無ければ WindowGroup の既定のまま。
        .defaultWindowPlacement { _, _ in
            BookWindowOpener.pendingWindowPlacement()
        }
        .windowResizability(.automatic)
        .defaultSize(width: 900, height: 640)
        // 状態復元は"book"/"private"と同じ理由で無効化する。
        // SwiftUIに外部イベント(Finder/Dockからの「開く」、URL)を契機としたウインドウの自動生成を
        // させない(下の"main" WindowGroupのコメント参照)。
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .environment(\.locale, locale)

        Settings {
            SettingsView()
                .appEnvironment(stores, locale: locale)
        }
        // 環境設定ウインドウを初めて開いたときの大きさ。
        // 2ペイン構成(サイドバー+右ペイン)にしたぶん、TabView時代の580×500では横が足りない。
        //
        // これはScene側に置く必要がある。SettingsView側の `.frame(idealWidth:idealHeight:)` は
        // 初期サイズには効かない(あれはウインドウメニューの「拡大/縮小」用)。
        // 最小サイズのほうはSettingsView側が持っている。
        //
        // なお、ユーザーが一度ウインドウの大きさを変えると、以後はmacOSが憶えたサイズが優先され、
        // ここの値は使われなくなる(NSWindowの通常のフレーム保存。意図した挙動)。
        .defaultSize(width: 820, height: 600)
        // `.windowResizability` はここには**書けない**。`Settings` シーンだけは
        // 常に `.contentSize`(中身の大きさがそのままウインドウの可変範囲になる)で固定されており、
        // 他のSceneと違って指定しても無視される(実機で確認済み)。
        // したがって「リサイズできるかどうか」を決めるのはSettingsView側のframeの**上限**で、
        // そこに `maxWidth: .infinity` / `maxHeight: .infinity` を置いてある。

        // 補助ウインドウのタイトルは、`Window("キー", id:)`だとSwiftUIがOSの言語で解決してしまい
        // 環境設定「表示言語」に従わない(Scene側の`.environment(\.locale, ...)`も効かない)ため、
        // 表示言語で引いたStringを渡す(String(localized:language:)のコメント参照)。以下の
        // Windowすべて同じ。

        // ■ 以下の Window の並び = 「ウインドウ」メニューの並び(2026-09-27、利用者の指摘)
        // `Window` シーンは宣言した順に「ウインドウ」メニューへ項目を足す(実機で確認)。以前は作った順に並んでいて、保存データの
        // 書き出しと読み込みの間に表紙の項目が挟まり、EPUB の書き出しだけが PDF・CBZ から離れていた。**機能のまとまりごとに**並べる:
        // 1. 本ごとの情報の編集 ―― ブックマーク・レイアウト → メタデータ → その規則(ファイル名の解析・シリーズと巻数の抽出)
        // 2. 本の書き出し ―― EPUB → PDF → CBZ(ファイルメニューと同じ順)
        // 3. 保存データの控えと戻し ―― 保存データの書き出し → 読み込み → コレクション表紙の書き出し → 読み込み
        //    (保存データの JSON と表紙の zip の 2 つで環境が戻る。CLAUDE.md「The saved-data JSON is a backup」)
        // 4. 削除 ―― 保存データの削除 → 履歴の削除
        // 5. メニューに出さないもの(`.commandsRemoved()`)
        // 新しい補助ウインドウを足すときは、宣言する位置で「ウインドウ」メニューのどこに並ぶかが決まることに気を付ける。
        // ■ どの Window にも `.restorationBehavior(.disabled)` を付ける(2026-09-27): 本のウインドウは復元しないので、付けないと
        //   「ウインドウを残して終了」の次の起動で道具のウインドウだけが戻る(applicationSupportsSecureRestorableState のコメント)。
        // 「ブックマーク・レイアウトの編集」ウインドウ(独立ウインドウ、設計コンセプト4節)。
        // 以前は本を表示しているウインドウのシートで、かつ「今開いている本」のブックマークだけを
        // 扱っていたが、当時の「お気に入りの編集」ウインドウ(削除済み)と見た目・操作感を揃えるため、
        // すべての本を横断して編集できる2ペイン構成に変更した。さらに4節により、ページ
        // レイアウト制御(BookLayoutSettings/PageLayoutOverride)の編集も同じウインドウへ統合した。
        // データの実体はbookmarkStore/layoutStore(ほかのストアと同じく行の窓口を通す)が持ち、launchCoordinatorは選択中の本が今開いているかの
        // 判定・呼び出し元別の初期
        // フィルタ(4.5節)の橋渡しに使う(BookmarkListView.swift参照)。preferencesは、右ペインの
        // ページ一覧読み込み(BookLayoutEditorViewModel)が横長画像ヒューリスティックの閾値
        // (preferences.singlePageAspectRatioThreshold)を参照するために必要。
        Window(String(localized: "Edit Bookmarks & Layout", language: locale), id: "editBookmarks") {
            BookmarkEditorWindow()
                .ownsDataUndoStack()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        // 絞り込み・並べ替え(左ペイン)と、上下・一括操作・読み方向・ページの絞り込み
        // (右ペイン)をツールバーに載せているため、タイトルとツールバーを1行にまとめた
        // 純正アプリと同じ見た目にする(BookmarkListView参照)。
        .windowToolbarStyle(.unified)

        // 「メタデータの編集」ウインドウ(独立ウインドウ)。「ブックマーク・レイアウトの編集」と
        // 同じく、本を今開いているかどうかに関わらずいつでも開ける。
        //
        // 一覧には「このアプリが知っている本」をすべて並べるため、bookmarkStore/
        // layoutStore/metadataStoreに加えて、読書履歴(読書位置の行)を読むための
        // 行の窓口も必要になる(他のシーンと同じく`\.records`で渡す)。
        Window(String(localized: "Edit Metadata", language: locale), id: "editMetadata") {
            MetadataEditorWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        .defaultSize(width: 1280, height: 780)
        // 検索欄と「解析の設定」「抽出の設定」をツールバーに載せているため、タイトルとツールバーを
        // 1行にまとめた純正アプリと同じ見た目にする(MetadataEditorWindow参照)。
        .windowToolbarStyle(.unified)

        // qooMeta の規則の窓(2026-09-21、ファイル名の解析を qooMeta へ置き換えたときに移植)。**当たる処理の段ごとに窓を分ける**
        // (qooMeta と同じ)。メタデータの編集ウインドウのツールバーと、一覧の右クリックから開く。
        Window(String(localized: "File Name Parsing", language: locale), id: FileNameRulesView.windowID) {
            MetadataRulesLoaded(store: metadataRulesStore) { FileNameRulesView(settings: metadataRulesStore) }
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        // 3 ペインが最初から収まる幅(ルールセットの一覧 + 組の一覧 + 型 1 行が切れない幅)。
        .defaultSize(width: 1240, height: 820)

        Window(String(localized: "Series and Volume Extraction", language: locale), id: SeriesRulesView.windowID) {
            MetadataRulesLoaded(store: metadataRulesStore) { SeriesRulesView(settings: metadataRulesStore) }
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1080, height: 760)

        // 7節: EPUB出力専用ウインドウ。
        Window(String(localized: "Export as EPUB", language: locale), id: "epubExport") {
            EpubExportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        // 「すべて選択」「出力オプション…」をツールバーに載せているため、タイトルと
        // ツールバーを1行にまとめた純正アプリと同じ見た目にする(ExportWindowContent参照)。
        .windowToolbarStyle(.unified)

        // PDF出力専用ウインドウ。EPUB出力ウインドウと同じ構成。
        Window(String(localized: "Export as PDF", language: locale), id: "pdfExport") {
            PDFExportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        // 「すべて選択」「出力オプション…」をツールバーに載せているため、タイトルと
        // ツールバーを1行にまとめた純正アプリと同じ見た目にする(ExportWindowContent参照)。
        .windowToolbarStyle(.unified)

        // CBZ出力専用ウインドウ。EPUB/PDF出力ウインドウと同じ構成。
        Window(String(localized: "Export as CBZ", language: locale), id: "cbzExport") {
            CbzExportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        // 「すべて選択」「出力オプション…」をツールバーに載せているため、タイトルと
        // ツールバーを1行にまとめた純正アプリと同じ見た目にする(ExportWindowContent参照)。
        .windowToolbarStyle(.unified)

        // 6節: JSONエクスポート/インポート用の独立ウインドウ。「ブックマーク・レイアウトの編集」と
        // 同じく、bookmarkStore/layoutStoreなどは行の窓口を共有する、
        // アプリ全体で1つだけのインスタンスをそのまま渡す。
        Window(String(localized: "Export Saved Data", language: locale), id: "libraryExport") {
            LibraryExportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)

        Window(String(localized: "Import Saved Data", language: locale), id: "libraryImport") {
            LibraryImportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)

        // コレクション表紙をzipにまとめて書き出す(ユーザー要望 2026-09-11)。保存データの
        // 書き出しとは別のウインドウにしてある(ShelfCoverExportWindowの型コメント参照)。
        Window(
            String(localized: "Export Collection Covers", language: locale), id: "shelfCoverExport"
        ) {
            ShelfCoverExportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        // 一覧ウインドウなので、対になる読み込みと同じくツールバーは統合スタイル。
        .windowToolbarStyle(.unified)

        // コレクション表紙をzipから読み込む(ユーザー要望 2026-09-11)。名前で本と結び付ける
        // ので、母体になるストアを一式渡す(KnownBooks参照)。
        Window(
            String(localized: "Import Collection Covers", language: locale), id: "shelfCoverImport"
        ) {
            ShelfCoverImportWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowToolbarStyle(.unified)

        // 「本ごとの保存データの削除」ウインドウ(独立ウインドウ)。環境設定「リセット」タブの
        // ボタンからのみ開く(ユーザー要望: 環境設定からのみ呼び出せるものでよい)。
        // 実在判定にfolderAccess(許可済みフォルダ)を、読書履歴の削除に行の窓口を使う。
        Window(String(localized: "Delete Saved Data", language: locale), id: "libraryCleanup") {
            LibraryCleanupWindow()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        // 絞り込み・すべて選択・削除・検索欄をツールバーに載せているため、タイトルと
        // ツールバーを1行にまとめた純正アプリと同じ見た目にする(メタデータの編集・
        // 書き出し3種と同じ。LibraryCleanupWindow参照)。
        .windowToolbarStyle(.unified)

        // 「開いたファイルの履歴の削除」ウインドウ(独立ウインドウ)。上の「本ごとの保存データの
        // 削除」と対になる画面で、立ち位置・操作感・見た目をすべて揃えてある(ユーザー指摘:
        // 似た機能なのに名前も見た目もバラバラだった)。同じく環境設定「リセット」タブの
        // ボタンからのみ開く。
        // 履歴はSwiftDataではなくUserDefaultsに入っているため、必要なのはrecentFilesだけ。
        Window(String(localized: "Delete History", language: locale), id: "historyCleanup") {
            HistoryCleanupWindow()
                .ownsDataUndoStack()
                .appEnvironment(stores, locale: locale)
        }
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unified)

        // 「自動リネームの設定」ウインドウ(autoRenameSettingsScene 参照)。
        autoRenameSettingsScene(locale: locale)
    }

}

/// Finderで「このアプリケーションで開く」を選んだときや、対応拡張子のファイルを
/// ダブルクリックしたときに呼ばれる。起動時に最初に作られたウインドウのAppState
/// (launchCoordinator.primaryAppState)に橋渡しするだけの薄いクラス。
/// また、すべてのウインドウが閉じられたときにアプリを終了するかどうかもここで判定する。
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var preferences: AppPreferences?
    weak var launchCoordinator: LaunchCoordinator?
    /// 保存データの行の窓口(終了の前に、実行者へ送った書き込みの保存を待つ ―― applicationWillTerminate)。
    weak var records: Records?
    /// Finderから(ダブルクリックや「このアプリケーションで開く」で)別の本を開こうとしたときの
    /// 環境設定「本を開く」の「Finderから」が「新しいタブ/ウインドウで開く」の場合に使う、実際に
    /// ウインドウ/タブを開くためのクロージャ(`BookWindowOpener.open` への橋渡し。AppDelegate自身はSwiftUIのopenWindow環境値を
    /// 持てないため)。第1引数は開く対象(URL1つとは限らない。BookOpenRequest参照)、第2引数は新しいタブかウインドウか、第3引数は
    /// 派生元のウインドウ(タブの追加先・大きさの基準。nilなら手前の本のウインドウ)、第4引数はこのウインドウが主ウインドウの役割を
    /// 引き継ぐか(`BookWindowOpener.open` の `actsAsPrimaryWindow`)。
    var openInNewWindowOrTab: ((BookOpenRequest, BookOpenDestination, AppState?, Bool) -> Void)?

    /// Dockアイコンの右クリックメニュー(ユーザー要望)から、新しいウインドウを開くための
    /// 橋渡し。引数はシークレットかどうか。AppDelegate自身はSwiftUIのopenWindow環境値を
    /// 持てないため、openInNewWindowOrTabと同じくQooViewerApp側の手
    /// (openNewWindow(isPrivate:))を受け取る。
    var openNewWindowFromDock: ((Bool) -> Void)?

    /// Dockアイコンのメニューに出す項目の文言を、アプリの表示言語で解決するために参照する。
    /// (`preferences`は既に上で保持している。`applicationDockMenu`はAppKitのNSMenuを
    /// 組み立てるためSwiftUIの`.environment(\.locale:)`が効かず、文字列を自分で
    /// ローカライズする必要がある。AppPreferences.effectiveLocaleのコメント参照)
    ///
    /// ■ 実機での確認方法に注意(重要)
    /// `applicationDockMenu(_:)`は**Xcodeから実行している間(デバッガ接続時)は呼ばれない**
    /// ことが知られている(Apple Developer Forums thread 783906)。ビルドした
    /// qooViewer.appをFinderから直接起動して確認すること。Xcodeで動かして「メニューが
    /// 出ない」のはこの既知の挙動であって、実装の誤りとは限らない。
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let menu = NSMenu()
        // Fileメニューと同じく、環境設定に関わらず常に2項目とも並べる
        // (どちらが記録の残るウインドウなのかが名前だけで分かるようにするため。
        //  Fileメニュー側の「新規ノーマルウインドウ」のコメント参照)。
        let items: [(title: String, isPrivate: Bool)] = [
            (String(localized: "New Normal Window", language: locale), false),
            (String(localized: "New Private Window", language: locale), true),
        ]
        for entry in items {
            let item = NSMenuItem(
                title: entry.title, action: #selector(openWindowFromDockMenu(_:)), keyEquivalent: ""
            )
            item.target = self
            // どちらの項目が押されたかは、representedObjectに載せたBoolで見分ける
            // (項目ごとにセレクタを分けるより、追加・変更時の触る箇所が少ない)。
            item.representedObject = entry.isPrivate
            menu.addItem(item)
        }
        return menu
    }

    @objc private func openWindowFromDockMenu(_ sender: NSMenuItem) {
        guard let isPrivate = sender.representedObject as? Bool else { return }
        openNewWindowFromDock?(isPrivate)
        // Dockメニューはアプリが最前面でなくても使えるので、開いたウインドウが背面に
        // 隠れたままにならないよう明示的に前面へ出す(openNewWindow(isPrivate:)側も
        // 開いたウインドウをactivateするが、そちらは非同期でウインドウを捕まえたあと。
        // ここで先にアプリ自体を起こしておく)。
        NSApp.activate(ignoringOtherApps: true)
    }

    /// ツールバー・プログレスバーなど、`.help()`で付けたツールチップが表示されるまでの
    /// 待ち時間を短くする。SwiftUI/AppKitにはこの待ち時間を直接指定する公開APIがないため、
    /// AppKitのツールチップ機構が参照する非公開のUserDefaultsキー(NSInitialToolTipDelay。
    /// 単位はミリ秒。既定はおよそ1000〜1500ms)にごく短い値を登録することで実現する。
    /// ウインドウが作られる前(起動のごく初期)に登録しておく必要があるため、
    /// applicationDidFinishLaunchingよりも早いタイミングのapplicationWillFinishLaunchingで行う。
    /// registerはあくまで「まだ値がない場合の既定値」を与えるだけなので、他の設定と衝突しない。
    ///
    /// 「編集」メニューの末尾に macOS が足す「自動入力」「音声入力を開始」「絵文字と記号」は**消さない**(2026-09-27、監査 17)。
    /// 以前は「このアプリには文字の入力欄が無い」という要望で、非公開のキー(NSDisabledDictationMenuItem /
    /// NSDisabledCharacterPaletteMenuItem)と、末尾を切り落とす処理(自動入力には対応するキーが無かった)で消していたが、
    /// 今は名前の変更・検索・メタデータの入力欄があり、その前提が崩れていた(カット/コピー/ペーストは同じ理由で先に戻してある)。
    func applicationWillFinishLaunching(_ notification: Notification) {
        // 本を渡されての起動かは applicationDidFinishLaunching で分かる。それより先に「開く」が届いてもよいように、先に立てておく。
        isLaunchingToOpenDocuments = true
        // 本を渡されての起動なら SwiftUI が作る主ウインドウを見せないよう、いったん透明にする(hideLaunchWindowWhenShown)。
        hideLaunchWindowWhenShown()
        // 窓口の起動時の準備(メインの外で): 前回までの起動が残した一時の項目(入れ子の書庫の展開物)を片付け、ボリュームの表示名を読み、
        // 着脱の知らせの購読を始める(パスバー・ウインドウのタイトルは読み終えるまで綴りの名前)。
        Task { await FileSystem.prepareAtLaunch() }
        UserDefaults.standard.register(defaults: [
            "NSInitialToolTipDelay": 200,
        ])
        // メニューバーのメニューの開閉を数えるゲートを、最初のメニューが開かれるより前に
        // 作っておく(sharedは遅延生成のため、初回の利用が「メニューが開いている最中」だと
        // その回のdidBeginTrackingを取りこぼし、保留すべき更新をすり抜けさせてしまう)。
        // 詳細はMenuBarMenuGateの型コメント参照。
        _ = MenuBarMenuGate.shared
        // 本のウインドウを前に出すクリックの間だけ、内容を何もしない覆いで受けさせるモニタ(押し下げは捨てない ――
        // WindowActivationClickFilter の型コメント)。
        WindowActivationClickFilter.shared.install()
        // 「ウインドウ」メニューの一覧をタブのグループごとにまとめる(WindowsMenuGrouperの型コメント)。テストでは
        // ホストのメニューを並べ替える理由が無いので付けない。
        if !RuntimeEnvironment.isRunningTests {
            _ = WindowsMenuGrouper.shared
            // タブがあるときに AppKit が足す「ウインドウを閉じる」⇧⌘W を、複数タブの確認を通す閉じ方へつなぐ
            // (TabbedWindowCloseMenuRouter の型コメント)。
            _ = TabbedWindowCloseMenuRouter.shared
        }
    }

    /// 「ファイル」メニューの中で、**区切り線が2本続いてしまう箇所**を1本に詰める。
    ///
    /// ユーザー報告 2026-09-11: 「CBZの書き出し…」と「閉じる」の間に区切り線が2本ある。
    ///
    /// ■ 原因はこのアプリのコマンドではない(実機で切り分け済み)
    /// `CommandGroup(after: .newItem)`の中身を空にしても、そのグループごと消しても、2本のまま
    /// だった。SwiftUIが`CommandGroup(replacing: .newItem)`を含むメニューを組み立てる時点で
    /// 2本出ている ―― グループの終わりの1本と、AppKitが標準の「閉じる」の前に置く1本が
    /// そのまま並ぶ。placementを変えて回避する余地は無く、SwiftUIのメニュー生成の既知の癖
    /// (CommandGroupとDividerの組み合わせで余分な区切り線が出る)にあたる。
    ///
    /// ■ なぜNSMenuを直接触ってよいのか
    /// メニューを開いている最中の項目数の変更はmacOS 26で落ちうる(MenuBarMenuGateの型コメント参照)が、
    /// こちらは`didBeginTracking`= **これから開く**時点で、しかも「余分な区切り線を消す」1回きりの整形である。
    /// 呼ぶ契機は 3 つ: 起動直後・次の RunLoop(SwiftUI のメニューバー構築がまだなら)・メニューを開こうとするたび
    /// (その通知の処理が終わった直後。以前は「編集」メニューの末尾の「自動入力」を消す処理と同じ契機で動いていた ――
    /// そちらは 2026-09-27 にやめた。監査 17)。
    ///
    /// 「ファイル」メニューかどうかは、タイトル(ローカライズで変わる)ではなく、このアプリが
    /// 必ず置いている項目の有無で判定する。**下の定数はファイルメニューの実際の項目と必ず一致させること**
    /// (2026-09-27 に日本語を「CBZとして書き出す…」へ改めた。監査 19)。
    private var fileMenuTrackingObserver: NSObjectProtocol?
    private static let fileMenuOwnItemTitles: Set<String> = ["Export as CBZ…", "CBZとして書き出す…"]

    @MainActor
    private func collapseFileMenuSeparators() {
        guard let topLevelItems = NSApp.mainMenu?.items else { return }
        for topLevelItem in topLevelItems {
            guard let menu = topLevelItem.submenu else { continue }
            guard menu.items.contains(where: {
                AppDelegate.fileMenuOwnItemTitles.contains($0.title)
            }) else { continue }
            // 後ろから見て、区切り線が続いていたら後ろのほうを消す(前から消すと添字がずれる)。
            var index = menu.items.count - 1
            while index > 0 {
                if menu.items[index].isSeparatorItem, menu.items[index - 1].isSeparatorItem {
                    menu.removeItem(at: index)
                }
                index -= 1
            }
            return
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // ふつうの起動なら、主ウインドウは本を渡されて作られたものではない(isLaunchingToOpenDocuments のコメント)。
        if (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool) ?? true {
            isLaunchingToOpenDocuments = false
            revealLaunchWindow()
        }
        collapseFileMenuSeparators()
        Task { @MainActor [weak self] in
            self?.collapseFileMenuSeparators()
        }
        // ファイルブラウザの「置き換える」の途中で落ちたときに残った退避を、元の場所へ戻して知らせる
        // (改善要望7 段階4b。ReplaceBackupRecovery)。フォルダのアクセス権は AppStores の生成時に開いている。
        ReplaceBackupRecovery.runAtLaunch()
        #if DEBUG
        // Debug の制御口の「Finder から開く」は、この delegate の application(_:open:) を通す。
        DebugControlPort.shared?.appDelegate = self
        #endif

        // バグ修正(ビルド時の警告): [weak self]でキャプチャしたselfをそのままネストした
        // Task { @MainActor in ... }の中で再び参照すると、「弱参照(var相当)を並行実行される
        // コードの中で参照している」という警告(Swift 6言語モードではエラーになる)が出る。
        // 外側のクロージャに入った直後にguard let selfで弱参照を1回だけ強参照(let、値が
        // 変わらないことが保証される)に変換し、その強参照だけを内側のTaskへ渡すようにする。
        fileMenuTrackingObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.collapseFileMenuSeparators()
            }
        }
    }

    /// macOSの状態の復元(secure state restoration)に対応していることを表明する(true でないと AppKit が警告を出す)。
    ///
    /// **実際にはどのウインドウも復元しない**(2026-09-27 に書き直し。以前は「true で前回終了時のウインドウの大きさ・位置が戻る」と
    /// 書いてあったが、今は当たらない)。本のウインドウの 4 つの WindowGroup と、道具のウインドウ(`Window`)すべてに
    /// `.restorationBehavior(.disabled)` を付けてある:
    /// - 本のウインドウ: 0 枚から再オープンしたときに AppKit が古い NSWindow を再利用し、一瞬出て消える・真っ白になる不具合の回避
    ///   (docs/13「ウインドウの状態復元」)。開いていたウインドウ・タブが戻らないのは macOS の標準と違うが、回避策を外して不具合が
    ///   戻るほうが怖く、漫画ビューアで作業の状態へ戻る意義は薄い(2026-09-27、利用者の判断。監査
    ///   docs/plans/macos-conventions-audit-2026-09-26.md の 13)。前回読んでいた本は、環境設定「前回読んでいた本を開き直す」が ON ならアプリ自身が開き直す
    ///   (ContentView の observeWindowBecameKey)。
    /// - 道具のウインドウ: 揃える(同じ日、利用者の指示)。以前は「ウインドウを残して終了」(⌥⌘Q、またはシステム設定で
    ///   「アプリケーションを終了するときにウインドウを閉じる」を OFF)の次の起動で、**道具のウインドウだけが戻り、本のウインドウが
    ///   1 枚も無い**状態になっていた(実機で確認)。
    ///
    /// (Finderから別の本を開いたときに余分な空ウインドウが増える不具合の調査中、一時的にこれを false にして検証したことがあるが、
    /// 原因は別(ContentView.onAppear/WindowAccessor の実行順序)だった。false に戻す理由は今も無い。)
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Finderから(すでに起動済みの)qooViewerに別のファイルを渡して開こうとしたとき、
    /// このアプリ自身はapplication(_:open:)で明示的にウインドウ/タブを開いているにも
    /// 関わらず、AppKit/SwiftUIのWindowGroupが標準の「ウインドウが1つも無いなら新しい
    /// (空の)ウインドウを自動的に開く」という既定動作もあわせて行ってしまい、意図しない
    /// ウェルカム画面のウインドウがもう1つ余分に開いてしまう不具合があった。
    /// falseを返すことでこの既定動作を無効にし、ウインドウ管理は常にこのアプリ自身の
    /// コード(application(_:open:)・ContentView.performLaunchActionsIfNeededなど)だけで
    /// 行うようにする。
    /// (Dockアイコンをクリックしてウインドウが1つも無い状態から復帰する場合は、こちらとは
    /// 別のapplicationShouldHandleReopen(_:hasVisibleWindows:)が担当するため、既定のまま
    /// 変更していない。そちらまでfalseにすると、ウインドウをすべて閉じたあとDockアイコンを
    /// クリックしても何も起きなくなってしまうため)
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    /// Finderからファイルを渡してqooViewerを前面に呼び出す(再アクティブ化する)ときにも、
    /// AppKitは上のapplicationShouldOpenUntitledFileとは別の経路でウインドウの自動作成を
    /// 行うことがある(このアプリの既存ウインドウがすでに存在していても、再アクティブ化の
    /// タイミングによっては「表示中のウインドウが無い」と判定され、標準のWindowGroupが
    /// 新しい空ウインドウ=ウェルカム画面をもう1つ開いてしまうことがあった)。
    /// ここで既存ウインドウの有無を自前で確認し、1つでもあれば既定の自動オープンを
    /// 行わないようにする(既存ウインドウはこの後のapplication(_:open:)、または通常の
    /// 再アクティブ化そのものによって前面に来るので、それで十分)。
    /// ウインドウが本当に1つも無い場合(すべて閉じたあとDockアイコンをクリックした場合など)は
    /// 既定の動作(true)のままにし、新しいウインドウが開かれるようにする。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // バグ修正: 以前は`NSApp.windows.isEmpty`で判定していたが、環境設定「最後のウインドウを
        // 閉じたら終了」がOFFの状態でウインドウをすべて閉じても、NSApp.windowsには
        // macOSのテキスト入力UIが内部で作る不可視のウインドウ(`TUINSWindow`、タイトル無し)が
        // 1つ残っていることが実機で確認された。そのためisEmptyは決してtrueにならず、
        // Dockアイコンをクリックしても何も開かなかった(当時は同設定の既定がONで、ウインドウを
        // すべて閉じた時点でアプリ自体が終了し、気づきにくかった。今の既定はOFF)。
        // AppKitから渡されるhasVisibleWindowsも使わず(再アクティブ化のタイミングによって、
        // こちらのウインドウが存在していてもfalseになることがあった。上のコメント参照)、
        // 見えているウインドウ・最小化されたウインドウの有無を自前で確認する。
        if NSApp.windows.contains(where: { $0.isVisible }) { return false }
        // 見えているウインドウが無く、最小化したものだけがある → macOSの標準どおり1枚をDockから戻す
        // (2026-09-26)。以前はここもfalseを返すだけで、最小化したウインドウは戻らず何も起きなかった
        // (新しいウインドウを重ねないための判定が、AppKitの既定の復帰まで止めていた)。trueを返して
        // AppKit/SwiftUIに任せると新しいウインドウを開く恐れがあるので、戻すのは自分で行う。
        if let minimized = NSApp.windows.first(where: { $0.isMiniaturized && $0.canBecomeMain }) {
            minimized.deminiaturize(nil)
            return false
        }
        // SwiftUI が開く "main" のウインドウの既定の位置・大きさ(`.defaultSize`/`.defaultPosition`)は起動時に 1 度だけ読んだ値なので、
        // この起動の間にウインドウを動かしていると、その古い位置に出てから ContentView の復元で今の保存値へ飛んでいた
        // (2026-09-27、表示の切り替えの監査の 16)。新しいウインドウと同じく、画面に出たその場で今の保存値を当てる
        // (BookWindowOpener.expectNewWindow。"main" に`.defaultWindowPlacement`は無いが、キーウインドウの知らせの場で当てる)。
        BookWindowOpener.expectNewWindow(frame: BookWindowOpener.savedMainWindowFrame, hidesUntilTabbed: false)
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // StackNest の参照ファイルは、ほかのものとまとめず 1 冊ずつ開く(openStackNestReferences のコメント)。
        let references = urls.filter { isStackNestReferenceFile($0.lastPathComponent) && !$0.hasDirectoryPath }
        if !references.isEmpty { openStackNestReferences(references) }
        let urls = urls.filter { !references.contains($0) }
        guard !urls.isEmpty else { return }
        // ■ 1 回の「開く」が何回かに分かれて届く(2026-09-27、実測)
        // Finder で複数を選んで開く・`open -a` で複数を渡すと、LaunchServices は**書類の種類ごとに別々の呼び出し**で届ける
        // (例: 書庫 3 冊とテキスト 1 つ → `[テキスト]` と `[書庫 3 冊]` の 2 回。間隔はコールド起動で約 50ms、起動済みで約 320ms)。
        // 以前はそれぞれを別の「開く」として処理していたので、起動時に本のウインドウとホームのウインドウが 2 枚残ったり
        // (テキストの回がホームのウインドウを残した)、先に開いた本が後の回に置き換えられたりした。
        // そこで、**最初の回から `externalOpenMergeWindow` のあいだに届いた回は 1 つにまとめ直す**。すでに先の回を開いていれば、
        // まとめ直したものを同じウインドウで開き直す(環境設定「Finder から開いたとき」で新しいタブ・ウインドウにしない ――
        // 利用者にとっては 1 回の操作なので)。
        let now = Date()
        let merging = externalOpenGroup.map { now.timeIntervalSince($0.startedAt) < Self.externalOpenMergeWindow } ?? false
        let group = ExternalOpenGroup(
            urls: (merging ? externalOpenGroup?.urls ?? [] : []) + urls,
            startedAt: merging ? externalOpenGroup?.startedAt ?? now : now,
            openedIn: merging ? externalOpenGroup?.openedIn : nil,
            openedInNewWindowBookURL: merging ? externalOpenGroup?.openedInNewWindowBookURL : nil,
            routedPrivatelyPaths: merging ? externalOpenGroup?.routedPrivatelyPaths ?? [] : []
        )
        externalOpenGroup = group
        externalOpenTask?.cancel()
        let order = preferences?.siblingBookOrder ?? .byName
        let candidates = group.urls
        let routed = group.routedPrivatelyPaths
        let waitsForMoreBatches = isLaunchingToOpenDocuments
        // 下調べを待つ間に、開く先になる窓で利用者が別の本を頼んだら、その窓では開かない(開く意図。2026-10-04 のレビューの
        // R6-1 ―― 後から頼んだ方が勝つ)。開く先は下調べの後で決まるので、どの窓の意図も進めずに取り、決まった窓で照合する。
        let intent = BookOpening.beginOpenIntentForAnyWindow()
        externalOpenTask = Task { @MainActor [weak self] in
            // 本を渡されて起動したときは、残りの回(約 50ms 後)が届くのを待ってから始める。1 回目だけで新しい本のウインドウを
            // 作ってしまうと、2 回目がもう 1 枚のウインドウを作る(起動済みなら、2 回目は 1 回目のウインドウで開き直すので待たない)。
            if waitsForMoreBatches {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            // 開く前に下調べする(DroppedBooks。ウインドウへのドロップと同じ): 開けないものは開かない(読み込みでエラーになり、
            // ホームのウインドウが残っていた)、複数の本は先頭を開いて残りを「次の本・前の本」でたどる。
            // 下調べはファイルを読むので FileSystem の上で(CLAUDE.md「Blocking file I/O goes through FileSystem」。2026-10-04 の監査 O-7 の付記)。
            // 先の回でシークレットウインドウへ回した本は入れない(O-9。ExternalOpenPreparation.prepare の routed)。
            // 並びをシークレットフォルダの本とそれ以外に分けるのも、パスから URL を作るので同じ上で(splitBySecrecy)。
            let (prepared, secretSplit) = await FileSystem.run { access in
                let prepared = ExternalOpenPreparation.prepare(candidates, order: order, excluding: routed, access: access)
                return (prepared, prepared.request.flatMap {
                    ExternalOpenPreparation.splitBySecrecy($0, isSecret: SecretFolderStore.isSecretAppWide, access: access)
                })
            }
            guard !Task.isCancelled, let self else { return }
            let locale = self.preferences?.effectiveLocale ?? AppLanguage.currentLocale
            // 渡されたものが全部、先の回で回した本だった(まとめ直しで足すものが無い)。
            if prepared.request == nil, prepared.skipped == 0, !routed.isEmpty { return }
            guard var request = prepared.request else {
                // 本が 1 つも無い。開かずに、手前のウインドウに知らせる(起動した主ウインドウはそのままホームとして使う)。
                self.isLaunchingToOpenDocuments = false
                self.revealLaunchWindow()
                let message = candidates.count == 1
                    ? String(format: String(localized: "“%@” can’t be opened as a book.", language: locale),
                             candidates[0].lastPathComponent)
                    : String(localized: "None of the items can be opened as a book.", language: locale)
                self.noticeTarget?.postViewerNotice(message)
                return
            }
            // **シークレットフォルダの本とふつうの本が混ざっていたら、シークレットの本だけを回し、残りはふつうに開く**(2026-10-05 の
            // 実機確認。O-9 / R6-3 の直しは「種類ごとに分かれて届く」ことを前提にしていたが、フォルダ 2 冊と cbz 1 冊を一度に渡すと、
            // 先の回の下調べが終わる前に次の回が届いて先の回を取り消し、まとめ直した 3 冊の並びの先頭がシークレットの本だったので
            // **並びごと**回され、ふつうの本はシークレットウインドウの「次の本へ」の先にしか無かった)。回すのは「常にシークレット
            // ウインドウで開く」が回す場合だけ(回さないなら、並びはそのまま 1 つの要求として開く)。
            var takesFreshIntent = false
            if let secretSplit,
               BookWindowOpener.shouldOpenSecretBookPrivately(secretSplit.secret, opensPrivately: AppPreferences.isPrivateModeDefault) {
                self.runExternalOpen(secretSplit.secret, skipped: 0, locale: locale, intent: intent)
                request = secretSplit.other
                takesFreshIntent = true
            }
            // 残りを開く。シークレットの本を回したときは、回した側の「開く」が今ある窓の意図を進める(BookOpening.open の noteOpenRequest。
            // 回すのは privateRedirect の手前)ので、残りの意図は**回し終えた後に**取る ―― 回すのも残りもメニューの番人
            // (MenuBarMenuGate)を通して、届いた順に走らせる。
            let openRest: (@escaping @MainActor (BookOpening.Intent) -> Void) -> Void = { body in
                guard takesFreshIntent else { return body(intent) }
                MenuBarMenuGate.shared.run("AppDelegate.open-rest-\(UUID().uuidString)") {
                    body(BookOpening.beginOpenIntentForAnyWindow())
                }
            }
            // 先の回をもう開いたウインドウがあれば、そこで開き直す(上のコメント)。
            if let target = self.externalOpenGroup?.openedIn, target.hostWindow != nil {
                let rest = request
                openRest { target.opening.open(request: rest, intent: $0) }
                if prepared.skipped > 0 { target.postViewerNotice(BookOpening.skippedNotice(prepared.skipped, locale: locale)) }
                return
            }
            // 先の回が新しいタブ・ウインドウで開いた(環境設定「Finder から開いたとき」)なら、そのウインドウは開いた時点では
            // 手元に無い(SwiftUI が後から作る)。その本を読み込んだウインドウを少し待って探し、そこで開き直す(2026-09-27 の監査。
            // 以前はもう 1 枚タブ・ウインドウを開いて先の本が 2 つになるか、先の本と同じ本なら後の回の本が並びから落ちていた)。
            if let firstBookURL = self.externalOpenGroup?.openedInNewWindowBookURL {
                let isPrivate = AppPreferences.isPrivateModeDefault
                for _ in 0..<30 {
                    if let target = self.launchCoordinator?.openAppState(forBookAt: firstBookURL, isPrivate: isPrivate),
                       target.hostWindow != nil {
                        let rest = request
                        openRest { target.opening.open(request: rest, intent: $0) }
                        if prepared.skipped > 0 { target.postViewerNotice(BookOpening.skippedNotice(prepared.skipped, locale: locale)) }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                }
            }
            self.runExternalOpen(request, skipped: prepared.skipped, locale: locale, intent: takesFreshIntent ? nil : intent)
        }
    }

    /// `application(_:open:)` で 1 つにまとめる間隔(秒)。最初の回からこの間に届いた回をまとめる(上のコメントの実測: 起動済みで約 320ms)。
    private static let externalOpenMergeWindow: TimeInterval = 1.0

    /// まとめている最中の外部からの「開く」。
    private struct ExternalOpenGroup {
        var urls: [URL]
        var startedAt: Date
        /// 先の回を開いたウインドウ(まとめ直したものはここで開き直す)。
        weak var openedIn: AppState?
        /// 先の回を新しいタブ・ウインドウで開いたときの、その本(`openedIn` は取れない。まとめ直したものは、この本を読み込んだ
        /// ウインドウを探して開き直す)。
        var openedInNewWindowBookURL: URL?
        /// 先の回でシークレットウインドウへ回した本のパス(2026-10-04 の監査 O-9)。回した回は `openedIn` /
        /// `openedInNewWindowBookURL` を控えない ―― 以前は回した元の窓(本を出していない)を「先の回を開いたウインドウ」として
        /// 控え、まとめ直した並びをそこで開き直してまた回していた。新しい窓の回はノーマルの窓で探すので、回した先を見つけられずに
        /// 3 秒待っていた。まとめ直しはこれらを除いた残りを、ふつうの「開く」として開く。
        var routedPrivatelyPaths: Set<String> = []
    }
    private var externalOpenGroup: ExternalOpenGroup?
    private var externalOpenTask: Task<Void, Never>?

    /// StackNest が続けて渡している参照ファイルのうち直前に届いた本と、その時刻(openStackNestReferences)。
    private var stackNestHandoffBurst: (previousURL: URL, lastAt: Date)?

    /// StackNest から届いた参照ファイルを開く(2026-10-19、利用者の決定「案 B」)。
    ///
    /// ■ なぜほかの「開く」とまとめないか
    /// StackNest は書庫の窓で選んだ本を 1 冊ずつ外部ビューアへ渡す(`NSWorkspace.open` を 1 冊に 1 回。StackNest の AppState の
    /// `openInExternalViewerSyncing`)。ほかの「開く」と同じく 1 秒の間に届いた回をまとめると、先頭の 1 冊だけを開き、残りは
    /// 「次の本へ」の並びに入るだけになる。StackNest は渡してから 15 秒後に参照ファイルの鍵が使われたかを確かめ、使われていなければ
    /// 「qooViewer が本を読み込んでいません」と知らせるので(`viewerUseCheckDelay`)、並びの 2 冊目以降はその知らせが出ていた。
    /// StackNest の本には置き場所が無く、前後の本へは進めない(MangaBook.hasBrowsableLocation)ので、並びに入れても辿れない。
    /// そこで、届いた参照ファイルはどれもすぐ開く: 続けて届いたものの最初の 1 冊は、ほかの本と同じく環境設定「Finder から開いたとき」に
    /// 従い、その後 `externalOpenMergeWindow` の間に届いた 2 冊目以降は、直前の本のタブのすぐ右に新しいタブで開く(渡された順に並ぶ。
    /// 2026-10-19 の実機: 最初の本の右に入れると、新しいタブが毎回そのすぐ右に割り込み、1・3・2 の順になった)。同じ本がもう開いていれば、
    /// その窓を前へ出す(StackNest が新しい鍵で書き直していれば読み込み直す ―― reloadIfStackNestReferenceChanged)。
    private func openStackNestReferences(_ references: [URL]) {
        let locale = preferences?.effectiveLocale ?? AppLanguage.currentLocale
        for url in references {
            let now = Date()
            if let burst = stackNestHandoffBurst, now.timeIntervalSince(burst.lastAt) < Self.externalOpenMergeWindow {
                stackNestHandoffBurst = (url, now)
                openStackNestReferenceInNewTab(url, nextTo: burst.previousURL)
            } else {
                stackNestHandoffBurst = (url, now)
                runExternalOpen(BookOpenRequest(url), skipped: 0, locale: locale, intent: nil)
            }
        }
    }

    /// 2 冊目以降の参照ファイルを、直前の本のタブの右に新しいタブで開く。直前の本の窓は、その本が読み込まれるまで分からない(新しい窓・
    /// タブで開いたときは SwiftUI が後から作る)ので、少し待って探す(application(_:open:) の `openedInNewWindowBookURL` と同じ)。見つからなければ
    /// 手前の窓の隣、それも無ければ新しい窓。
    private func openStackNestReferenceInNewTab(_ url: URL, nextTo previousURL: URL) {
        let request = BookOpenRequest(url)
        let isPrivate = AppPreferences.isPrivateModeDefault
        Task { @MainActor [weak self] in
            var parent: AppState?
            for _ in 0..<30 {
                guard let self else { return }
                if let opened = self.launchCoordinator?.openAppState(forBookAt: previousURL, isPrivate: isPrivate), opened.hostWindow != nil {
                    parent = opened
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let fallback = self?.launchCoordinator?.frontmostContentAppState(matchingPrivacy: isPrivate)
            MenuBarMenuGate.shared.run("AppDelegate.open-\(UUID().uuidString)") { [weak self] in
                self?.openInNewWindowOrTab?(request, .newTab, parent ?? fallback, false)
            }
        }
    }

    /// 知らせを出す先(主ウインドウ、無ければ手前のウインドウ)。
    private var noticeTarget: AppState? {
        if let primary = launchCoordinator?.primaryAppState, primary.hostWindow != nil { return primary }
        return launchCoordinator?.frontmostContentAppState(matchingPrivacy: AppPreferences.isPrivateModeDefault)
    }

    /// 本を渡されて起動した直後で、まだその本を開いていないか(`applicationWillFinishLaunching` で立て、ふつうの起動なら
    /// `applicationDidFinishLaunching` で下ろす。本を渡されての起動では、最初の外部からの「開く」を済ませたときに下ろす)。
    ///
    /// ■ 本を渡されて起動したときの主ウインドウには本を開かない(2026-09-27、実測)
    /// その主ウインドウは SwiftUI が起動の「開く」を受けて作ったもの("main" の `.handlesExternalEvents` のコメント)で、起動から
    /// 0.3 秒ほど経ってからそこへ本を開くと、**以後そのウインドウのタイトルが一切変わらなくなる**ことがある(`.navigationTitle` の
    /// 値は変わっても NSWindow の title へ届かない。6 回中 5 回。ふつうに起動した主ウインドウでは起きない)。performExternalOpen の
    /// コメントにある「SwiftUI が勝手に作ったウインドウを使い回すと .navigationTitle の更新が反映されなくなる」と同じもの。
    /// 以前は、起動直後はたいてい NSWindow がまだ付いておらず新しい本のウインドウで開いていた(空の主ウインドウは後始末で閉じる)ので
    /// 目立たなかった。付いていた回だけ起きていた。そこで、このあいだは主ウインドウを使い回さず、必ず新しい本のウインドウで開く。
    private var isLaunchingToOpenDocuments = false

    /// 本を渡されての起動で、透明にしてある主ウインドウ(hideLaunchWindowWhenShown)。
    private var hiddenLaunchWindow: NSWindow?
    private var launchWindowObserverTokens: NotificationObserverTokens?

    /// 本を渡されての起動で、SwiftUI が作る主ウインドウ(ホーム)を、画面に出たその場で透明にする(2026-09-27、表示の切り替えの監査)。
    ///
    /// 本はその主ウインドウではなく新しい本のウインドウで開く(isLaunchingToOpenDocuments のコメント)ので、以前は**ホームのウインドウが
    /// 出て、約 0.35 秒後に同じ位置へ本のウインドウが重なり、さらに約 1.2 秒後に後ろのホームがフェードして消える**のが毎回見えていた
    /// (Finder のダブルクリック・Dock へのドロップでの起動。CGWindowList で実測)。主ウインドウは後始末(performExternalOpen の
    /// 末尾)で閉じるので、それまで見せなければよい。本が 1 冊も無かったとき(主ウインドウをホームとして使う)と、ふつうの起動と
    /// 分かったときは戻す。どこかで戻し損ねても、3 秒後に戻す。
    ///
    /// 透明にするのは、画面に出るとキーウインドウの知らせが同期で届くその場(BookWindowOpener.prepareNextNewWindowOnceShown と同じ)。
    /// 本のウインドウを開き始めたら(isLaunchingToOpenDocuments が下りたら)、後から来たウインドウは透明にしない。
    ///
    /// **どの起動でも透明にする**: 本を渡されての起動かは、主ウインドウが画面に出た後(`application(_:open:)` と
    /// `applicationDidFinishLaunching` の`launchIsDefaultUserInfoKey`)でしか分からない。`applicationWillFinishLaunching` では
    /// 起動の Apple Event がまだ取れない(`currentAppleEvent` が nil。実測)。ふつうの起動なら applicationDidFinishLaunching
    /// (画面に出る知らせの約 90ms 後。CGWindowList では、透明の間のウインドウは画面に載っていなかった)ですぐ戻す。
    private func hideLaunchWindowWhenShown() {
        let tokens = NotificationObserverTokens()
        launchWindowObserverTokens = tokens
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            tokens.add(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    // 起動時の警告(復旧の知らせなど)のアラート・パネルは主ウインドウではない。それを透明にすると、見えないモーダルの
                    // アラートでアプリが止まって見えた(2026-10-25 のハング・クラッシュの監査 A4-2)。主ウインドウになりうる窓だけを見る。
                    guard let self, let window = notification.object as? NSWindow,
                          BookWindowOpener.isContentWindowCandidate(window) else { return }
                    tokens.removeAll()
                    self.launchWindowObserverTokens = nil
                    guard self.isLaunchingToOpenDocuments else { return }
                    window.alphaValue = 0
                    self.hiddenLaunchWindow = window
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        MainActor.assumeIsolated { self?.revealLaunchWindow() }
                    }
                }
            })
        }
    }

    /// hideLaunchWindowWhenShown で透明にした主ウインドウを見えるように戻す(まだ透明にしていなければ、見張りをやめる)。
    private func revealLaunchWindow() {
        launchWindowObserverTokens?.removeAll()
        launchWindowObserverTokens = nil
        guard let window = hiddenLaunchWindow else { return }
        hiddenLaunchWindow = nil
        // 開くときのアニメーション(広がりながら出る)は透明の間に済んでしまうので、ふつうの起動でも主ウインドウはその場に現れる。
        // 前へ出し直して付け直す案は、閉じるアニメーションが走ってから出し直す形になり、かえって目立った(実測)。
        if window.alphaValue == 0 { window.alphaValue = 1 }
    }

    /// `application(_:open:)` の続き(下調べを終えてから)。
    /// - Parameter intent: 頼まれた時点の開く意図。nil なら、番人を通って走る時点で取る(シークレットの本を先に回した残り。
    ///   `application(_:open:)` の openRest のコメント)。
    private func runExternalOpen(_ request: BookOpenRequest, skipped: Int, locale: Locale, intent: BookOpening.Intent?) {
        // メニューバーのメニューが開いている間に外部(AppleScript・openコマンド等)から本を
        // 渡された場合は、メニューが閉じるまで保留する。ウインドウの再利用でも新規作成でも、
        // ウインドウタイトルの変更・ウインドウの生成・FocusedValueの変化を伴い、開いている
        // 最中のメニューの再構築(=macOS 26での描画崩れ/クラッシュの条件)を引き起こすため
        // (MenuBarMenuGateの型コメント参照)。Finderからの「開く」は、ユーザーがFinderへ
        // クリックした時点でこちらのメニューは閉じている(アプリの非アクティブ化で
        // MenuBarMenuGateが追跡を打ち切る)ため、実際に保留が働くのは自動化経由がほとんど。
        // キーを毎回変えるのは、保留中に複数の「開く」が届いても届いた順にすべて実行するため
        // (同じキーに重ねると最後の1件しか実行されない)。
        MenuBarMenuGate.shared.run("AppDelegate.open-\(UUID().uuidString)") { [weak self] in
            guard let self else { return }
            // 開く前に決める(開く窓は「シークレットモードで起動」の性質で選ばれる。performExternalOpen)。
            let routedPrivately = BookWindowOpener.shouldOpenSecretBookPrivately(
                request, opensPrivately: AppPreferences.isPrivateModeDefault)
            let target = self.performExternalOpen(request: request, intent: intent ?? BookOpening.beginOpenIntentForAnyWindow())
            if routedPrivately {
                // シークレットウインドウへ回した。まとめ直しの回はこの本を除いて、ふつうに開く(O-9。ExternalOpenGroup のコメント)。
                // 並びの本も控える(R6-3。回した先の窓がたどる)。
                self.externalOpenGroup?.routedPrivatelyPaths.formUnion(ExternalOpenPreparation.routedPaths(of: request))
            } else {
                // まとめ直しの回が同じウインドウで開き直せるように控える。
                self.externalOpenGroup?.openedIn = target
                if target == nil, request.urls.count == 1 { self.externalOpenGroup?.openedInNewWindowBookURL = request.urls[0] }
            }
            if skipped > 0 { target?.postViewerNotice(BookOpening.skippedNotice(skipped, locale: locale)) }
        }
    }

    /// application(_:open:)の本体(メニューバーのメニューが開いている間の保留を挟むため、
    /// 受け取りと実行を分けてある)。
    /// - Returns: 本を開いたウインドウ(新しいウインドウ・タブを作ったときは nil)。
    @discardableResult
    /// - Parameter intent: 頼まれた時点の開く意図(`application(_:open:)`)。今ある窓で開くとき、その窓でその後に別の本が頼まれて
    ///   いれば開かない(`BookOpening.open(request:intent:)`)。新しい窓・タブで開くときは使わない(競う相手が居ない)。
    private func performExternalOpen(request: BookOpenRequest, intent: BookOpening.Intent) -> AppState? {
        // バグ修正(ユーザー報告): primaryAppStateそのものの有無だけでなく、
        // その`hostWindow`が今も実際に存在するかも確認する。SwiftUIのWindowGroup(id:)の
        // 標準の状態復元は、ウインドウを閉じてもその中身(@StateObjectのappState)をすぐには
        // 解放しないことがあり、primaryAppState(weak var)が閉じられたウインドウを指したまま
        // 残ることがあった(この副作用は"main" WindowGroupで状態復元を無効化
        // 〈.restorationBehavior(.disabled)〉したことで解消済みだが、念のためhostWindowの
        // 有無でも確認しておく)。この状態で外部アプリ等からファイルが渡されると、以前は
        // ここでそのゾンビ状態のprimaryAppStateへ本を読み込んでしまい、読み込み自体は成功して
        // 履歴にも記録されるのに、それを表示するウインドウがどこにも無い(=ユーザーには
        // 何も起きなかったように見える)という不具合があった。
        //
        // 再利用してよいのは、環境設定「シークレットモードで起動」が求める性質と**一致する**
        // ウインドウだけである。主ウインドウの性質はそのウインドウが作られた時点で決まり、
        // 設定をあとから切り替えても変わらないため、両方向のずれが起こりうる:
        //   ・設定をONにした後、起動時に作られた通常の主ウインドウが残っている
        //     → 記録を残さないつもりの本が、記録の残るウインドウで開いてしまう
        //   ・設定をOFFにした後、シークレットの主ウインドウが残っている
        //     → 記録されるつもりの本が、何も残らないウインドウで開いてしまう
        // 一致しなければここでは見送り、下の分岐(同じ基準で探し直す)へ委ねる。
        let opensPrivately = AppPreferences.isPrivateModeDefault
        // 本を渡されて起動した直後は、主ウインドウも手前のウインドウも使い回さない(isLaunchingToOpenDocuments のコメント)。
        let reusesWindows = !isLaunchingToOpenDocuments
        isLaunchingToOpenDocuments = false
        if reusesWindows, let primaryAppState = launchCoordinator?.primaryAppState,
           primaryAppState.hostWindow != nil,
           primaryAppState.isPrivateWindow == opensPrivately {
            return openInPrimaryWindow(request, primaryAppState: primaryAppState, intent: intent)
        }
        // バグ修正(ユーザー報告): primaryAppStateが上の条件を満たさない場合でも、実際に
        // 本を表示している別のコンテンツウインドウがどこかに開いていれば、それを再利用する。
        // (以前はここでも「主ウインドウが無い」と即断して新しい「book」ウインドウを作って
        // いたため、たとえば「StackNestから本Aを開く→StackNestから本Bを開く」のように、
        // 本Aのウインドウが確かに存在するにもかかわらず、primaryAppStateがまだ本Aのウインドウを
        // 指していない(下のコメント参照)ことがあり、本Bが本Aとは別の新しいウインドウで
        // 開いてしまう不具合があった。)
        // 性質が一致するウインドウだけを候補にする(すぐ上の主ウインドウの判定と同じ基準。
        // LaunchCoordinator.frontmostContentAppState(matchingPrivacy:)参照)。
        if reusesWindows, let target = launchCoordinator?.frontmostContentAppState(matchingPrivacy: opensPrivately) {
            return openInPrimaryWindow(request, primaryAppState: target, intent: intent)
        }

        // 再利用できる既存のmainウインドウが無い状態。「新しいウインドウ/タブで開く」と同じ経路
        // (openInNewWindowOrTab、実体はBookWindowOpener.open)で、自前で新しい「book」ウインドウを
        // 開く。このウインドウは主ウインドウの役割を引き継ぐため、actsAsPrimaryWindow: trueを
        // 渡す(BookWindowOpener.openのドキュメントコメント参照。前回終了時の位置・サイズが
        // 正しく復元されるようにするため)。
        //
        // バグ修正(ユーザー報告): 以前はここで、AppKit/SwiftUIが外部アプリからの「開く」呼び出し
        // の前後で自動生成することがある空の"main"ウインドウ(原因不明の既知の挙動)の出現を
        // 少し待ち、それが見つかればそちらを主ウインドウとしてそのまま再利用する設計を試みた。
        // しかし、SwiftUIの"main" WindowGroupはウインドウを閉じてもその中身
        // (@StateObjectのappState)が実機で解放されないことがある(Apple公式フォーラムでも
        // "Settings"シーンについて同種の未解決issueが報告されている: FB21393010 参照)ため、
        // 閉じたはずの古いウインドウがNSApp.windows上に残ったまま、この空ウインドウ待ちの
        // 仕組みで新しく現れた別のウインドウを主ウインドウとして扱おうとすると、SwiftUI側の
        // 内部状態が混乱し、.navigationTitleの更新やそもそも本の表示自体が反映されなくなる、
        // というより深刻な不具合が実機で確認された。空ウインドウを待たず、常に自前で新しい
        // 「book」ウインドウを開く方が安全なため、この設計は採用していない。
        //
        // なお、この時点でのprimaryAppState(nilの可能性もある)を、この直後に開くbookウインドウ
        // 自身と取り違えないよう先に捕まえておく。BookWindowOpener.open(actsAsPrimaryWindow: true)
        // 側で、開いたbookウインドウ自身をlaunchCoordinator.primaryAppStateへ設定し直す処理が
        // 走るため(位置・サイズの記憶を有効にするため。adoptAsPrimaryWindow参照)、下の後始末を
        // 呼び出し後のprimaryAppStateから判定してしまうと、常にそのbookウインドウ自身を「空の
        // 余分なウインドウ」と誤認してしまう。
        let suspectBeforeOpen = launchCoordinator?.primaryAppState
        openInNewWindowOrTab?(request, .newWindow, nil, true)

        // AppKit/SwiftUIが既定動作として空のmainウインドウを自動生成する挙動は、各Sceneに
        // `.handlesExternalEvents(matching: [])`を付けたことで実機では起こらなくなった
        // ("main" WindowGroupのコメント参照)が、以下の後始末は保険として残している
        // (以前は空ウインドウが一瞬表示されてから閉じられるのが見えていた)。この時点では「再利用できる
        // mainウインドウが無かった」ことが確定しているため、上で捕まえたsuspectBeforeOpenが
        // 空のまま(currentBook == nil)残っていれば、それはこの一連の処理の中でAppKitが勝手に
        // 作った余分なウインドウだと判断してよい。ただし、本の読み込みに時間がかかっている
        // 場合に唯一残っているウインドウまで閉じてしまわないよう、閉じる前に他に表示中の
        // ウインドウが実在することを確認する。
        // 本を渡されての起動なら、この主ウインドウは透明にしてある(hideLaunchWindowWhenShown)ので、閉じるまで見えない。
        //
        // **閉じてよいのは、本を渡されての起動で透明にしてある主ウインドウ(hiddenLaunchWindow)だけ**(2026-09-27 の監査)。
        // 以前は「空のまま残っている主ウインドウ」なら何でも閉じたので、使い回せなかった理由が「シークレットモードで起動」の
        // 設定を後から切り替えたこと(主ウインドウの性質と合わない)だったときに、利用者がホームとして使っていたウインドウまで
        // 閉じていた。
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let suspect = suspectBeforeOpen,
                  suspect.currentBook == nil,
                  let suspectWindow = suspect.hostWindow,
                  let self, self.hiddenLaunchWindow === suspectWindow else { return }
            guard NSApp.windows.contains(where: { $0 !== suspectWindow && $0.isVisible }) else { return }
            suspectWindow.close()
            self.hiddenLaunchWindow = nil
        }
        return nil
    }

    /// application(_:open:)から、実際に存在が確認できているprimaryAppStateへURLを開く処理。
    /// - Returns: 本を開いたウインドウ(新しいタブ・ウインドウを作ったときは nil)。
    private func openInPrimaryWindow(
        _ request: BookOpenRequest, primaryAppState: AppState, intent: BookOpening.Intent
    ) -> AppState? {
        // ウインドウがDockに最小化された状態のままFinderから本を開くと、以前はウインドウの
        // 中身(表示中の本)だけが差し替わり、ウインドウ自体はDockに最小化されたまま
        // ユーザーの目に触れない、という不具合があった。Finderからの「開く」はOS側が
        // アプリ自体をアクティブにしてくれるが、最小化されたウインドウはアプリのアクティブ化
        // だけでは自動的に元に戻らない(Dockのアイコンをクリックしたときと同様、明示的な
        // 復元操作が必要)。対象ウインドウが最小化されている場合は、ここでdeminiaturize(_:)を
        // 呼んで明示的に復元する(Dockアイコンをクリックしたときと同じAPIのため、復元後に
        // そのウインドウが前面・キーウインドウになる挙動もあわせて期待できる)。
        if let hostWindow = primaryAppState.hostWindow, hostWindow.isMiniaturized {
            hostWindow.deminiaturize(nil)
        }

        // タブの追加先は、その時点でのNSApp.keyWindow(Finderから開いた直後は、まだ本来のウインドウがキーウインドウになっていない
        // ことがあり、不確実)ではなく、「本を開いていると確認したAppStateそのもの」のウインドウ。
        let openedHere = BookWindowOpener.openFollowing(
            preferences?.finderOpenBehavior ?? .replaceCurrentBook, request, in: primaryAppState, intent: intent
        ) { destination in
            openInNewWindowOrTab?(request, destination, primaryAppState, false)
        }
        return openedHere ? primaryAppState : nil
    }

    /// 環境設定の「すべてのウインドウを閉じたときにqooViewerを終了する」がONのときだけ、
    /// 最後のウインドウ(実寸表示や環境設定ウインドウも含む)が閉じられたタイミングで終了する。
    /// OFFのとき(既定)は、macOSの標準的な挙動どおりウインドウを閉じてもDockに常駐したままになる。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        preferences?.quitWhenLastWindowClosed ?? false
    }

    /// 終了の確認のアラートを出している間か。
    private var isAskingToQuit = false

    /// 走っている作業(ファイルブラウザの操作・書き出し・保存データの読み込み。`RunningWorkRegistry`)があれば、終了する前に
    /// 尋ねる(2026-09-26。macOSの標準)。以前は⌘Qで確認なしに終わり、コピー・圧縮・書き出しが途中で切れた。
    ///
    /// 既定のボタン(Return)とEscは**終了しない**(取り返しのつかない側を既定にしない。起動時の保存データの警告と同じ)。
    /// ウインドウが1枚も無いこともある(最後のウインドウを閉じて終了する設定)ので、シートではなくアプリモーダルで出す。
    ///
    /// 終える前に、StackNest へ送っていない読書位置を最長 2 秒だけ待って送る(部品の `flushAllBlocking`。⌘Q は SwiftUI の
    /// onDisappear を通らないので、ここで送る)。`.terminateLater` は使わない: 終了がメインキューの仕事の中から頼まれると、返事を
    /// 待つ間にメインキューが回らず、アプリが止まったまま終わらなかった(terminateAfterFlushingStackNestProgress のコメント)。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 確認のアラートが開いている間の再入は取り消す(先のアラートの答えで決まる)。
        if isAskingToQuit { return .terminateCancel }
        guard RunningWorkRegistry.shared.hasRunningWork else { return terminateAfterFlushingStackNestProgress() }
        let locale = preferences?.effectiveLocale ?? AppLanguage.currentLocale
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit while work is in progress?", language: locale)
        alert.informativeText = String(localized: "Copying or exporting stops partway.", language: locale)
        // 途中で止める操作の作法: 右に赤い「終了」(既定なし)、左の「キャンセル」が Esc(docs/09)。
        let quitButton = alert.addButton(withTitle: String(localized: "Quit", language: locale))
        quitButton.hasDestructiveAction = true
        quitButton.keyEquivalent = ""
        let cancelButton = alert.addButton(withTitle: String(localized: "Cancel", language: locale))
        cancelButton.keyEquivalent = "\u{1b}"
        isAskingToQuit = true
        defer { isAskingToQuit = false }
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        return terminateAfterFlushingStackNestProgress()
    }

    /// StackNest へ送っていない読書位置を送り(最長 2 秒。無ければ待たない)、終了する。
    ///
    /// 部品の `StackNestProgressRegistry.flushAllBlocking` を使う(部品 0.2.0。送信はメインスレッドの外で走り、ここはメインで待つ)。
    /// 2026-10-18 の最初の案は部品 0.1.0 の `flushAll` と `.terminateLater` で、`flushAll` は書き戻しの役(MainActor)とメインキューの
    /// 時計で進むので、終了がメインキューの仕事の中から頼まれる(`Task { @MainActor }`・`DispatchQueue.main.async` の中の
    /// `NSApp.terminate`。スライドショーの末尾・マウスの割り当ての「終了」・保存データの削除の後の終了・Debug の制御口の quit)と、
    /// AppKit の終了待ちの入れ子のループの間はメインキューが回らず、返事が来ないまま**アプリが永久に止まった**(実測)。その後は
    /// アプリ側の送り切り(StackNestQuitFlush)で避け、部品へ PR を出して 0.2.0 に入った。部品の形は、飛んでいる送信を送り直さずに
    /// 終わりを待ってから止まっているページを送る(古い位置が新しい位置の後に届かない)、閉じた直後の本の送信も役が生きている間は待つ。
    private func terminateAfterFlushingStackNestProgress() -> NSApplication.TerminateReply {
        StackNestProgressRegistry.shared.flushAllBlocking(timeout: .seconds(2))
        return .terminateNow
    }

    /// 正常終了時に、この起動が作った一時ファイル(入れ子の書庫の展開物)を消す。
    ///
    /// 本を開いたまま終了すると、本の解放(deinit)による個別削除は走らない。以前はこれが
    /// 原因で、終了のたびに展開した書庫が`tmp/`に溜まり続けていた(TemporaryFileStoreの
    /// 型コメント参照)。ここで消すのは自分の起動ぶんだけ。メインの外で消し、メインは上限付きで
    /// 終わりを待つ(QooViewerApp.cleanUpAtTermination)。
    func applicationWillTerminate(_ notification: Notification) {
        // 窓口の実行者に残った書き込みを保存してから終わる(段 8。保存はメインの外で進むので、送ったままでは終了に間に合わないことがある。
        // 段 7 まではメインのコンテキストの自動保存が書いた後のメインの仕事で保存していて、ここで残っている物は無かった)。
        // 終了の時に書く所(インスペクタの書きかけのメタデータ)にも、待つ前に書かせる(`Records.willFinishWritesNotification`)。
        records?.finishWritesBeforeTermination()
        // この起動の一時ファイルと、環境設定「リセット」の「すべて削除」の予約があれば実ファイルを消す
        // (QooViewerApp.pendingStoreResetDefaultsKey・cleanUpAtTermination のコメント参照)。
        QooViewerApp.cleanUpAtTermination()
    }
}

/// Fileメニューの標準「閉じる」(Cmd+W)、およびウインドウ左上の赤い閉じるボタンの、
/// どちらでもウインドウ自体を閉じるようにするためのウインドウデリゲート。
/// 以前はCmd+W/「閉じる」実行時に本だけを閉じてWelcome画面に戻す(ウインドウ自体は閉じない)
/// 動作にしていたが、「Cmd+Wはウインドウを閉じるようにしてほしい」という要望を受けて、
/// 本が開いている場合はcloseBook()で読書状態を保存だけしてから、実際にウインドウを閉じる
/// (=trueを返す)ように変更した。
///
/// ウインドウ左上の赤い閉じるボタンは、標準では既定でperformClose:を呼び、これも
/// windowShouldCloseを経由するため、今はCmd+Wと同じ経路で問題なくウインドウを閉じられるが、
/// 以前「赤いボタンは常にウインドウを閉じる」という個別の要望に対応するために用意した
/// forceCloseWindow(_:)への差し替え(ViewerView.swiftのsetUpWindowObservers参照)は
/// そのまま残してある(windowShouldCloseを経由しない、より直接的な経路。動作に矛盾はない)。
///
/// SwiftUI/AppKitはWindowGroupが管理するウインドウに対して、タブ管理や状態復元などのために
/// 既に何らかのデリゲートを設定していることがある。それを丸ごと上書きしてしまうと、
/// それらの機能が壊れる可能性があるため、windowShouldClose以外のすべてのメソッド呼び出しは
/// (responds(to:)/forwardingTarget(for:)を使い)元のデリゲートへそのまま転送する。
@MainActor
final class BookClosingWindowDelegate: NSObject, NSWindowDelegate {
    weak var appState: AppState?
    /// バグ修正(ユーザー報告): 以前はweak varだった。window.delegateにこのインスタンスを
    /// 設定した時点で、SwiftUI/AppKitが元々設定していたデリゲート(タブ管理・状態復元用)を
    /// 他に誰も強参照しなくなることがあり、その場合、weak参照だったこのoriginalDelegateは
    /// 即座にnilへ戻ってしまう。すると、windowShouldClose以外のメソッド(windowDidBecomeKey:
    /// など、責任を持たず単に転送するだけのつもりだったもの)がresponds(to:)/
    /// forwardingTarget(for:)経由で正しく転送されず、"unrecognized selector"例外が発生して
    /// いた(実機で確認済み。特にapplication(_:open:)から新しいウインドウのmakeKeyAndOrderFront
    /// を早いタイミングで明示的に呼ぶ経路で顕在化した)。転送を維持するため、このデリゲートが
    /// 生きている間は元のデリゲートも強参照で生かしておく。
    var originalDelegate: NSWindowDelegate?
    /// 赤い閉じるボタンのforceCloseWindow(_:)から、直接閉じる対象のウインドウ。
    weak var window: NSWindow?
    /// 複数タブ確認ダイアログのON/OFF設定・表示言語を参照するため。
    weak var preferences: AppPreferences?

    /// 本のウインドウに、閉じる経路の差し替え(このデリゲートと赤い閉じるボタンの target/action)を付ける。付いていれば参照先だけ
    /// 今のものへ差し替える。
    ///
    /// **付けるのはウインドウができた時点**(ContentView の WindowAccessor。2026-09-27、監査
    /// docs/plans/macos-conventions-audit-2026-09-26.md の 12)。以前は本を開いたとき(ViewerView.setUpWindowObservers)だけ付けていたので、
    /// 本を一度も開いていないタブ(ホームだけのタブ・⌘T で足したタブ)が前面だと、赤い閉じるボタンが AppKit の既定の閉じ方になり、
    /// 確認なしにそのタブ 1 枚だけを閉じていた ―― 同じウインドウでも、前面のタブが本を開いたことがあるかで結果が変わった。
    /// ViewerView も本を開くたびに呼ぶ(参照先の差し替え。付いていなければここで付く)。
    ///
    /// 既に何らかのデリゲートが設定されている場合(SwiftUI/AppKitがタブ管理や状態復元のために設定して
    /// いることがある)は、windowShouldClose以外のメソッドをすべてそちらへ転送するので、
    /// 既存の機能を壊さない。
    ///
    /// バグ修正: 以前は(ViewerView の`@State`が nil かどうかだけで)判定していた。しかしViewerViewは
    /// ContentView側の`.id(book.id)`により本を切り替えるたびに作り直され、@Stateも毎回nilから始まるため、
    /// 同じウインドウで本を切り替えるたびに新しいデリゲートを被せてしまい、originalDelegate(強参照)のチェーンが
    /// 1段ずつ際限なく伸びていた。AppKitはresponds(to:)/forwardingTarget(for:)を高頻度で
    /// 呼ぶため、伸びた段数がそのまま無駄なコストになる。既に自前のデリゲートが付いている
    /// ウインドウでは、それを再利用して参照先だけ差し替える。
    ///
    /// ウインドウ左上の赤い閉じるボタンは、標準では windowShouldClose を経由してしまい
    /// (「本だけ閉じる」動作が優先されてしまう)、常にウインドウ自体を閉じてほしいという
    /// 要望と食い違う。そのため、このボタンのtarget/actionだけを直接差し替えて、
    /// windowShouldCloseを経由しない専用のforceCloseWindow(_:)を呼ぶようにする。
    /// Cmd+W(File>閉じる=performClose)もこの差し替え先へ来るので、差し替え先の
    /// closeButtonClicked(_:)が「本物のクリックか」を見分け、Cmd+Wはタブ1枚だけにする。
    @discardableResult
    static func install(
        on window: NSWindow, appState: AppState, preferences: AppPreferences?
    ) -> BookClosingWindowDelegate {
        let delegate: BookClosingWindowDelegate
        if let existing = window.delegate as? BookClosingWindowDelegate {
            delegate = existing
        } else {
            delegate = BookClosingWindowDelegate()
            delegate.originalDelegate = window.delegate
            window.delegate = delegate
        }
        delegate.appState = appState
        delegate.window = window
        delegate.preferences = preferences
        // 所有権はウインドウ自身へ(retain(by:)のコメント参照。ViewerView の@Stateだけが持っていると、本を閉じたあと
        // デリゲートごと解放されて、赤い閉じるボタンがシートのあとグレーのままになる)。
        delegate.retain(by: window)
        if let closeButton = window.standardWindowButton(.closeButton) {
            closeButton.target = delegate
            closeButton.action = #selector(closeButtonClicked(_:))
        }
        return delegate
    }

    /// このデリゲートを`window`自身に持たせる(関連オブジェクト)。NSWindow.delegateも赤い閉じる
    /// ボタンのtargetも弱参照なので、誰かが強参照していないと解放される。
    ///
    /// ■ なぜウインドウに持たせるのか
    /// バグ修正(ユーザー報告 2026-09-09): 最初はViewerViewの@Stateだけが強参照していた。
    /// 本を閉じてウェルカム画面へ戻ったあとSwiftUIが古いViewerViewの@Stateを手放した時点
    /// (手放すタイミングは一定しない ―― コレクションへ入るなどでContentView以下が組み替わった
    /// ときに起きることを実測)でデリゲートが解放され、閉じるボタンは「target=nil・
    /// action=forceCloseWindow:」になる。AppKitはシートが終わるとき、閉じるボタンをactionの
    /// 送り先が見つかるかで再検証する(単体のAppKitで実測: 既定のtargetなら再び有効、生きた独自
    /// targetならシート中も無効にならない、target=nilなら**シートが終わっても無効のまま**で、
    /// タイトル変更・キー状態の変化・スタイルマスク変更・ツールバー差し替え・contentView差し替えの
    /// どれでも戻らない)。これが「コレクションの作成やメタデータ編集のシートを閉じると、赤い閉じる
    /// ボタンがたまにグレーのままになる」正体で、次に本を開いてtargetが入れ直されるまで戻らなかった。
    /// 同時に、originalDelegate(SwiftUIがタブ管理・状態復元のために付けたデリゲート)もこの
    /// デリゲートだけが強参照しているので、ウインドウのデリゲートごと失われていた。
    ///
    /// 次に所有者をAppState(1ウインドウに1つ)にしたが、**監査で循環の恐れを指摘された**
    /// (2026-09-13): このデリゲートはoriginalDelegateを強参照するので、SwiftUIのデリゲートが
    /// ウインドウを強参照していると「ウインドウ → ホスティングビュー → AppState → このデリゲート →
    /// originalDelegate → ウインドウ」が輪になり、閉じたウインドウもAppStateも解放されない
    /// (AppState.deinitが解放するセキュリティスコープ付きアクセスごと残る)。SwiftUIの内部の
    /// 持ち方はコードからは確かめられないので、輪ができない持ち方にした: ウインドウに持たせれば
    /// 輪の中にAppStateは入らず、デリゲートの寿命はちょうどウインドウの寿命になる。
    ///
    /// これだけでは閉じたウインドウは解放されなかった(実測 2026-09-13)。真因はボタン・メニューの
    /// 閉包がViewerViewの写しを捕まえていたことで、ViewerActionRelay(ViewerView.swift)で
    /// 直した。このデリゲートの側は、閉じるときにoriginalDelegateも手放す(windowWillClose)。
    func retain(by window: NSWindow) {
        objc_setAssociatedObject(
            window, &Self.associationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
    }

    nonisolated(unsafe) private static var associationKey: UInt8 = 0

    /// 閉じるウインドウから、このデリゲートを手放させる(retain(by:)の対)。
    ///
    /// ウインドウに持たせたままだと、今度はSwiftUIのデリゲートがウインドウを強参照していた
    /// 場合に「ウインドウ → このデリゲート → originalDelegate → ウインドウ」の輪が残る。閉じた
    /// 後のウインドウにデリゲートは要らないので、ここで輪を切る。**この呼び出しの最中に自分を
    /// 解放しない**よう、手放すのは1拍おいてから。
    ///
    /// NSWindowDelegateのメソッドを実装したので、responds(to:)の自動の転送には乗らなくなる。
    /// 元のデリゲートへは自分で渡す。
    func windowWillClose(_ notification: Notification) {
        originalDelegate?.windowWillClose?(notification)
        guard let closing = notification.object as? NSWindow else { return }
        Task { @MainActor in
            // SwiftUIのデリゲート(AppKitWindowController)は自分のウインドウを強参照する。
            // 持ったままだと「ウインドウ → このデリゲート → originalDelegate → ウインドウ」の
            // 輪が残るので、閉じた後は手放す(実測 2026-09-13)。
            self.originalDelegate = nil
            objc_setAssociatedObject(
                closing, &Self.associationKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }

    /// Cmd+W(File>閉じる/タブを閉じる。closeButtonClicked(_:)→closeTab()経由)・タブバー自身の×ボタンで
    /// タブ1枚を閉じるときに通る。複数タブの確認は行わない(タブ1枚しか閉じないため)。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 本が開いている場合は、ウインドウを閉じる前に読書状態(最後に表示していたページなど)
        // を保存しておく(closeBook()の副作用)。ウインドウ自体は常に閉じる(true)。
        if let appState, appState.currentBook != nil {
            appState.opening.closeBook()
        }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }

    /// 赤い閉じるボタンの差し替え先のアクション(ViewerView.setUpWindowObservers参照)。
    ///
    /// **Cmd+W(File>閉じる)もここへ来る。** File>閉じるは`performClose:`で、NSWindow.performClose(_:)は
    /// 「閉じるボタンを押したのと同じ」振る舞い(閉じるボタンのperformClick)なので、差し替えた
    /// actionがそのまま呼ばれる(2026-09-26、AppKit単体の実測。senderはどちらも閉じるボタン)。
    /// それまではCmd+Wでもタブがすべて閉じ、複数タブの確認が出ていた(コメント上は「Cmd+Wは
    /// windowShouldCloseを通ってタブ1枚だけ」のつもりだった)。macOSの標準どおり Cmd+W は
    /// タブ1枚だけにする(ユーザーの指示)ため、ここで見分ける:
    /// - いま処理中のイベントが、このウインドウの閉じるボタンの上での左クリック → 赤いボタン →
    ///   `forceCloseWindow`(タブすべて、確認あり)
    /// - それ以外(Cmd+Wのキー入力、メニューのクリック=イベントはメニューのウインドウのもの、
    ///   イベント無しのperformClose)→ `closeTab()`(このタブだけ、確認なし)
    ///
    /// アクセシビリティ操作(AXPress)で閉じるボタンを押した場合も、クリックのイベントが無いので
    /// タブ1枚だけになる。
    @objc func closeButtonClicked(_ sender: Any?) {
        guard let window else { return }
        if Self.isMouseClick(onCloseButtonOf: window, event: NSApp.currentEvent) {
            forceCloseWindow(sender)
        } else {
            closeTab()
        }
    }

    /// `event`が`window`の閉じるボタンの上での左クリックか。
    static func isMouseClick(onCloseButtonOf window: NSWindow, event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseDown || event.type == .leftMouseUp,
              event.window === window,
              let closeButton = window.standardWindowButton(.closeButton)
        else { return false }
        return closeButton.bounds.contains(closeButton.convert(event.locationInWindow, from: nil))
    }

    /// このタブ(=このNSWindow)1枚だけを確認なしで閉じる。performClose(_:)と同じく
    /// windowShouldCloseを通してから(本を閉じる後始末もそこ)。performClose自体は閉じるボタンの
    /// 差し替え先(=ここ)へ戻ってくるので使えない。
    func closeTab() {
        guard let window else { return }
        guard window.attachedSheet == nil else {
            UserFeedback.beep()
            return
        }
        if windowShouldClose(window) {
            window.close()
        }
    }

    /// 赤い閉じるボタン(closeButtonClicked(_:)経由)、および「ウインドウを閉じる」メニュー項目
    /// (AppKitがタブのあるときに足す項目。TabbedWindowCloseMenuRouter参照)・ViewerAction.closeWindow
    /// 専用のアクション。windowShouldCloseを経由せず、常にウインドウ自体を直接閉じる
    /// (複数タブの確認はここで行う)。
    ///
    /// 確認ダイアログの文言(「複数のタブが開いていますが、本当に閉じてもよろしいですか？」)は
    /// ウインドウ全体を閉じることを前提にしているため、window自身だけでなく、同じタブグループに
    /// 属する他のタブもすべて閉じる。window.tabGroup?.windows を先に配列として取り出してから
    /// 1つずつ閉じているのは、closeするたびにtabGroup.windowsの中身がその場で変化するため、
    /// 反復中に元の配列を直接ループするとタブを閉じ漏らす(あるいは配列が変化して不定な動作になる)
    /// おそれがあるのを避けるため。
    @objc func forceCloseWindow(_ sender: Any?) {
        guard let window else { return }
        Self.confirmCloseIfMultipleTabs(for: window, preferences: preferences) { [weak self] in
            self?.closeAllTabs()
        }
    }

    /// `forceCloseWindow(_:)`の確認の後。タブの顔ぶれは確認のシートの間に変わりうるので、閉じる時点で取り直す。
    private func closeAllTabs() {
        guard let window else { return }
        let windowsToClose = window.tabGroup?.windows ?? [window]
        for windowToClose in windowsToClose {
            // 本を閉じてから(windowShouldCloseと同じ)。close()はwindowShouldCloseを通らないので、
            // ここで呼ばないと読書状態の保存とセキュリティスコープ付きアクセスの解放が
            // AppStateのdeinit任せになる ―― そのAppStateはウインドウを閉じた後も
            // SwiftUIのfocusedValuesに掴まれて解放されない(実測 2026-09-13。
            // docs/13-history-and-known-limitations.md)ので、アクセスが開いたままになっていた。
            if let closingAppState = (windowToClose.delegate as? BookClosingWindowDelegate)?.appState,
               closingAppState.currentBook != nil {
                closingAppState.opening.closeBook()
            }
            windowToClose.close()
        }
    }

    /// ファイルメニューの「ウインドウを閉じる」⇧⌘W(TabbedWindowCloseMenuRouter)の中身。`window`のタブをすべて閉じる。
    ///
    /// 本のウインドウには BookClosingWindowDelegate が付いているので、赤い閉じるボタンと同じ forceCloseWindow(_:) を通す
    /// (2026-09-27 からはウインドウができた時点で付く。それまでは本を一度も開いていないタブには付いていなかった)。付いていない
    /// ウインドウ(念のための予備)でも、同じ確認のあとタブをすべて閉じる。
    /// 各タブはperformCloseで、それぞれのwindowShouldCloseを通す(デリゲートの付いたタブはcloseButtonClicked → closeTab())。
    /// (2026-09-26 までは「ウインドウ」メニューの自前の項目の中身だった。)
    static func closeWindowWithAllTabs(_ window: NSWindow, preferences: AppPreferences?) {
        if let delegate = window.delegate as? BookClosingWindowDelegate {
            delegate.forceCloseWindow(nil)
            return
        }
        confirmCloseIfMultipleTabs(for: window, preferences: preferences) { [weak window] in
            guard let window else { return }
            for tab in window.tabGroup?.windows ?? [window] {
                tab.performClose(nil)
            }
        }
    }

    /// window(赤い閉じるボタンまたは「ウインドウを閉じる」メニューで閉じようとしているウインドウ)
    /// が複数のタブを開いているときは、環境設定の「複数のタブが開いているウインドウを閉じるときに
    /// 確認する」がONの場合に限り、本当に閉じてよいか確認するダイアログを表示し、「ウインドウを閉じる」なら
    /// `close`を呼ぶ。設定がOFF、またはタブが1つ以下のときは確認なしで`close`を呼ぶ。
    ///
    /// 確認はこのウインドウのシート(2026-09-27。Safari と同じ。監査 docs/plans/macos-conventions-audit-2026-09-26.md の 10)。
    /// 以前は`runModal()`のアプリモーダルで、答えるまでほかのウインドウも止まっていた。シートが既に出ていれば
    /// (確認の最中に赤いボタン・⇧⌘W をもう一度)何もしない ―― 2 つ目を重ねると、1 つ目に答えた後にもう一度尋ねることになる。
    ///
    /// Cmd+Wとタブバー自身の×ボタンはタブ1枚しか閉じないので、この確認は出ない
    /// (closeButtonClicked(_:)参照)。
    static func confirmCloseIfMultipleTabs(
        for window: NSWindow, preferences: AppPreferences?, then close: @escaping () -> Void
    ) {
        guard preferences?.confirmBeforeClosingMultipleTabsWindow ?? true else { return close() }
        let tabCount = window.tabGroup?.windows.count ?? 1
        guard tabCount > 1 else { return close() }
        guard window.attachedSheet == nil else {
            UserFeedback.beep()
            return
        }

        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Close this window and all of its tabs?", language: locale)
        alert.addButton(withTitle: String(localized: "Close Window", language: locale))
        alert.addButton(withTitle: String(localized: "Cancel", language: locale))
        WindowSheet.begin(alert, for: window) { response in
            if response == .alertFirstButtonReturn { close() }
        }
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if super.responds(to: aSelector) {
            return nil
        }
        return originalDelegate
    }
}
