import Foundation
import CoreGraphics
import SwiftData
import Combine
import os
import StackNestViewerKit

/// 見開き表示の1コマ分の表示内容(実画像 or 空白)。ViewerView.pageAreaが、EPUB Reading
/// Systems 3.3 6.1.4節の「page-spread-left/rightの指定は、相方が見つからない場合でも
/// 空白ページを挿入してでも尊重しなければならない(MUST)」という挙動を再現するために使う
/// (ViewerViewModel.currentSoleImageForcedSpreadPositionのコメント参照)。
enum SpreadPageSlot {
    case image(CGImage)
    case blank

    /// 幾何の計算(PageAreaLayout)へ渡す形。あちらは画像そのものを必要とせず寸法だけで決まる。
    var layoutSlot: PageAreaLayout.Slot {
        switch self {
        case .image(let image): return .image(CGSize(width: image.width, height: image.height))
        case .blank: return .blank
        }
    }
}

/// ビューワー画面(ページ表示)の状態を管理する ViewModel。
/// ページ送り、見開き/単ページの切り替え、読み方向の切り替え、表示スケーリングモード、
/// ブックマーク、スライドショーを担当する。
/// 実際の画像読み込み・デコード・キャッシュ・先読みは PageLoader(actor)に委譲し、
/// ここでは「今どのページを表示すべきか」という状態管理と、SwiftUIへの反映に専念する。
/// 本ごとの読書状態(最後に読んだページ・表示モード・読み方向・表示スケーリング)はSwiftDataで永続化する。
@MainActor
final class ViewerViewModel: ObservableObject {
    /// @Publishedなのは、除外(非表示)・並べ替えの変更(reloadLayoutData参照)をViewerView/
    /// ProgressBarViewが直接読んでいるbook.pages/book.titleなどへ即座に反映するため。
    @Published private(set) var book: MangaBook
    /// この本を開いたときの、除外・並べ替え適用前の生のページ一覧(BookLoaderがそのまま返した
    /// 順序)。reloadLayoutDataが、DB由来の設定(pageOrderOverride・excluded)が変わるたびに、
    /// ここから都度book.pagesを再構築し直すために保持する(book.pages自体は既に絞り込まれた
    /// 後の配列のため、一度除外したページを後から復元する、といった操作の元データにはできない)。
    private let rawPages: [PageRef]

    /// ページが変わったら、ピンチ拡大は必ず解除する(pinchZoomFactor参照)。ページ送り・
    /// ジャンプ・ブックマークへの移動・スライドショー・ループ折り返し・隣の本への移動は、
    /// 経路こそ違えど最終的にはすべてこのcurrentIndexの更新に集約されるため、ここ1か所で
    /// 受けておけば取りこぼしが無い(個々の呼び出し側に解除を書き足して回る必要がない)。
    @Published var currentIndex: Int {
        didSet {
            guard currentIndex != oldValue else { return }
            resetPinchZoom()
            updatePageImageWait()
        }
    }
    @Published var displayMode: DisplayMode
    @Published var readingDirection: ReadingDirection
    /// このウインドウが最後に読書位置の行へ書いた(または開いたときに行から読んだ)表示の設定。persistState はこれと違う
    /// 項目だけを書く(同じ本を開いている別のウインドウの変更を書き戻さないため。persistState のコメント)。
    private var persistedDisplaySettings: (displayMode: DisplayMode, readingDirection: ReadingDirection, scalingMode: ScalingMode)
        = (.spread, .rightToLeft, .fitToScreen)
    /// このウインドウで利用者が読み方向を変えたか(ComicInfo.xml の取り込みが、利用者の選択を上書きしないため)。
    private var hasUserChangedReadingDirection = false
    /// DB へ書かない本(skipsPersistence)で、利用者が見開き・補正をメモリの上で切り替えたか。`reloadLayoutData` が DB の値で
    /// 戻さないため(2026-10-04 の監査 V-14)。読み方向は上の `hasUserChangedReadingDirection` を使う。
    private var hasUserChangedDisplayModeInMemory = false
    private var hasUserChangedContrastCorrectionInMemory = false
    @Published var scalingMode: ScalingMode
    @Published private(set) var currentImages: [CGImage] = [] {
        didSet {
            guard needsHighResolutionSource else { return }
            scheduleHighResolutionSourceLoad()
        }
    }

    // MARK: ページの絵を待っている間の表示(2026-10-06 の応答性の点検 R1-1)

    /// 今のページ(`currentIndex`)の絵がまだ届かず、`pageImageWaitDelay` を過ぎた。ページ領域に回転表示を出す。
    ///
    /// ページ番号・進捗バーは押した瞬間に新しいページになるが、絵は読み終えるまで前のページのまま残る。ふつうの本は先読みと
    /// 速いデコード(見開きで 0.1 秒前後)で気にならないが、ソリッドの 7z/rar で後ろへ戻る・遠くへ飛ぶ、ネットワーク上の本、
    /// 重い PDF のページでは数秒〜30 秒、何も変わらなかった(ツールバーを隠していれば番号も見えない)。
    @Published private(set) var isWaitingForPageImage = false
    /// 着地したページの絵を読めなかった(そのページの番号)。ページ領域に「表示できません」を出す(R1-14。以前は地の色だけで、
    /// 何も知らせなかった)。
    @Published private(set) var unreadablePageIndex: Int?
    /// `currentImages` が見せているページ(読み込んだときの `currentIndex`)。
    private var displayedImagesIndex: Int?
    private var pageImageWaitToken = 0
    /// 回転表示を出すまでの待ち(本を開く札 `BookLoadingOverlay` と同じ)。ふつうのページ送りでは出さない。
    private static let pageImageWaitDelay: TimeInterval = 0.4

    /// `currentImages` に `index` のページの絵(読めなければ空)を出した。
    private func showImages(_ images: [CGImage], forIndex index: Int) {
        displayedImagesIndex = index
        currentImages = images
        let unreadable: Int? = images.isEmpty && book.pages.indices.contains(index) ? index : nil
        if unreadablePageIndex != unreadable { unreadablePageIndex = unreadable }
        updatePageImageWait()
    }

    /// 今のページの絵が出ていなければ、少し待ってから回転表示を立てる(出ていれば下ろす)。
    /// **`Task.sleep` ではなく `DispatchQueue`**: 協調スレッドプールが塞がると `Task.sleep` は発火しない(FileIO.swift の型コメントの
    /// 実測)―― 待ちが長くなるのはまさにその場面。
    private func updatePageImageWait() {
        guard !book.pages.isEmpty, displayedImagesIndex != currentIndex else {
            pageImageWaitToken &+= 1
            if isWaitingForPageImage { isWaitingForPageImage = false }
            return
        }
        guard !isWaitingForPageImage else { return }
        pageImageWaitToken &+= 1
        let token = pageImageWaitToken
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageImageWaitDelay) { [weak self] in
            guard let self, self.pageImageWaitToken == token, self.displayedImagesIndex != self.currentIndex else { return }
            self.isWaitingForPageImage = true
        }
    }
    /// 今の並びにあるページのブックマーク(ページ番号順)。印・ページ一覧・メニューの一覧・トグル・重複判定・次/前のブックマークが読む。
    /// **除外したページ(鍵が今の並びに無い)のブックマークは入れない**(2026-10-04、監査 V-4。`reloadBookmarks`)。
    @Published private(set) var bookmarks: [Bookmark] = []
    /// この本にブックマークが 1 件でもあるか(表示から外した除外ページのものも数える)。目次・アウトライン・ComicInfo からの
    /// 自動取り込みは「1 件も無い本だけ」なので、`bookmarks.isEmpty` ではなくこちらで見る(除外したページにだけブックマークが
    /// ある本で、開くたびに取り込み直さないように)。
    private(set) var hasAnyBookmark = false
    /// 本単位で記憶された、古いスキャン本を白黒補正して表示する機能(ユーザー要望)のON/OFF。
    /// BookLayoutSettings.contrastCorrectionEnabledをそのまま反映する(既定false)。実際の適用は
    /// PageLoader/ContrastCorrectorが行う。toggleContrastCorrection()/reloadLayoutData参照。
    @Published private(set) var isContrastCorrectionEnabled = false
    @Published private(set) var isSlideshowActive = false
    /// カーソル位置を中心に画像の一部を拡大表示する「ルーペ」が現在表示中かどうか
    /// (toggleLoupe参照)。
    @Published private(set) var isLoupeActive = false
    /// 拡大して見るときに使う、currentImagesより高解像度のソース画像
    /// (ImageDecoder.highResolutionMaxPixelSize、8000px上限)。利用者は2つある:
    /// 拡大鏡(ルーペ)の拡大表示と、ピンチ拡大中のページ本体の描画(pinchZoomFactor参照)。
    /// currentImagesと同じ並び・要素数になるようscheduleHighResolutionSourceLoadが非同期に
    /// 取得する。まだ取得できていない(ロード中/失敗)間は空のままにしておき、呼び出し側
    /// (ViewerView)がcurrentImagesにフォールバックする(LoupeOverlayViewには常にcurrentImagesと
    /// 同じ枚数の画像を渡す必要があるため)。
    @Published private(set) var highResolutionSourceImages: [CGImage] = []
    /// 見開き中に実画像が2枚とも表示されている場合、拡大鏡がページの境目をまたいで拡大
    /// できるよう、highResolutionSourceImagesの2枚を画面上の左右の並びで1枚に結合したもの
    /// (ImageExporter.combinedCGImage、「見開きを結合してエクスポート」と同じ結合ロジック。
    /// ユーザー報告)。単ページ表示中、またはEPUB由来の空白スロットを含む見開き中はnil
    /// (この場合はhighResolutionSourceImagesをそのままスロットごとに使う。ViewerView.pageArea参照)。
    /// ピンチ拡大側はページごとのスロットに分けて描画するため、こちらは使わない。
    @Published private(set) var loupeCombinedSourceImage: CGImage?
    private var highResolutionSourceLoadTask: Task<Void, Never>?
    /// highResolutionSourceImages がどのページ(鍵の並び)のものか。ページを送ったら、取得が終わるのを待たずに古い像を
    /// 捨てるために持つ(2026-10-04 の監査 V-2。以前は取得が終わるまで前のページの拡大像を出し続け、高解像度のデコードだけが
    /// 失敗するとそのまま残った ―― ViewerView は枚数しか照合しない)。
    private var highResolutionSourceKeys: [String] = []
    /// トラックパッドのピンチイン・ピンチアウトによる無段階拡大の倍率。1.0が初期状態
    /// (=そのモードでの通常の表示倍率。ViewerView.renderScaleが返す値)で、常に1.0以上
    /// (初期状態より縮小はしない。ユーザーの判断)。上限は環境設定
    /// (AppPreferences.maxPinchZoomPercent)で決まる。
    ///
    /// この倍率は意図的に永続化しない(BookReadingStateにも保存しない)。「今このページの
    /// ここを大きく見たい」という一時的な操作であり、次にこの本を開いたときまで覚えている
    /// 必要はない、というユーザーの判断による。同じ理由で、ページが変わったとき・表示の
    /// 前提が変わったとき(表示サイズモード/見開き・単ページ/読み方向)は解除する。
    @Published private(set) var pinchZoomFactor: CGFloat = 1
    /// 環境設定「本を開く」の「開始ページ」が「問い合わせる」のとき、かつ前回位置が
    /// 先頭でない(=本当に「再開」の余地がある)ときにtrueになる。ViewerViewがこれを見て
    /// 「前回表示したページから再開しますか?」の確認ダイアログを表示する。
    @Published private(set) var needsResumeConfirmation: Bool
    /// StackNest の参照ファイルの本で、StackNest とのやり取りが失敗したときの知らせ(位置の書き戻しの失敗と、ページが読めず、
    /// この本に恒久的な失敗が記録されているとき。showStackNestFailure)。ViewerView がトーストに出す。
    @Published private(set) var stackNestNotice: ViewerNotice?
    /// StackNest の参照ファイルの本で、読み進めたページを書き戻す役(StackNestViewerKit)。参照ファイルの本でないとき・
    /// 書き戻さないとき(init の `writesBackToStackNest`。シークレットウインドウ)では nil。作ると部品の登録簿(init の
    /// `stackNestProgressRegistry`。アプリでは StackNestProgressRegistry.shared)に載り、⌘Q で送り切られる(AppDelegate)。
    private(set) var stackNestProgress: StackNestProgressReporter?
    /// 最後に知らせた StackNest の失敗の種類(同じ恒久的な失敗の知らせを、ページを送るたびに・書き戻しの道からもう一度、
    /// 重ねないため。showStackNestFailure)。
    private var lastStackNestNoticeKind: StackNestViewerError.NoticeKind?
    /// StackNest の参照ファイルの本のセッション(StackNestSessions)。この本を開いている間は持っておく: PageLoader の reader と
    /// 書き戻しの役が同じセッション(ページの短期キャッシュ)を使い回すため。参照ファイルの本でなければ nil。
    private(set) var stackNestBook: StackNestSessions.Book?

    /// 最初/最後のページを超えてページ送りしようとしたときの処理のうち、このViewModelでは
    /// 行えないもの(隣の本を開く・本を閉じる・ウェルカム画面へ戻る)をViewerViewへ依頼する。
    /// ViewerView側が appState / ホストウインドウ経由で実装をセットする。
    var onPageBoundaryRequest: ((PageBoundaryRequest) -> Void)?

    /// 環境設定「最初のページで」「最後のページで」が「毎回確認」のとき、境界に達すると
    /// その向きが入る。ViewerViewがこれを見て選択肢のシートを表示し、選ばれた挙動を
    /// performFirstPageBehavior(_:)/performLastPageBehavior(_:)へ渡す。
    @Published var pendingBoundaryPrompt: PageBoundaryDirection?

    /// pendingBoundaryPromptの向き。ページの前後どちら側の境界に達したか。
    /// シートを`.sheet(item:)`で出すためIdentifiableにしてある。
    enum PageBoundaryDirection: String, Identifiable, Equatable {
        /// 最初のページで「前のページへ」の操作をした
        case backward
        /// 最後のページで「次のページへ」の操作をした
        case forward

        var id: String { rawValue }
    }

    /// この本にレイアウトデータ(BookLayoutSettings/PageLayoutOverride)が記録されていて、
    /// かつ差し替えの疑いがある(2.5節)ときだけ非nilになる。ViewerViewがこれを見て確認
    /// ダイアログを表示し、resolveLayoutReplacement(applyExisting:)で解決する。
    /// 解決されるまでの間、DB由来のレイアウトヒント(pageLayoutStates/bookLayoutSettings)は
    /// 意図的に空のまま扱う(誤った組み合わせで表示してしまうことを避ける安全策)。
    @Published private(set) var pendingLayoutReplacementStatus: LayoutContentReplacementStatus?
    /// 開いたときに取った元ファイルの指紋(init の `currentFingerprint`)。差し替えの確認に答えたとき(`resolveLayoutReplacement`)は
    /// これを記録し直す(2026-10-04 のレビュー R1-2)―― 以前は答えたときにメインでもう一度 stat していた(ネットワークボリュームでは
    /// 往復。決定 18)。記録するのも「見せて尋ねた中身」の指紋のほうが正しい: 尋ねている間にファイルが変わったら、次に開いたときに
    /// また尋ねる。
    private let openedFingerprint: ContentFingerprint.Snapshot

    private let modelContext: ModelContext
    /// この本のbookID(book.idと同じ値)。`book`は@Published(MainActor隔離)のため
    /// nonisolatedなdeinitから読めない。開いている本の一覧(openBookIDs)から外すためだけの控え。
    private let openBookRegistryID: String
    /// 読書位置の窓口(2026-12-08、保存データの読み書きの共通化の段 2。以前はこのクラスが `BookReadingState` の行を直に読み書きしていた ―― 表 D の D-2〜D-12)。
    private let readingStates: ReadingStateStore
    /// この本の読書位置の書き口(窓口が握る行)。**skipsPersistence のときは nil**(シークレットウインドウ・記録を残さない本は行に触れない)。
    private let readingStateHandle: ReadingStateStore.Handle?
    /// skipsPersistence のときの読書位置(どこにも入れない値の写し。保存済みの値があればそれを初期値に写したもの)。書いても何も残らない。
    private var ephemeralReadingState: ReadingStateStore.Value
    /// 今の読書位置の値(書き口があれば窓口の行から、無ければ写しから)。**readingStateDiscarded の後は読まない**(消した行を読むと落ちうる)。
    private var readingStateValue: ReadingStateStore.Value {
        readingStateHandle?.value ?? ephemeralReadingState
    }
    /// 書き出し後の後始末(環境設定「レイアウト」の「保存データ: 削除」)で、この本の
    /// 読書位置(BookReadingState)をDBから削除したかどうか。
    ///
    /// 削除した行を書き口(`readingStateHandle`)はまだ握り続けているため、以後そこへ書き込んではいけない
    /// (SwiftDataでは削除済みのオブジェクトへの書き込みは未定義で、実行時に落ちうる)。
    /// この本を開いたまま「保存データを削除」した場合、ページを送るたびに`persistState()`が
    /// 走るので、そこを止めるための番人。`skipsPersistence`と実質同じ意味になるが、あちらは
    /// 本を開いた時点で決まる`let`で、途中から立てられない。
    private var readingStateDiscarded = false
    /// この本について、アプリ側の記録をDBへ一切書いてはいけないかどうか。
    /// trueのとき、このクラスの永続化経路(読書状態・ブックマーク追加・レイアウト書き込み・
    /// EPUB/PDF/ComicInfoからの自動取り込み・ディスクサムネイルキャッシュ)はすべて何もしない。
    ///
    /// 成立する条件は2つあり、ContentView.makeViewerModelが両者をORして渡す(recordingRule):
    /// - シークレットウインドウ(AppState.isPrivateWindow)で開いた本
    /// - 記録を残さない本(MangaBook.leavesNoRecord): その場限りの本(MangaBook.isTransient。ユーザーが直接渡した画像
    ///   ファイルから作った本。1枚でも複数枚でも記録を残さない。理由はBookOriginのコメント参照)・一時フォルダの写し・
    ///   シークレットフォルダの本・StackNest の本
    ///
    /// 何を書かないかの全体像はAppState.isPrivateWindowのコメントが正典。
    /// なお、このクラスにある`ephemeralBookmarks`/`ephemeralMetadata`は名前が似ているが**別概念**で、
    /// 「DBへ書かない代わりにファイル由来の情報をメモリへ置く」補償用の入れ物。混同しないこと。
    let skipsPersistence: Bool
    /// シークレットウインドウ専用: ファイル自身(EPUB目次・PDFアウトライン・ComicInfo.xml)から
    /// 取り込んだブックマークの、**メモリ上だけの**置き場。通常はDBへ挿入するところを、
    /// シークレットウインドウではどのModelContextにも入れずにここへ溜め、reloadBookmarks()が
    /// DBの分と合成して`bookmarks`に出す。ファイルに入っている情報は読めてよい(残してはいけない
    /// のはqooViewer側の記録)というユーザー要望への対応。ウインドウを閉じれば消える。
    private var ephemeralBookmarks: [Bookmark] = []
    /// 同じく、ファイル自身から読んだ書誌メタデータのメモリ上の置き場(ツールバーの
    /// 「[著者] タイトル」表示にだけ使う。refreshDisplayTitle参照)。
    private var ephemeralMetadata: SourceBookMetadata?
    /// この本の読書状態がDBに保存されていたか(=以前に通常ウインドウで読んだことがあるか)。
    /// シークレットウインドウでファイル由来の読み方向・見開き強制をメモリ上で適用してよいのは、
    /// 保存済みの読書状態もDBのレイアウト設定も無い(=初めて開く本に相当する)ときだけ、という
    /// 判定に使う(通常ウインドウの「初回オープン時に1回だけ取り込む」と同じ優先順位にするため)。
    private let hasSavedReadingState: Bool
    private let pageLoader: PageLoader
    private let preferences: AppPreferences
    private let layoutStore: LayoutStore
    /// 書誌メタデータ(著者・タイトル)。ツールバーのファイル名表示を、登録済みメタデータが
    /// あればそちらに差し替えるために参照する(displayTitle参照)。
    private let metadataStore: BookMetadataStore

    /// ツールバー中央に表示する、この本の名前。
    ///
    /// ユーザー要望:
    /// - メタデータが登録されていない本は従来どおりファイル名(book.title)をそのまま表示する
    /// - タイトルと著者が登録されていれば「[著者] タイトル」
    /// - タイトルだけが登録されていれば「タイトル」
    ///
    /// 計算プロパティではなく@Publishedの保存値にしているのは、この値がSwiftDataのモデル
    /// (BookMetadata)に由来するため。SwiftDataのモデルの変更はSwiftUIの再描画を自動的には
    /// 引き起こさない(このアプリはbookmarks/レイアウトも同じ理由で、変更通知を受けて自分の
    /// キャッシュを更新する方式を採っている)ため、通知を受けたときに明示的に作り直す。
    @Published private(set) var displayTitle: String = ""
    /// この本のBookLayoutSettings(本全体の読み方向上書き・見開き強制・ページ順補正)。
    /// 差し替えの疑いがあり未解決の間はnil(pendingLayoutReplacementStatus参照)。
    private var bookLayoutSettings: BookLayoutSettings?
    /// この本のPageLayoutOverride(ページ単位の設定)を、pageKey(PageRef.sortKey)をキーにした
    /// 辞書として保持する。差し替えの疑いがあり未解決の間は空のまま。
    private var pageLayoutStates: [String: PageLayoutState] = [:]
    /// レイアウトの保存データを読み直すたびに進む番号(`reloadLayoutData`)。ViewerView がこれを見てメニューバーの写し
    /// (「1 ページずらし」の淡色・「レイアウト情報を削除」の有無)とサイドパネルの強調を作り直す。
    ///
    /// 以前は写しを作るのがページ・枚数・表示モードなどの変化と自分の窓のレイアウト操作だけで、自動レイアウト(開いた後に
    /// 非同期で書く)や「ブックマーク・レイアウトの編集」ウインドウでの変更では、見開きの枚数とページが同じなら変更前の値のまま
    /// 残った ―― ツールバーのずらしボタンは淡色なのにメニューは押せ、押すと `shiftByOnePage` の guard で何も起きなかった
    /// (2026-10-04 の監査 V-7)。`pageLayoutStates` は publish しないので、変わったことをこの番号で知らせる。
    @Published private(set) var layoutDataRevision = 0

    // MARK: ページごとの画像の向き(PageRotationOverride、2026-11-23)

    /// pageKey → 利用者が記録した画像の向き(元の画素から見た時計回りの回転)。ここに無いページはファイルの向きに従う。
    /// 記録を残す本では保存データ(LayoutStore.pageRotations)そのもの。記録を残さない本(シークレットウインドウ・シークレット
    /// フォルダ・StackNest ―― skipsPersistence)では、保存データに `inMemoryRotations` を重ねたもの(ユーザー要望: シークレットでない
    /// 場合だけ記憶する ―― 記録を残さない本でも回せるが、閉じれば忘れる)。差し替えの疑いがあり未解決の間は空(pageLayoutStates と同じ)。
    private(set) var pageRotations: [String: Int] = [:]
    /// 記録を残さない本でメモリの上だけ変えた向き(値が nil = 「元の向きに戻す」でファイルの向きにした)。
    private var inMemoryRotations: [String: Int?] = [:]
    /// 向きの記録が変わるたびに進む番号。ページ一覧・進捗バー・サイドパネルのサムネイルがこれを見て描き直す。
    @Published private(set) var pageRotationRevision = 0
    /// 一度でも画像を読み込んで横長判定(isWideImage)を行ったページの結果を、pageKeyをキーに
    /// 覚えておくキャッシュ。
    ///
    /// 経緯(ユーザー報告): backwardStepSize/forwardStepSizeは同期的なAPIのため、EPUB/DB由来の
    /// 明示指定(layoutHint)が無いページの横長判定には本来画像の読み込みが必要で、それができない
    /// 場合は「今表示中の画像の枚数」を使った近似(fallback)にフォールバックしていた。しかし
    /// この近似は、直前の見開きの実際の構成(枚数)が今表示中の見開きと異なる場合(例:
    /// 1ページ目が横長で単独ページ、2ページ目以降が縦長で通常通りペアになる本)に誤った歩幅を
    /// 算出してしまい、「前のページへ戻る」操作で本来単独表示されるべきページが飛ばされて
    /// しまう不具合があった。
    ///
    /// このキャッシュは、shouldPairWithNextPage/loadCurrentSpread/wideImageAspectRatios(自動
    /// レイアウト計算)など、実際に画像(またはサムネイル)を読み込んで横長判定を行った箇所すべてで
    /// 埋める。一度でも表示・判定済みのページであれば、backwardStepSize/forwardStepSizeは
    /// 画像を読み込み直さずにこのキャッシュから正確な判定を再利用できる(cachedIsWideImage(at:)
    /// 参照)。未判定のページについては、従来通りの近似にフォールバックする。
    private var wideImageCache: [String: Bool] = [:]
    /// コンテキストメニュー「情報を見る」(ユーザー要望)向けの、ページごとの画像ファイル情報
    /// キャッシュ。pageKeyをキーにする(wideImageCacheと同じ考え方)。
    ///
    /// SwiftUIのコンテキストメニュー(NSMenu backed)は、開いている最中に内容を非同期に
    /// 更新する手段が無いため、メニューを開く時点で同期的に参照できる値が必要になる。
    /// そのため、実際に表示するページが決まるたび(loadCurrentSpread)にバックグラウンドで
    /// 取得してこのキャッシュへ格納しておき(cachePageImageInfo(at:)参照)、コンテキスト
    /// メニュー自身(ViewerView.contextMenuContent)はpageImageInfo(atIndex:)でこの
    /// キャッシュを読むだけにする。
    private var pageImageInfoCache: [String: PageImageInfo] = [:]
    /// 「ブックマーク・レイアウトの編集」ウインドウ(LayoutStore、この本を今開いていなくても
    /// 操作できる独立ウインドウ)側でこの本のレイアウト設定が変更されたときに、pageLayoutStates/
    /// bookLayoutSettingsを読み直すための監視トークン。bookmarksChangeObserverと同じ考え方
    /// (詳細はBookLayoutSettings.swiftのNotification.Name.layoutDataDidChangeのコメント参照)。
    /// ページの並び替え・除外(book.pagesの構造そのもの)も、reloadLayoutData内でrawPagesから
    /// 都度再構築することで、この本を開き直さずに反映する(詳細はreloadLayoutDataのコメント参照)。
    private var layoutDataChangeObserver: NSObjectProtocol?
    /// 「ブックマークの編集」ウインドウ(BookmarkStore、この本を今開いていなくても操作できる
    /// 独立ウインドウ)側でこの本のブックマークが変更されたときに、自分のbookmarks配列を
    /// 読み直すための監視トークン。詳細はBookmark.swiftのNotification.Name.bookmarksDidChange
    /// のコメント参照。
    private var bookmarksChangeObserver: NSObjectProtocol?
    /// 「本ごとの保存データの削除」ウインドウ(LibraryCleanupViewModel)がこの本の
    /// BookReadingStateの行を消したときに、以後その行へ書かないようにするための監視トークン
    /// (Notification.Name.bookReadingStatesDidDeleteのコメント参照)。
    private var readingStatesDeleteObserver: NSObjectProtocol?
    /// 環境設定「画像の表示」の「単ページ扱いの閾値(横÷縦)」(preferences.singlePageAspectRatioThreshold)が本を
    /// 開いたまま変更されたときに、wideImageCache(古いしきい値で判定した結果)を破棄するための
    /// 購読。破棄しないと、しきい値変更前に判定・キャッシュ済みのページについて、
    /// backwardStepSize/forwardStepSizeが古い判定結果を使い続けてしまう
    /// (wideImageCacheのコメント参照)。
    private var singlePageAspectRatioThresholdObserver: AnyCancellable?
    /// 環境設定「メモリに残しておくページ画像」(preferences.pageImageCacheLimitMB)を
    /// PageLoaderへ流すための購読(singlePageAspectRatioThresholdObserverと同じ考え方)。
    private var pageImageCacheLimitObserver: AnyCancellable?
    /// 環境設定「入れ子書庫をメモリに置く上限」(preferences.nestedArchiveMemoryLimitMB)を
    /// PageLoaderへ流すための購読(pageImageCacheLimitObserverと同じ考え方)。
    private var nestedArchiveMemoryLimitObserver: AnyCancellable?
    /// 環境設定「表示言語」が変わったときにツールバーの表示名(displayTitle)を作り直す購読。
    /// 影響するのは、ローカライズを含む名前を持つ本(複数枚の画像をまとめた本の
    /// 「(N images)」)だけ(MangaBook.displayName(locale:)参照)。
    private var displayLanguageObserver: AnyCancellable?
    /// 「メタデータの編集」ウインドウ側でこの本のメタデータが変更されたときに、ツールバーの
    /// 表示名(displayTitle)を作り直すための監視トークン。bookmarksChangeObserver/
    /// layoutDataChangeObserverと同じ考え方(Notification.Name.bookMetadataDidChange参照)。
    private var metadataChangeObserver: NSObjectProtocol?

    /// 非同期の読み込みが完了したとき、それが「一番新しいリクエストか」を判定するための世代番号。
    /// 素早くページ送りされたときに、古い読み込みが後から完了して表示を巻き戻すのを防ぐ。
    private var loadGeneration = 0
    /// loadCurrentSpreadが直前に実際に表示したページの範囲(見開きなら2ページ分、単ページなら
    /// 1ページ分)。shouldPairWithNextPageが、新しい組み合わせの相方としてこの範囲のページを
    /// 再び取り込んでしまう(=直前の見開きの一方を、無関係な別のページと組み直して再表示して
    /// しまう)ことを防ぐために参照する。
    ///
    /// 経緯(ユーザー報告): 「1ページだけ送る」操作などで見開きの組み合わせを手動でずらした
    /// 状態(例: ページ3・4が見開きとして表示されている状態。本来の横長画像ヒューリスティック
    /// だけなら2・3が組になるはずの本で、手動調整によりずれた状態)から「前のページへ戻る」を
    /// 行うと、backwardStepSizeは正しく1ページだけ戻る(ページ2)と判断するが、その着地点で
    /// 独立に再計算されるshouldPairWithNextPageは横長ヒューリスティックだけで判定するため、
    /// (ページ2もページ3も横長ではない場合)ページ2をページ3と新たに組み直してしまっていた。
    /// しかしページ3は直前まで(異なる相手である)ページ4と組んで表示されていたページであり、
    /// これを今回のペアの相方として再利用すると、直前の見開きの右側が別の見開きの左側として
    /// 二重に使われる(=本来単独表示されるべきページ2が、ページ3を巻き込んで見開きに
    /// なってしまう)という不整合が生じる。stepSize自体の計算(何ページ分移動するか)と、
    /// 着地点でのペア判定(そのページが次のページと組むか)が別々に(互いを知らずに)
    /// 計算されていたことが根本原因のため、着地点での判定側に「直前表示していたページを
    /// 再利用しない」という制約を追加することで、双方の計算がどのような経路で呼ばれても
    /// (advance/jump/ループ折り返し等を問わず)常に整合するようにした。
    private var lastDisplayedPageRange: Range<Int>?
    /// 直近の画像読み込みタスク。スクロールホイールなどで素早く連続してページ送りされたとき、
    /// 古いリクエストの読み込み(デコードや先読み)がキャンセルされずに残り続けると、
    /// CPU/デコード処理の順番待ちが積み重なって最新のページの表示が遅れる原因になる。
    /// そのため新しいリクエストを出す前に必ず前回のタスクをキャンセルする。
    private var reloadTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    /// スクロールホイールなどで素早く連続してページ送りされたときに、通過するページも
    /// 一瞬ずつ実際に表示してから最終的な目的地に着地させるための待ち行列。
    /// advance(forward:)が呼ばれるたびに目的地のインデックスを1件ずつここに積み、
    /// 専用のTask(pageFlipTask)が順番に1件ずつcurrentIndexへ反映・表示していく。
    /// 素早く連続で呼ばれても新しいタスクを起動し直すのではなく、既存のタスクが
    /// そのまま続けて処理するので、積んだ順番通りにすべてのページが画面に一瞬ずつ映る
    /// (以前は毎回reloadTaskをキャンセルして最後の1回分しか表示していなかった)。
    /// 本を開いた直後に投げるTask(最初の表示・本全体の横長判定・自動レイアウト・ファイル側の
    /// 取り込み)の控え。`settle()`が待ち合わせるためだけに持つ ―― アプリの動作には関与しない。
    private var startupTasks: [Task<Void, Never>] = []
    /// reloadLayoutData・toggleContrastCorrectionが投げる「同じ位置の描き直し」のTask
    /// (loadCurrentSpreadを呼ぶもの)。終わったものは自分で外れる。これもアプリの動作には関与せず、
    /// `settle()`とreleaseResources()が手を届かせるためだけに持つ。
    ///
    /// 経緯(CI、2026-09-18): 以前はこの2か所のTaskを誰も持っておらず、`settle()`から見えなかった。
    /// layoutDataChangeObserverは送信元を問わず購読しているため、並行して走る別のテストの
    /// LayoutStoreがbookID無しの通知を投げると、開いた直後のこのビューアでもデバウンス →
    /// reloadLayoutData → 描き直しのTaskが走る。その読み込みが最初の表示(startupTasks)より後に
    /// 世代(loadGeneration)を進めると、最初の表示は結果を捨て、`settle()`は「世代がもう進まない」
    /// ことだけを見て描き直しの途中で戻っていた(currentImagesが空のままページ送りし、歩幅が1になる)。
    private var redrawTasks: [Int: Task<Void, Never>] = [:]
    private var nextRedrawTaskID = 0
    private var pageFlipQueue: [Int] = []
    private var pageFlipTask: Task<Void, Never>?
    /// ページめくりアニメーションの世代番号。cancelPendingPageFlip()のたびに増やし、
    /// **既に走っているアニメーションのループにも中断を伝える**ために使う
    /// (詳細はdrainPageFlipQueueの内側ループのコメント参照)。
    private var pageFlipGeneration = 0
    /// 通過ページを一瞬だけ表示する間隔。短すぎると目に映らず、長すぎるとページ数が
    /// 多いときにもたついて見えるため、この程度が体感上ちょうどよい値。
    private let pageFlipFrameDuration: UInt64 = 10_000_000 // 0.01秒
    /// この窓が読書位置の保存のまとめを予約したか(まとめの保存そのものは窓口が持つ ―― ReadingStateStore.scheduleSave。閉じるときの確定
    /// `flushPendingSave` は、この窓が予約していたときだけ窓口に確定させる。以前はこの窓のデバウンスのタスクの有無で決めていた)。
    private var hasScheduledSave = false
    /// layoutDataDidChange通知によるreloadLayoutDataをまとめるためのデバウンス用タスク。
    ///
    /// 経緯: 1回のレイアウト操作(setPageLayout等)は、LayoutStoreの書き込みによる通知と、
    /// 「ユーザーが直接操作したページ」を伝えるpostLayoutFocusChangeの通知を続けて発生させる。
    /// layoutDataChangeObserverはobject: nilで購読している(他ウインドウからの変更も拾う必要が
    /// あるため、送信元で絞り込めない)ので、自分自身が起こした変更ぶんの通知もすべて受け取り、
    /// そのたびにreloadLayoutData(ページ一覧の再構築 + loadCurrentSpreadによる画像デコード・
    /// 先読み)を丸ごとやり直していた。reloadLayoutDataは差分ではなく常に最新状態を読み直す
    /// 冪等な処理のため、連続した通知は1回にまとめて構わない(最後の1回が最終状態を読む)。
    private var layoutReloadDebounceTask: Task<Void, Never>?
    /// デバウンス待ちの間に受け取ったfocusPageKey(複数あれば最後の非nilを採用する)。
    private var pendingLayoutReloadFocusPageKey: String?
    /// 共有のディスクキャッシュを使うか(init の `usesDiskCaches`)。取り込むものが無かった記録(sourceProbe)もこれに従う。
    private let usesSharedDiskCaches: Bool
    /// そのディスクキャッシュの置き場所(init の `diskCaches`)。
    private let diskCaches: BookDiskCaches
    /// 保持冊数の上限による整理(LibraryDataPruner)を、まだ済ませていないか。
    ///
    /// 表示の切り替えの監査の 13(2026-09-27): 新しい本を開いたときの整理を init から最初の見開きの後へ移した(init のコメント)。
    /// その前に本を閉じた(releaseResources)ときは、そこで済ませる ―― 以前は init の中で必ず済んでいたので、閉じ方によって
    /// 整理が抜けないようにする。
    private var pendingTrackedBooksPrune = false

    /// - Parameter initialPageID: 開いた直後に表示したいページの`PageRef.id`(=ファイルのパス)。
    ///   「同じフォルダの画像をすべて開く」が、直前まで見ていた画像のページへ着地させるために使う
    ///   (AppState.pendingInitialPage参照)。ページ番号ではなくIDなのは、フォルダを読み直すと
    ///   ページ数も並びも変わるため。見つからなければ何も指定しなかったのと同じ扱いにする。
    /// - Parameter initialEdge: 開いた直後に着地させたい端(先頭/末尾)。環境設定
    ///   「次の本の最初のページへ」「前の本の最後のページへ」でこの本へ来た場合だけ非nil
    ///   (AppState.pendingInitialEdge参照)。initialPageIDの指定があればそちらが優先される
    ///   (どちらも積まれるのは「同じフォルダの画像をすべて開く」だけで、そこでは端の指定は無い)。
    /// - Parameter usesDiskCaches: 共有のディスクキャッシュ(サムネイルとページ寸法)を使うか。
    ///   既定(nil)は`!skipsPersistence` ―― これまでどおり、シークレットウインドウだけが使わない。
    ///   **テストのための口**で、テストは「DB(メモリ内のコンテナ)へは書くが、実物のアプリと
    ///   共有するディスクキャッシュには触れない」という組み合わせを必要とする。この 2 つは
    ///   `skipsPersistence` 1 つに束ねられていて、それが表せなかった。
    /// - Parameter diskCaches: そのディスクキャッシュの置き場所(BookDiskCaches)。テストは一時フォルダのものを渡し、
    ///   `usesDiskCaches: true` と組にしてキャッシュの経路を通す。
    /// - Parameter writesBackToStackNest: StackNest の参照ファイルの本で、読み進めたページを StackNest へ書き戻すか。
    ///   呼び出し側(ContentView)が `!isPrivateWindow` を渡す。`skipsPersistence` とは別の引数なのは、StackNest の本は
    ///   どの窓でも qooViewer に記録を残さない(`skipsPersistence` が真になる。MangaBook.leavesNoRecord)が、StackNest へ
    ///   位置を返すのは普通の窓では続けるため(2026-10-18、利用者の決定)。既定は書き戻さない(試験・ほかの呼び出し側が
    ///   黙って StackNest へ書かないように)。
    /// - Parameter stackNestProgressRegistry: 書き戻しの役を載せる部品の登録簿。終了のときに送り切るのは
    ///   `StackNestProgressRegistry.shared`(AppDelegate)なので、アプリは既定(nil = `shared`)のまま。試験は自分の登録簿を渡す(ViewerHarness。
    ///   プロセスで 1 つの登録簿に試験の役を残さない ―― 部品 0.2.0 で渡せるようになった)。
    init(
        book incomingBook: MangaBook, modelContext: ModelContext, preferences: AppPreferences,
        layoutStore: LayoutStore, metadataStore: BookMetadataStore, readingStates: ReadingStateStore,
        skipsPersistence: Bool = false, writesBackToStackNest: Bool = false, stackNestProgressRegistry: StackNestProgressRegistry? = nil,
        usesDiskCaches: Bool? = nil, diskCaches: BookDiskCaches = .shared,
        initialPageID: String? = nil, initialEdge: InitialPageEdge? = nil
    ) {
        self.modelContext = modelContext
        self.preferences = preferences
        self.layoutStore = layoutStore
        self.metadataStore = metadataStore
        self.readingStates = readingStates
        #if DEBUG
        DebugLiveInstances.didCreate("ViewerViewModel")
        #endif
        self.skipsPersistence = skipsPersistence

        // 差し替え検知(2.5節)を先に済ませる。指紋の照合はファイルへの問い合わせを伴うため、
        // ここで1回だけ行い、結果をprepareBookへ渡して二重に走らせない。
        //
        // シークレットウインドウでは検知自体を省く(常に.unaffected扱い)。疑いがあっても、その
        // 解決(resolveLayoutReplacement: 既存データの採用=指紋の更新/破棄=行の削除)はどちらも
        // DBへの書き込みで、シークレットウインドウでは行えないため、確認ダイアログを出しても
        // 答えようがない。保存済みレイアウトをそのまま(読み取り専用で)適用して表示する。
        //
        // 指紋(元ファイルの stat)はここで 1 回だけ取り、レイアウト側の照合と下の読書位置の照合の両方で使う
        // (表示の切り替えの監査の 13、2026-09-27。以前は同じ本を 2 回 stat していた ―― ネットワークボリュームでは
        // それぞれが往復で、どちらも最初の見開きを読み始める前にメインで待っていた)。数えるのは除外前の本(incomingBook)で、
        // 以前の 2 か所とも同じ本を渡していた。
        let currentFingerprint = ContentFingerprint.current(for: incomingBook)
        self.openedFingerprint = currentFingerprint
        let replacementStatus: LayoutContentReplacementStatus = skipsPersistence
            ? .unaffected
            : layoutStore.checkContentReplacement(book: incomingBook, currentFingerprint: currentFingerprint)

        // ユーザー要望: EPUB/PDFがファイル自身に持っているレイアウト情報(読み方向・見開き強制・
        // EPUBのページ単位の見開き配置)を、その本を初めて開いたときにDBへ取り込む。以降は
        // DB上の情報に従い、ユーザーはそれを自由に変更できる(ファイル側の情報はDBの初期値と
        // してのみ扱う)。prepareBookはこの取り込み結果を読むため、必ずその前に行うこと。
        //
        // ただし差し替えの疑いがある間は取り込まない。この状態は「確認ダイアログで解決されるまで
        // DBのレイアウトデータには手を出さない」という約束のもとに成り立っており、ここで
        // 取り込んでしまうと、ユーザーがまだ何も答えていないうちに、疑わしい既存の行へ
        // 新しいファイルのページ単位の指定が混ざる。解決後に改めて取り込む
        // (resolveLayoutReplacement参照)。
        if replacementStatus == .unaffected, !skipsPersistence {
            layoutStore.importSourceLayoutIfNeeded(for: incomingBook)
        }

        // レイアウト設定(ページ順補正・除外ページの除去。2.3節・2.2節)を、実際に読書フローで
        // 使うページ一覧に適用してからbookを確定する(設計コンセプト12節「アーキテクチャ上の
        // 変更点」参照)。差し替えの疑いがある場合(2.5節)は何も適用せず、生のページ一覧のまま
        // pendingLayoutReplacementStatusを立てる(確認ダイアログで解決されるまで安全側に倒す)。
        // 1.36以前に作られたレイアウトを持つ本は、**そのレイアウトを作ったときの並び**
        // (従来順)で読み続ける。ページごとのレイアウトは隣のページとの関係で定義されるため、
        // 並びが変わると各ページの状態が残っていても見開きの組み合わせが変わってしまう
        // (LayoutStore.pinPageOrderIfNeeded参照)。
        //
        // 対象は「並びが実際に入れ替わる本」だけ。差し替えの疑いがある間は、DBのレイアウト
        // データに手を出さない約束(pendingLayoutReplacementStatus)があるので何もしない。
        let legacyPin = Self.legacyPinIfNeeded(
            for: incomingBook, layoutStore: layoutStore, replacementStatus: replacementStatus,
            persists: !skipsPersistence
        )
        let prepared = Self.prepareBook(
            from: incomingBook, layoutStore: layoutStore, replacementStatus: replacementStatus,
            fallbackPageOrderOverride: legacyPin
        )
        // book(@Published)は、他のストアドプロパティ(全体)が出揃うまでself経由で読み出せない
        // (@Publishedはラッパー経由の算出プロパティのため、Swiftの2段階初期化規則上「selfを
        // 使う」扱いになる。以前bookが単純なletストアドプロパティだった頃はこの制約が無く、
        // 下記の各所でbookを直接読んでいたが、@Publishedへの変更に伴いコンパイルエラーになった)。
        // そのため、初期化がすべて完了するまで(下のself.currentIndex = initialIndexの代入まで)は
        // このpreparedBookローカル変数を代わりに使う。
        let preparedBook = prepared.book
        self.book = preparedBook

        // ブックマークと読書位置を「鍵」で解決できる形へ揃える。**ページ一覧が確定した直後、
        // それらを読むより先に**行うこと(Bookmark.pageKeyのコメント参照)。
        //
        // 1.36以前に保存された行は番号しか持たず、その番号は必ず従来順(.numeric)の並びで
        // 記録されている。ここで今の並びを使って鍵へ変換すると、別のページの鍵を焼き込んで
        // 元の対応が復元できなくなるため、legacyOrderedPageKeysを使う。
        let currentOrderedKeys = preparedBook.pages.map(\.sortKey)
        // 従来順の鍵は**要るときに 1 度だけ**作る(表示の切り替えの監査の 13、2026-09-27)。使うのは鍵を持たない古い行
        // (1.36 以前のブックマーク・読書位置)を鍵へ直すときだけなのに、以前は 2 ページ以上の本を開くたびに全ページを従来順で
        // 並べ直していた(`compare(options: .numeric)` は遅く、1 万ページで数十 ms。reloadBookmarks でもう 1 回)。
        // 作る中身(条件と式)は以前のまま。
        var cachedLegacyOrderedKeys: [String]?
        func legacyOrderedKeys() -> [String] {
            if let cachedLegacyOrderedKeys { return cachedLegacyOrderedKeys }
            let keys: [String]
            if prepared.settings?.pageOrderOverride != nil || !prepared.overrides.isEmpty
                || currentOrderedKeys.count > 1 {
                keys = EffectivePageOrder.legacyOrderedPageKeys(
                    for: incomingBook, pageOrderOverride: prepared.settings?.pageOrderOverride,
                    excludedKeys: Set(prepared.overrides.filter { $0.value == .excluded }.map(\.key))
                )
            } else {
                keys = currentOrderedKeys
            }
            cachedLegacyOrderedKeys = keys
            return keys
        }
        // この全件は、下の「中身が差し替わった本」の後始末と最初の reloadBookmarks でも使う(2026-09-25 の監査。以前は本を開くたびに
        // Bookmark の全件を 2〜3 回フェッチしていた。全件なのは #Predicate の不具合のため ―― reloadBookmarks のコメント)。
        // 表示の切り替えの監査の 13(2026-09-27)でも、これは絞り込みフェッチにしなかった: 読書位置(下)と違ってこの本の行は
        // 複数あり、#Predicate が 0 件ではなく一部だけを返した場合(複合キーの述語で別の行が当たった報告がある ――
        // LayoutStore.pageOverride(forBookID:pageKey:) のコメント)に気づけない。ほとんどの本はブックマークを持たないので、
        // 「0 件なら全件で取り直す」形にしても速くならない。
        let allBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
        /// 開く途中でブックマークを消したか(消したなら、最初の reloadBookmarks はフェッチし直す)。
        var didDeleteBookmarksOnOpen = false
        let ownBookmarks = allBookmarks.filter { $0.bookID == preparedBook.id }
        // resolveKeys が従来順の鍵を読むのは、鍵を持たない行だけ(BookmarkStore.resolveKeys)。無ければ並べ直さない。
        let (_, bookmarksDidChange) = BookmarkStore.resolveKeys(
            for: ownBookmarks,
            legacyOrderedKeys: ownBookmarks.contains { $0.pageKey == nil } ? legacyOrderedKeys() : [],
            currentOrderedKeys: currentOrderedKeys,
            persists: !skipsPersistence
        )
        if bookmarksDidChange { try? modelContext.save() }
        // reloadLayoutDataでの再構築の元データとして、除外・並べ替え適用前の生のページ一覧を
        // 保持しておく(rawPagesのコメント参照)。
        self.rawPages = incomingBook.pages
        self.bookLayoutSettings = prepared.settings
        self.pageLayoutStates = prepared.overrides
        self.pageRotations = prepared.rotations
        if case .possiblyReplaced = prepared.replacementStatus {
            self.pendingLayoutReplacementStatus = prepared.replacementStatus
        } else {
            self.pendingLayoutReplacementStatus = nil
        }
        let initialContrastCorrectionEnabled = prepared.settings?.contrastCorrectionEnabled ?? false
        self.isContrastCorrectionEnabled = initialContrastCorrectionEnabled
        self.usesSharedDiskCaches = usesDiskCaches ?? !skipsPersistence
        self.diskCaches = diskCaches
        self.pageLoader = PageLoader(
            book: preparedBook, contrastCorrectionEnabled: initialContrastCorrectionEnabled,
            usesThumbnailDiskCache: usesDiskCaches ?? !skipsPersistence, diskCaches: diskCaches,
            imageCacheLimitBytes: preferences.pageImageCacheLimitBytes,
            nestedArchiveMemoryLimitBytes: preferences.nestedArchiveMemoryLimitBytes,
            // ネットワークボリューム上の本は、残りを裏で手元へ取り寄せる(本をめくる画面。PageLoader.init のコメント)。
            stagesWholeFile: true,
            // シークレットウインドウ・シークレットフォルダの本は、リソースモニタにも名前を出さない(痕跡を残さない約束)。
            memoryUsageRole: .viewerBook(title: skipsPersistence ? nil : preparedBook.title),
            rotationOverrides: prepared.rotations
        )

        let bookID = preparedBook.id
        // 開いている本の一覧に載せる(openBookIDs参照。releaseResources/deinitで外す)。
        self.openBookRegistryID = bookID
        Self.registerOpenBook(bookID)

        // bookID(パス)が同じでも、そのファイル/フォルダの中身が実際には別のものに
        // 差し替わっていることがある(同じ名前で別の本をダウンロードし直した、フォルダの
        // 中身を丸ごと入れ替えた等)。完全な内容比較(ハッシュ値計算など)はコストが高いため、
        // 代わりに(1)ページ数 (2)元のファイル/フォルダの更新日時 (3)ファイルサイズ
        // (フォルダの場合は取得できないため常にnil)を軽量な「指紋」として使い、前回保存した
        // 値と1つでも異なれば「差し替えられた別の内容」とみなす。
        // 指紋の計算・比較ロジック自体はContentFingerprintへ切り出してある(BookLayoutSettingsも
        // 同じ仕組みを使うため。詳細はContentFingerprint.swift参照)。
        //
        // **ページ数は除外・並べ替えを当てる前の本(incomingBook)で数える**(2026-09-25)。以前は除外を当てた後の本
        // (preparedBook)で数えていたが、記録するのは開いたときだけなので、読んでいる途中でページを除外すると次に開いた
        // ときに枚数が合わず「差し替えられた」と判断され、読書位置・読み方向・ブックマークが消えていた(1.71 の「読み方向が
        // 記憶されない」の報告。2026-09-25 に再現)。除外はユーザーの操作で、本の中身が変わったわけではない。
        // レイアウト側の判定(LayoutStore.checkContentReplacement)も除外前の本で数えている。
        // 指紋そのもの(currentFingerprint)は init の冒頭で取ったもの(レイアウト側と共有。そちらのコメント)。

        // 読書位置の取り出しは窓口の開くときの取り出し(絞り込み → 見つからなければ全件 ―― ReadingStateStore.openingHandle のコメント。表示の切り替えの
        // 監査の 13、2026-09-27)。
        let fetchedHandle = readingStates.openingHandle(forBookID: bookID)
        let fetchedState = fetchedHandle?.value
        // recordedPageCountがnilなのは、この指紋の仕組みを導入する前に保存された古いデータ
        // (まだ比較のしようがない)ということなので、その場合は「差し替えなし」として扱う
        // (ContentFingerprint.looksReplaced内で判定)。
        let recordedFingerprint = fetchedState?.recordedFingerprint
        // 1.71 までに記録された行は除外を当てた後の枚数を持っている。その枚数とも一致すれば同じ本とみなす(下で除外前の
        // 枚数に記録し直す)。これが無いと、除外のある本はこの版へ上げた直後に一度だけ同じ誤判定で消えてしまう。
        var comparableFingerprint = currentFingerprint
        if let recordedCount = fetchedState?.recordedPageCount, recordedCount == preparedBook.pages.count {
            comparableFingerprint.pageCount = recordedCount
        }
        let contentLooksReplaced = ContentFingerprint.looksReplaced(
            recorded: recordedFingerprint, current: comparableFingerprint
        )
        // 「以前から読んでいる本」として扱ってよいのは、データが見つかり、かつ中身が
        // 差し替えられていないと判断できた場合だけ。差し替えられていた場合は、古い読書状態と
        // ブックマークを削除し、初めて開く本として扱う(以下のisReturningToKnownBook参照)。
        let existingState: ReadingStateStore.Value? = (fetchedState != nil && !contentLooksReplaced) ? fetchedState : nil
        let isReturningToKnownBook = existingState != nil
        // StackNest の参照ファイルの本は、StackNest で読んでいたページ(参照ファイルの startPage)から開く(形式の文書「What we ask
        // of viewers」)。initialPageID と同じく再開の確認は出さない。呼び出し側の指定(「同じフォルダの画像をすべて開く」)・隣の本の
        // 端(initialEdge)があればそちらが先。
        // この本は qooViewer に読書位置を残さない(MangaBook.leavesNoRecord)ので、開く位置は常に StackNest が渡した位置になる
        // (2026-10-18、利用者の決定。以前は qooViewer の読書位置の記録と参照ファイルの更新日時を比べて、新しい方から開いていた)。
        let initialPageID = initialPageID
            ?? (initialEdge == nil ? Self.stackNestStartPageID(for: incomingBook) : nil)

        var state: ReadingStateStore.Value
        /// 書き口(シークレットウインドウ・記録を残さない本は nil)。
        var handle: ReadingStateStore.Handle?
        /// 読書状態を新しく作った(件数が増えた)ので、保持冊数の上限による整理が要るか(下の else のコメント)。
        var prunesTrackedBooksAfterFirstSpread = false
        if skipsPersistence {
            // シークレットウインドウ: DBの行には一切触れない。保存済みの読書位置・表示設定が
            // あればそれを初期値として**写した**値(ephemeralReadingState)を使う。差し替えの疑いがある行の削除も、
            // 件数上限による古い本の整理も行わない。
            state = ReadingStateStore.Value(
                bookID: bookID,
                lastPageIndex: existingState?.lastPageIndex ?? 0,
                // 鍵も一緒に写す。落とすと、実効順で記録されたlastPageIndexが下の鍵変換で
                // 「従来順の番号」として誤解釈され、並びが入れ替わる本で読書位置がずれる。
                lastPageKey: existingState?.lastPageKey,
                displayMode: existingState?.displayMode ?? preferences.defaultDisplayMode,
                readingDirection: existingState?.readingDirection ?? preferences.defaultReadingDirection,
                scalingMode: existingState?.scalingMode ?? preferences.defaultScalingMode
            )
        } else if existingState != nil, let fetchedHandle {
            handle = fetchedHandle
            state = fetchedHandle.value
        } else {
            // 中身が差し替わっていると判断した本から引き継ぐ表示の設定(読み方向・見開き/単ページ・拡大縮小)。
            var carriedOver: (displayMode: DisplayMode, readingDirection: ReadingDirection, scalingMode: ScalingMode)?
            if let fetchedState, contentLooksReplaced {
                // 中身が差し替わっていると判断した本: 読書位置は捨てて先頭から始める。
                //
                // **読み方向・見開き/単ページ・拡大縮小は引き継ぎ、ブックマークは指しているページが今の中身にもあるものを残す**
                // (2026-09-25)。以前はどちらもすべて捨てていたが、判定はページ数・更新日時・大きさを見るだけなので、フォルダに
                // 表紙を 1 枚足した・メタデータを書き足したといった「同じ本のまま」の変化でも起き、選んだ読み方向とブックマークが
                // 黙って消えていた(1.71 の「読み方向が記憶されない」の報告の調査で見つけた)。読み方向などは中身に依らない
                // 利用者の選択で、ブックマークはページの鍵(ファイル名)で引くので、鍵が今もある分は同じページを指す。
                carriedOver = (fetchedState.displayMode, fetchedState.readingDirection, fetchedState.scalingMode)
                let currentKeys = Set(incomingBook.pages.map(\.sortKey))
                // #Predicate での絞り込みは 0 件を返すことがある(上の BookReadingState のフェッチのコメント)ので、全件から選ぶ
                // (上で取った全件を使う)。
                var deletedBookmarkBookID: String?
                for bookmark in allBookmarks where bookmark.bookID == fetchedState.bookID {
                    if let key = bookmark.pageKey, currentKeys.contains(key) { continue }
                    modelContext.delete(bookmark)
                    deletedBookmarkBookID = bookmark.bookID
                    didDeleteBookmarksOnOpen = true
                }
                // 消したことを知らせる(2026-09-25 の監査で見つけた漏れ)。ブックマークの編集ウインドウの一覧(BookmarkStore)は
                // 知らせで読み直すので、知らせないと消した行を持ち続けた(SwiftData の消した行を読むと落ちうる)。初期化の途中なので
                // 自分(object)は渡さず、次のコマで出す(このビューアの購読はまだ無く、出す頃には行の削除も確定している)。
                if let deletedBookmarkBookID {
                    Task { @MainActor in
                        NotificationCenter.default.post(name: .bookmarksDidChange, object: nil,
                                                        userInfo: ["bookID": deletedBookmarkBookID])
                    }
                }
            }
            // readingDirectionは、値の既定(右開き固定)に頼らず、
            // 環境設定の既定読み方向(「本を開く」の「読み方向の既定」。既定は表示言語に合わせる。
            // 設計コンセプト11.1節、AppPreferences.defaultReadingDirectionSetting参照)を明示的に渡す。
            let initial = ReadingStateStore.Value(
                bookID: bookID,
                displayMode: carriedOver?.displayMode ?? preferences.defaultDisplayMode,
                readingDirection: carriedOver?.readingDirection ?? preferences.defaultReadingDirection,
                scalingMode: carriedOver?.scalingMode ?? preferences.defaultScalingMode
            )
            // 差し替わった本は古い行を消して作り直す(窓口が `.bookReadingStatesDidDelete` を出す ―― 同じ本を開いているほかの窓は以後書かない。
            // V2。このビューアの購読はまだ無いので、自分の新しい行は止まらない)。初めての本は作るだけ。どちらも保存はしない(0.4 秒のまとめか自動保存)。
            let created: ReadingStateStore.Handle
            if let fetchedHandle, contentLooksReplaced {
                created = readingStates.replace(fetchedHandle, with: initial)
            } else {
                created = readingStates.create(initial)
            }
            handle = created
            state = created.value
            // 新しい本を開いたとき(初めて開く本、または中身が差し替わったと判断した本)だけ、
            // 本ごとのデータ(読書状態・ブックマーク)が環境設定の上限を超えていないか確認し、
            // 超えていれば最後に読んだ時刻が古い本から削除する(LibraryDataPruner.swift参照)。
            // 既存の本をそのまま開き直すだけのときは件数が増えないため、ここでは呼ばない。
            // 今どこかのウインドウで開いている本は消さない(そのViewerViewModelが行を握って
            // 書き続けているため。LibraryDataPruner.pruneIfNeededのexcludedBookIDs参照)。
            //
            // 実際の整理は最初の見開きを読み終えてから行う(下の firstSpread の後。表示の切り替えの監査の 13、2026-09-27)。
            // 上限を超えている間は、新しい本を開くたびに全行を古い順に読み、消して保存する(ディスクへの書き込み)ので、
            // それが最初の見開きの読み始めより前にメインで走っていた。整理の結果(どの行が消えるか)はこの本の表示に関わらない。
            prunesTrackedBooksAfterFirstSpread = true
        }
        // 今回の指紋を常に記録しておく(次回開いたときの比較対象になる)。
        if let handle {
            readingStates.recordFingerprint(handle, currentFingerprint)
            state = handle.value
        } else {
            state.recordedPageCount = currentFingerprint.pageCount
            state.recordedSourceModificationDate = currentFingerprint.modificationDate
            state.recordedSourceFileSize = currentFingerprint.fileSize
        }
        self.readingStateHandle = handle
        self.ephemeralReadingState = state
        // 行から読んだ値を「書いた値」の起点にする(persistState はこれと違う項目だけを書く)。
        self.persistedDisplaySettings = (state.displayMode, state.readingDirection, state.scalingMode)

        // 見開きかどうかは、下の「開始ページ」の判定(initialEdgeの.lastが最後の見開きの
        // 先頭を求める)より**先に**要るため、ここで確定させておく。優先順位と
        // unimportedSourceHintの意味は、この値を実際にselfへ入れる少し下の代入の
        // コメントを参照(そちらが本文で、ここはその前借り)。
        let unimportedSourceHint: SourceLayoutHint? = (skipsPersistence && !isReturningToKnownBook
            && bookLayoutSettings?.didImportSourceLayout != true) ? incomingBook.sourceLayoutHint : nil
        let resolvedDisplayMode = bookLayoutSettings?.forcedDisplayMode
            ?? unimportedSourceHint?.forcedDisplayMode ?? state.displayMode

        // 環境設定「本を開く」の「開始ページ」に応じて、実際にどのページから表示するかを決める。
        // 読書位置も鍵で解決する(ブックマークと同じ理由。Bookmark.pageKeyのコメント参照)。
        // 鍵を持たない行(1.36以前)は、その番号を**従来順**で引いて鍵に直してから、今の並びでの
        // 位置を求める。どちらの経路でも見つからなければ、番号をそのまま使う従来の挙動に落ちる。
        //
        // 鍵変換は**以前から読んでいる本に限る**。初めて開く本・中身が差し替わった本のstateは
        // 作りたての既定値で、lastPageIndex=0は「記録」ではないため、これを従来順の番号として
        // 変換すると、並びが入れ替わる本では従来順の先頭ページ(≠今の並びの1ページ目)から
        // 始まってしまう。変換しなければrestoredIndexは素直に0になる。
        let restoredKey: String?
        if isReturningToKnownBook {
            if let lastPageKey = state.lastPageKey {
                restoredKey = lastPageKey
            } else {
                // 鍵を持たない行(1.36 以前)のときだけ従来順を作る(legacyOrderedKeys のコメント)。
                let legacyKeys = legacyOrderedKeys()
                restoredKey = legacyKeys.indices.contains(state.lastPageIndex) ? legacyKeys[state.lastPageIndex] : nil
            }
        } else {
            restoredKey = nil
        }
        let restoredIndexByKey = restoredKey.flatMap { key in currentOrderedKeys.firstIndex(of: key) }
        let restoredIndex = min(
            max(restoredIndexByKey ?? state.lastPageIndex, 0), max(preparedBook.pages.count - 1, 0)
        )
        // 「最後まで読んでいた」は、最後に表示していた画面に最後のページが写っていたか(BookReadingState.isAtLastPage)で
        // 決める。読書位置の番号だけで見ると、見開き表示の最後の画面(記録されるのは見開きの**先の**ページ = count-2)で
        // 閉じた本が当たらず、「最後まで読んでいたら最初から」が見開きでは働かなかった(2026-09-27、環境設定の点検で見つけた)。
        // 番号での判定も残す: isAtLastPage を足す前の行は false のままなので、単ページで最終ページを開いていた本を拾う。
        // 中身が差し替わったと判断した本は行を作り直しているので(上)、古い isAtLastPage を持ち越さない。
        let wasOnLastPage = preparedBook.pages.count > 0
            && (restoredIndex >= preparedBook.pages.count - 1 || (isReturningToKnownBook && state.isAtLastPage))
        let initialIndex: Int
        var needsConfirmation = false
        // 呼び出し側から表示したいページが指定されている場合は、そちらを最優先する。
        // prepareBookの**後**に探すこと(prepareBookは除外設定のあるページを取り除くため、
        // 生のページ一覧で探すと存在しないページを指してしまう)。以前そのフォルダを読んでいて
        // このページを除外設定していた場合は見つからないので、その場合は通常の判定へ落とす。
        if let initialPageID,
           let requestedIndex = preparedBook.pages.firstIndex(where: { $0.id == initialPageID }) {
            initialIndex = requestedIndex
            // 「前回のページから再開しますか?」の確認ダイアログは出さない。行き先が既に
            // 決まっているのに尋ねると、ダイアログの回答とこの指定が競合してしまう。
            needsConfirmation = false
        } else if let initialEdge {
            // 「次の本の最初のページへ」「前の本の最後のページへ」でこの本へ来た場合。
            // 環境設定「開始ページ」(reopenBehavior)や保存された読書位置より優先する ――
            // ユーザーがその設定で望んだのは「隣の本のこの端から読み始めること」そのもので、
            // 途中まで読んだ記憶を復元することではないため。上のinitialPageIDと同じ理由で
            // 確認ダイアログも出さない。
            //
            // 末尾は「最後のページ」ではなく**最後の見開き**の先頭を指す。見開き表示で
            // 最終ページ単体へ着地すると、組になるはずの1つ前のページを飛ばして相方の
            // 無い1枚だけが出てしまう(handleBackwardBoundaryのループ処理と同じ考え方)。
            // 実際の枚数はまだ画像を読んでいないので分からないため、ここでは表示モードから
            // 見積もり、この後のnormalizedAnchorIndexで見開き指定によるずれを補正する。
            switch initialEdge {
            case .first:
                initialIndex = 0
            case .last:
                let step = resolvedDisplayMode == .spread ? 2 : 1
                initialIndex = max(0, preparedBook.pages.count - step)
            }
            needsConfirmation = false
        } else {
            switch preferences.reopenBehavior {
            case .resume:
                initialIndex = restoredIndex
            case .alwaysFromStart:
                initialIndex = 0
            case .fromStartIfFinishedLastTime:
                initialIndex = wasOnLastPage ? 0 : restoredIndex
            case .ask:
                // 前回位置がすでに先頭(0)なら、尋ねるまでもなくそのまま先頭から表示する。
                initialIndex = restoredIndex
                needsConfirmation = isReturningToKnownBook && restoredIndex > 0
            }
        }

        // 読み方向・見開き強制の優先順位は「DB(BookLayoutSettings) > SwiftDataの保存値
        // (BookReadingState)」。
        //
        // 以前はこの手前にもう一段「ソースファイル自身のヒント(EPUBのpage-progression-direction/
        // rendition:spread、PDFの/ViewerPreferences/Direction・/PageLayout)」があり、常にそれを
        // 最優先していた。ユーザー要望により、ファイル側の情報はDBの初期値として初回オープン時に
        // 1回だけ取り込む方式(上のimportSourceLayoutIfNeeded)へ変更したため、ここで改めて
        // ファイル側を見る必要は無くなった。取り込み済みの値はbookLayoutSettings側に入っている。
        //
        // DBへ書かない本(skipsPersistence)だけは例外で、取り込みそのものを行わない代わりに、
        // 通常なら取り込まれていたはずの値(ファイル側のヒント)をここでメモリ上に適用する。
        // 適用するのは「DBに取り込み済みでなく、保存済みの読書状態も無い」=通常ウインドウなら
        // 初回オープンで取り込まれていた状況のときだけ。優先順位(DB > ファイル > 既定値)は
        // 通常ウインドウと同じ。ページ単位の見開き配置はlayoutHint(at:)がファイル側へ
        // フォールバックする既存経路で賄われる。
        self.hasSavedReadingState = isReturningToKnownBook
        self.displayMode = resolvedDisplayMode
        self.readingDirection = bookLayoutSettings?.readingDirectionOverride
            ?? unimportedSourceHint?.pageProgressionDirection ?? state.readingDirection
        self.scalingMode = state.scalingMode
        self.needsResumeConfirmation = needsConfirmation
        // Swiftの初期化規則上、self(のインスタンスメソッド)は全ストアドプロパティに値が
        // 入るまで呼べない。currentIndex自体もその1つのため、まず素の値を代入して初期化を
        // 完了させる(このself.currentIndex = initialIndexの代入をもって、以後selfを
        // 自由に使える状態になる)。
        self.currentIndex = initialIndex

        // ツールバーの表示名。ここより前(全ストアドプロパティが揃う前)にはselfを使えないため、
        // 宣言時の空文字で一度初期化しておき、ここで実際の値を入れる。
        refreshDisplayTitle()

        // 保存されていた(または直前に計算した)ページ位置が、EPUBのpage-spread-right指定
        // (またはDB由来の「見開き右」指定)を持つページをそのまま指していると、そのページ単体が
        // 見開きの起点であるかのように扱われてしまい、本来組になるはずの1つ前のページが
        // 表示されない状態になる。jump(toPageIndex:)と同じ補正をここでも適用しておく
        // (詳細はnormalizedAnchorIndex参照。プロパティが出揃った後でしか呼べないインスタンス
        // メソッドのため、上のcurrentIndexへの代入が完了した後のこの位置で呼ぶ)。
        currentIndex = normalizedAnchorIndex(initialIndex)

        // StackNest の参照ファイルの本: この本のセッションを持ち、読み進めたページを StackNest へ書き戻す役を用意する。
        // シークレットウインドウでは書き戻さない(writesBackToStackNest が偽。何も記録しない窓で、読んだ位置を StackNest へ書くのも
        // 記録に当たる)。StackNest の本はどの窓でも skipsPersistence なので、そちらでは決めない。開いたページ
        // (startPage)は送らない(StackNest が知っている位置)。送信は部品の async の道で、スレッドを塞がない。
        // セッションは BookLoader が宛先を確かめた参照から作るので、ここで失敗するのは宛先の制限に掛かったときだけ(その本は
        // 開く時点で失敗している)。
        if let reference = incomingBook.stackNestReference {
            stackNestBook = try? StackNestSessions.shared.book(for: reference, at: incomingBook.sourceURL)
            if let session = stackNestBook?.session, writesBackToStackNest {
                stackNestProgress = StackNestProgressReporter(
                    session: session, startPage: reference.startPage, registry: stackNestProgressRegistry ?? .shared
                ) { [weak self] failure in
                    // 書き戻しだけが見た恒久的な失敗(キャッシュにあるページを読んでいる間に施錠が変わった など)も本に記録する。
                    // 記録しないと、ページの要求がもう 1 度失敗して記録するまで問い合わせが続く(Book.record は恒久的な失敗の
                    // 最初の 1 つだけを覚える)。
                    self?.stackNestBook?.record(failure)
                    self?.showStackNestFailure(failure)
                }
            }
        }

        // 最初の 1 枚のデコードを、ここで PageLoader へ先に頼んでおく(表示の切り替えの監査の 13、2026-09-27)。
        // 下の firstSpread はメインアクターの Task なので、動き出すのは init が返り、呼び出し側(ContentView は最初の見開きが
        // 揃うのを待ってから画面を差し替える)の残りの仕事が済んだ後になる。PageLoader は同じページの読み込みを 1 つにまとめる
        // (pixels(at:) の inFlightTasks)ので、loadCurrentSpread の同じ要求はこの読み込みに合流するだけで、2 度デコードはしない。
        // 頼むのは loadCurrentSpread が最初に頼むのと同じ 1 枚だけ。見開きの相方は頼まない: 1 枚目の後で組むかを決めるうえ、
        // ソリッド 7z では 2 枚を同時に頼むと後ろのページが先に読まれて、ブロックの先頭からの伸長し直しになりうる
        // (warmUpWideImageCacheForEntireBook のコメント)。settle() が待てるよう startupTasks に入れる。
        let firstPageIndex = currentIndex
        let firstPageLoader = pageLoader
        startupTasks.append(Task.detached(priority: .userInitiated) {
            _ = await firstPageLoader.pageImage(at: firstPageIndex)
        })

        let firstSpread = Task { [weak self] () -> Void in
            await self?.loadCurrentSpread()
        }
        startupTasks.append(firstSpread)
        // 最初の見開きも、届くまでが長ければ回転表示を出す(R1-7。init の中の代入では `currentIndex` の didSet が呼ばれない)。
        updatePageImageWait()
        // 保持冊数の上限による整理は最初の見開きの後で(上の prunesTrackedBooksAfterFirstSpread のコメント)。その前に閉じたら
        // releaseResources が済ませる(pendingTrackedBooksPrune)。
        if prunesTrackedBooksAfterFirstSpread {
            pendingTrackedBooksPrune = true
            startupTasks.append(Task { [weak self] in
                await firstSpread.value
                self?.pruneTrackedBooksIfPending()
            })
        }
        // 本を開いた直後から、本全体についてバックグラウンドで横長判定を進めておく
        // (warmUpWideImageCacheForEntireBookのコメント参照。ユーザー報告: スクロールホイールを
        // 高速に連続して回すと、primeWideImageCache(around:radius:)によるcurrentIndex付近だけの
        // 先読みでは判定が追いつかず、まだ未判定の遠いページまで一気に進んでしまうことがある)。
        // 始めるのは最初の見開きを読み終えてから(warmUpWideImageCacheForEntireBook(after:)のコメント)。
        warmUpWideImageCacheForEntireBook(after: firstSpread)
        // 環境設定「レイアウト」で指定されていれば、レイアウトの保存データを持っていない本を
        // 開いた時点で本全体を自動レイアウトする(autoLayoutForBookWithoutLayoutData参照)。
        startupTasks.append(Task { [weak self] in
            await self?.autoLayoutForBookWithoutLayoutData()
        })
        reloadBookmarks(prefetched: didDeleteBookmarksOnOpen ? nil : allBookmarks)

        // 設計コンセプト7.5節「逆方向」: EPUBの目次(nav.xhtml)、またはPDFのアウトライン(しおり)が
        // あり、この本にまだブックマークが1件も無い場合は自動的にブックマークとして取り込む。
        // どちらの経路を試すかはファイル形式(拡張子)そのもので判定する(sourceLayoutHintの
        // 有無では判定しない。PDFはレイアウトヒントを持たない本の方が多く、その場合でも
        // アウトラインだけは持っていることがあるため)。読み込み・解析はTask内で非同期に行い、
        // 本を開く処理自体をブロックしない。
        //
        // 併せて、ユーザー要望による「ファイルを初めて開いたときに、ファイルに埋め込まれている
        // 書誌メタデータ(タイトル・著者・シリーズ・巻数)を読み込んでDBへ登録する」処理も
        // 同じ経路で行う(importSourceMetadataIfNeeded)。こちらはブックマークの有無とは
        // 無関係のため、bookmarks.isEmptyの外側で分岐する。
        // DBへ書かない本(skipsPersistence)でもこれらの取り込みは走らせる。ただし各メソッドの
        // 中で、DBへ書く代わりにメモリ上(ephemeralBookmarks/ephemeralMetadata/readingDirection)へ
        // 反映する(ファイルに入っている情報自体は使えてよい、というユーザー要望)。
        // 解析した本はすべて DB に登録する(利用者の指示 2026-09-22。BookMetadataRecord の型コメント)。値を作って書くのは
        // メタデータ生成だけ(MetadataGenerator)で、ここは「この本を開いた」を知らせるだけ(以前はここで 1 冊だけ読んで
        // 行を作っていた ―― ほかの本と見比べないので、メタデータ生成の読みと食い違った)。
        // シークレットウインドウの本は知らせない。除外フォルダの本はメタデータ生成が外す。
        // StackNest の参照ファイルの本も知らせない(registersMetadata のコメント)。
        if Self.registersMetadata(for: book, skipsPersistence: skipsPersistence) {
            MetadataGenerator.appWide?.noteBookOpened(book.id, anchors: book.recordAnchors)
        }
        let sourceFileName = book.sourceURL.lastPathComponent
        if isEpubFile(sourceFileName) {
            if !hasAnyBookmark {
                startupTasks.append(Task { [weak self] in
                    await self?.autoImportEpubTableOfContentsAsBookmarksIfNeeded()
                })
            }
            startupTasks.append(Task { [weak self] in
                await self?.importSourceMetadataIfNeeded(isEpub: true)
            })
        } else if isPDFFile(sourceFileName) {
            if !hasAnyBookmark {
                startupTasks.append(Task { [weak self] in
                    await self?.autoImportPDFOutlineAsBookmarksIfNeeded()
                })
            }
            startupTasks.append(Task { [weak self] in
                await self?.importSourceMetadataIfNeeded(isEpub: false)
            })
        } else {
            // cbz/cbr/cb7、および画像フォルダ。ルート直下にComicInfo.xmlがあれば、書誌メタデータ・
            // 読み方向・ブックマークを同じ考え方(初めて開いたときにDBの初期値として1回だけ)で
            // 取り込む。EPUB/PDFと違い3種類の情報が1つのファイルにまとまっているため、
            // 読み込みも1回にまとめてある(importComicInfoIfNeeded参照)。
            startupTasks.append(Task { [weak self] in
                await self?.importComicInfoIfNeeded()
            })
        }

        // 「ブックマークの編集」ウインドウは本のウインドウとは独立しているため、そちらで
        // この本のブックマークが削除・リネームされても、このViewerViewModelは何もしなければ
        // 気づけない。bookIDが一致する変更だけを拾って読み直す(BookmarkStoreのコメント参照)。
        // userInfoに"bookID"が無い通知(BookmarkStore.deleteAllBookmarks()による全件リセット。
        // 環境設定「リセット」タブ参照)は、本を問わず常に読み直す対象として扱う。
        let ownBookID = bookID
        bookmarksChangeObserver = NotificationCenter.default.addObserver(
            forName: .bookmarksDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            // queue: .mainを指定しているため実行時には必ずMainActor(メインスレッド)上で
            // 呼ばれるが、NotificationCenterのクロージャ自体の型はMainActorに分離されて
            // いないため、コンパイラは静的にそれを保証できない。Task { @MainActor in ... }で
            // 包み直すと、今度はSwift 6の厳格な並行性チェックで「非同期に実行されるコードで
            // selfをキャプチャしている」という別の警告/エラーになるため、代わりにMainActor.assumeIsolatedで「実行時には
            // 既にMainActor上にいる」ことを伝える(queue: .mainにより保証されている前提の
            // 表明であり、Task化のような余分な非同期ホップも発生させない)。
            MainActor.assumeIsolated {
                guard let self else { return }
                // 自分自身が投げた通知は無視する(BookmarkStoreの同種のガードと同じ考え方)。
                // このクラスの書き込み経路(addBookmark(atIndex:)/importAutoTOCEntries)は、
                // 通知を投げる前に既にreloadBookmarks()を済ませているため、ここで受け取って
                // もう一度reloadBookmarks()まで走らせると、1回の追加につきBookmarkテーブルの
                // 絞り込み無し全件フェッチを2回行っていることになる(通知はobject: selfで
                // 投げているのに、購読側はobject: nil=送信元を問わずすべて受け取っていた)。
                // 他の送信元(BookmarkStore、同じ本を開いている別のウインドウ/タブの
                // ViewerViewModel)からの通知は、従来どおり実フェッチで取り込む必要がある。
                guard (notification.object as AnyObject?) !== self else { return }
                guard Self.notificationConcerns(ownBookID, notification) else { return }
                self.reloadBookmarks()
            }
        }

        // 「本ごとの保存データの削除」ウインドウがこの本の読書位置の行を消したら、以後
        // その行へ書かない(削除済みのオブジェクトへの書き込みはSwiftDataでは未定義。
        // Notification.Name.bookReadingStatesDidDeleteのコメント参照。監査で指摘)。
        // DBへ書かない本はそもそも行を持たないので対象外。
        readingStatesDeleteObserver = NotificationCenter.default.addObserver(
            forName: .bookReadingStatesDidDelete, object: nil, queue: .main
        ) { [weak self] notification in
            // bookmarksChangeObserverと同じ理由でMainActor.assumeIsolatedを使う。
            MainActor.assumeIsolated {
                guard let self, !self.skipsPersistence else { return }
                guard let deletedBookIDs = notification.userInfo?[
                    BookReadingStateDeletionNotification.bookIDsUserInfoKey
                ] as? Set<String>, deletedBookIDs.contains(ownBookID) else { return }
                self.stopWritingReadingState()
            }
        }

        // 「ブックマーク・レイアウトの編集」ウインドウ側でこの本のレイアウト設定が変更されても
        // 気づけないため、bookmarksChangeObserverと同じ考え方でbookIDが一致する変更だけを拾う。
        // ページの並び替え・除外を含め、reloadLayoutDataがその場でbook.pagesへ反映する
        // (詳細はreloadLayoutDataのコメント参照)。userInfoに"focusPageKey"が含まれていれば
        // (postLayoutFocusChange/BookLayoutEditorViewModelから、ユーザーが直接操作したページとして
        // 明示的に付与されたもの)、更新後の表示にそのページを含めるようreloadLayoutDataへ
        // そのまま渡す(ユーザー要望)。
        layoutDataChangeObserver = NotificationCenter.default.addObserver(
            forName: .layoutDataDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            // 上のbookmarksChangeObserverと同じ理由でMainActor.assumeIsolatedを使う。
            MainActor.assumeIsolated {
                guard Self.notificationConcerns(ownBookID, notification) else { return }
                let focusPageKey = notification.userInfo?["focusPageKey"] as? String
                // 通知経由の読み直しは、直接呼び出し(setPageLayout等が自分で呼ぶぶん)と違って
                // 1回の操作につき複数回まとめて届くため、まとめてから1回だけ実行する
                // (layoutReloadDebounceTaskのコメント参照)。
                self?.scheduleLayoutDataReload(focusPageKey: focusPageKey)
            }
        }

        // ツールバーのファイル名表示(displayTitle)は登録済みメタデータを反映するため、
        // 「メタデータの編集」ウインドウ側でこの本のメタデータが登録・変更・解除されたら
        // 作り直す(上の2つの監視と同じ考え方。userInfoに"bookID"が無い通知=全件リセットは
        // 本を問わず常に対象とする)。
        metadataChangeObserver = NotificationCenter.default.addObserver(
            forName: .bookMetadataDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            // 上のbookmarksChangeObserverと同じ理由でMainActor.assumeIsolatedを使う。
            MainActor.assumeIsolated {
                let changedBookID = notification.userInfo?["bookID"] as? String
                guard changedBookID == nil || changedBookID == ownBookID else { return }
                self?.refreshDisplayTitle()
            }
        }

        // 環境設定ウインドウは本のウインドウとは独立して開けるため、この本を表示したまま
        // しきい値を変更されることがある。dropFirst()で初期値の即時発火は無視し、
        // 実際に値が変わったときだけwideImageCacheを破棄する(singlePageAspectRatioThreshold
        // Observerのコメント参照)。
        //
        // 破棄したうえで、いま表示している見開きも組み直す(監査で指摘)。以前はキャッシュを
        // 捨てるだけで、次のページ送りまで古いしきい値の組のまま残っていた ―― 一方で
        // 「横幅に合わせる(単ページ)」の分割判定(ViewerView.renderScale)はbodyがしきい値を
        // 直接読むため即座に変わり、拡大率だけ新しくページの組は古い、という食い違いになっていた。
        //
        // ■ `@Published`の購読はプロパティが書き換わる**前**(willSet)に届く
        // この中で`preferences.singlePageAspectRatioThreshold`を読むと1つ前の値になる。ここは
        // 値を読まずキャッシュを捨てるだけで、組み直し(reloadAsync)は非同期のTaskへ積むので、
        // 実際に判定し直す時点では新しい値になっている。値を読む必要がある購読(下の2つ)は、
        // sinkが受け取った新しい値のほうを使うこと。
        singlePageAspectRatioThresholdObserver = preferences.$singlePageAspectRatioThreshold
            .dropFirst()
            .sink { [weak self] _ in
                self?.wideImageCache.removeAll()
                // 同じ位置の描き直しなので、直前に表示していたページを相方から外す制約は
                // 適用しない(reloadLayoutDataの同じ扱いのコメント参照)。
                self?.reloadAsync(ignorePreviousDisplayedRange: true)
            }

        // 環境設定「メモリに残しておくページ画像」も同様に、本を表示したまま変えられる。
        // 値をそのままPageLoaderへ流す(上限を下げたぶんはその場で追い出される)。
        //
        // 換算にはsinkが受け取った新しい値(megabytes)を使う。以前は`self.preferences.
        // pageImageCacheLimitBytes`を読んでいたが、上記のとおりwillSetの時点では1つ前の値で、
        // 設定と実体が常に1段ずれていた(監査で指摘。AppPreferences.pageImageCacheLimitBytes
        // (forMB:)のコメント参照)。
        pageImageCacheLimitObserver = preferences.$pageImageCacheLimitMB
            .dropFirst()
            .sink { [weak self] megabytes in
                guard let self else { return }
                let bytes = AppPreferences.pageImageCacheLimitBytes(forMB: megabytes)
                Task { await self.pageLoader.setImageCacheLimit(bytes: bytes) }
            }

        // 環境設定「入れ子書庫をメモリに置く上限」も同じ扱い。下げたぶんはNestedArchiveResolverが
        // その場で追い出す(一時ファイルもそのタイミングで消える)。換算の注意も上と同じ。
        nestedArchiveMemoryLimitObserver = preferences.$nestedArchiveMemoryLimitMB
            .dropFirst()
            .sink { [weak self] megabytes in
                guard let self else { return }
                let bytes = AppPreferences.nestedArchiveMemoryLimitBytes(forMB: megabytes)
                Task { await self.pageLoader.setNestedArchiveMemoryLimit(bytes: bytes) }
            }

        // 環境設定「表示言語」。ツールバーの表示名はローカライズした文字列を@Publishedの
        // 保存値として持つ(displayTitleのコメント参照)ため、言語が変わったら作り直す。
        // 同じウインドウのタイトルバー(ContentView.windowTitle)はbodyで都度解決していて
        // 追従するのに、ツールバーだけ古い言語のまま残っていた(監査で指摘)。
        // willSetの時点で作り直すと古い言語で解決してしまうので、1ホップ遅らせる。
        displayLanguageObserver = preferences.$displayLanguage
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshDisplayTitle() }
            }

        // 拡大(ピンチ・拡大鏡)の高解像度画像を、リソースモニタの「メモリ」のこの本の行へ足す(MemoryUsageRegistry)。
        // ページの絵(currentImages)はページ画像のキャッシュと同じバッファなので数えない。こちらは表示用とは別にデコードした
        // 8000px 上限の像で、キャッシュの外にある(2026-10-11 のリソースモニタの点検。以前はどこにも出ていなかった)。
        zoomMemoryRegistration.activate(in: MemoryUsageRegistry.forCurrentProcess, role: nil) { [weak self] in
            await MainActor.run { [weak self] in
                guard let self else { return [] }
                var images = self.highResolutionSourceImages
                if let combined = self.loupeCombinedSourceImage { images.append(combined) }
                return [MemoryUsageItem.images(.zoomImages, images)]
            }
        }
    }

    /// 拡大の高解像度画像の届け出(init の末尾、`releaseResources` で外す)。この本の PageLoader の行へ足す。
    private lazy var zoomMemoryRegistration = MemoryUsageRegistration(ownerID: pageLoader.memoryOwnerID)

    /// リソースモニタの「メモリ」の内訳で、この本の行を見分ける印(ResourceMonitorSnapshot.memoryOwnerID)。
    var memoryOwnerID: UUID { pageLoader.memoryOwnerID }

    /// releaseResources()が既に走ったか。onDisappearとウインドウのwillCloseの両方から
    /// 呼ばれうるので、冊数の二重減算と無駄な後始末を避ける。
    private var hasReleasedResources = false

    /// このViewerViewが画面から外れたときに、本1冊ぶんの重い資源(デコード済みページの
    /// メモリキャッシュと、走っている読み込み)を明示的に手放す。
    ///
    /// deinitに任せられない理由: 同じウインドウで次の本を開くと、SwiftUIが古いViewerViewの
    /// ノード(=@StateObjectであるこのインスタンス)を1世代ぶん抱えたままにすることがある
    /// (2冊目を開くと2、3冊目以降も2のまま=際限なく増えはしないが、1世代ぶんは必ず残る)。
    /// 実測では前の本のPagePixelBufferが27枚(約840MB)そのまま残っていた。
    /// 参照を誰が握っていても中身だけは確実に空けるため、解放を「オブジェクトの寿命」ではなく
    /// 「もう表示していない」という事実に紐づける。
    ///
    /// 「開いている本の数」もここで減らす。数える目的が「1冊あたりの上限が何冊ぶん効いて
    /// いるか」を示すこと(リソースモニタ)なので、資源を手放した本はもう数えない。
    ///
    /// 走行中の読み込みタスクもここで止める(監査で指摘)。止めないと、`await pageImage`から
    /// 戻った直後の`loadCurrentSpread`が、解放した後のPageLoaderへ`prefetch(around:)`を
    /// 呼んで旧世代のキャッシュを最大で設定上限ぶん埋め直す(PageLoader側でも
    /// `isReleased`で二重に閉じている)。
    /// 本を開いた直後に投げたTask(最初の表示・本全体の横長判定・自動レイアウト・ファイル側の
    /// 取り込み)と、ページ送り/再読込のTaskを待ち合わせる。**テストのための口**で、通常の
    /// 経路からは呼ばない。
    ///
    /// 時間で待つ(`Task.sleep`)テストは、並行して走るテストが増えると壊れる(段階 2 の実測。
    /// docs/13 参照)。完了の合図は処理そのものから出す、というのがこの口の趣旨。
    ///
    /// 待っている間に新しいTaskが積まれる(表示 → 取り込み → 再読込)ため、積まれなくなるまで
    /// 繰り返す。回数に上限を設けてあるのは、何かが延々とTaskを積み続けてもテストが止まらない
    /// ようにするため。
    func settle() async {
        for _ in 0..<32 {
            let pending = startupTasks
            startupTasks = []
            let flip = pageFlipTask
            // レイアウト変更通知のデバウンス(約1フレーム)は、時間で待つのではなくTaskの完了を待つ。
            // 終わるとreloadLayoutDataが描き直しのTask(redrawTasks)を積むので、そちらより先に待つ。
            let debounce = layoutReloadDebounceTask
            // reloadTaskは終わってもnilに戻らない(「前のを止める」ためだけのハンドル)ので、
            // 待ち終えたかどうかは表示の世代(loadGeneration)が進んだかどうかで見る。
            let generationBefore = loadGeneration
            await flip?.value
            await debounce?.value
            await reloadTask?.value
            for task in pending { await task.value }
            let redraws = Array(redrawTasks.values)
            for task in redraws { await task.value }
            if pending.isEmpty, flip == nil, debounce == nil, redraws.isEmpty, startupTasks.isEmpty,
               pageFlipTask == nil, layoutReloadDebounceTask == nil, redrawTasks.isEmpty,
               loadGeneration == generationBefore {
                return
            }
        }
    }

    func releaseResources() {
        guard !hasReleasedResources else { return }
        hasReleasedResources = true
        // 保存データ・環境設定の知らせの購読をここで外す(2026-10-10)。以前は deinit でしか外しておらず、後始末の後もビューアが
        // 生きている間は知らせで目を覚まして DB を読み直していた。保存先が先に手放されると(テストの後始末でハーネスが解放される、
        // ウインドウを閉じた後にストアが替わる)、消えたコンテナの BookLayoutSettings に触れて
        // 「This model instance was destroyed by calling ModelContext.reset」でテストホストごと落ちた(CI の Debug・macOS 27。
        // ViewerReleaseTests で再現・固定)。外す前に予約済みの読み直しは、各入口の hasReleasedResources で断る。
        stopObservingChanges()
        // デバウンス待ちの保存は、ここで確定させて止める(2026-09-26)。以前は止めておらず、手放した後も 0.4 秒後に
        // modelContext.save() が走った。ウインドウの willClose 経路は onDisappear の flushPendingSave を通らないので
        // 確定は要る。その後で走り出す保存は scheduleSave が断る(下の描き直しの Task は取り消しても走り切ることがある)。
        // テストでは、この遅れた保存がテストの後始末で解放されたコンテナに当たってテストホストごと落ちた
        // (「ModelContext.save() called after its ModelContainer has been deallocated」、CI の macOS 27)。
        flushPendingSave()
        // 最初の見開きの前に閉じられたら、先送りしていた整理をここで済ませる(pendingTrackedBooksPrune)。この本を
        // 開いている本の一覧から外す前に行う(整理はこの本の行を消さない)。
        pruneTrackedBooksIfPending()
        Self.unregisterOpenBook(openBookRegistryID)
        // スライドショーもここで止める(監査で指摘)。通常はhandleOnDisappearが先に
        // stopSlideshow()を呼ぶが、ウインドウのwillClose経路はここしか通らない。止めないと、
        // 遅れて.onDisappearが走るまでの間、解放済みの本に対してループが回り続け、
        // persistState()経由のDB保存まで走ってしまう。
        stopSlideshow()
        for task in startupTasks { task.cancel() }
        startupTasks = []
        reloadTask?.cancel()
        reloadTask = nil
        // 走っている途中のページ送りのアニメーションも止める(2026-10-25 の点検)。Task の取り消しだけでは内側のループは止まらず
        // (`Task.sleep` が取り消しですぐ戻るだけ)、閉じた後も目的のページまで回り切って、着地のコマで読書状態の行
        // (`persistState`)を書き換えていた。待ち行列を空にし、世代を進めて内側のループにも伝える(cancelPendingPageFlip)。
        cancelPendingPageFlip()
        pageFlipTask?.cancel()
        pageFlipTask = nil
        highResolutionSourceLoadTask?.cancel()
        highResolutionSourceLoadTask = nil
        layoutReloadDebounceTask?.cancel()
        layoutReloadDebounceTask = nil
        for task in redrawTasks.values { task.cancel() }
        redrawTasks = [:]
        wideImageCache.removeAll()
        // 表示中の画像そのものもここで手放す(監査で指摘)。PageLoaderのキャッシュを空けても、
        // この3つが残っているとピクセルバッファ本体は解放されない(PagePixelBuffer.makeImage()が
        // 返すCGImageは、mmap領域をCGDataProviderで包んで共有しているため、CGImageが生きて
        // いる限りバッファも生きる)。特にhighResolutionSourceImages/loupeCombinedSourceImageは
        // 8000px上限のソースで、ルーペ/ピンチ拡大を使ったまま本を切り替えると数百MBが
        // 1世代ぶん残留していた。currentImagesのdidSet→scheduleHighResolutionSourceLoadは
        // 空の範囲を見て即座に戻るだけなので、この代入順で問題ない。
        currentImages = []
        highResolutionSourceImages = []
        highResolutionSourceKeys = []
        loupeCombinedSourceImage = nil
        zoomMemoryRegistration.end()
        // StackNest の本のセッションと書き戻しの役も手放す(2026-10-18 のレビュー: 手放していなかったので、SwiftUI が旧世代の
        // ビューモデルを抱えている間、部品のページのキャッシュ(最大 64 MiB)と URLSession が残った)。書き戻しの役は上の
        // flushPendingSave で閉じてあり、飛んでいる送信は役自身が送り切るまで自分を保つ(部品)。セッションは close() しない ――
        // 同じ参照の本を別のウインドウが同じセッションで読んでいることがある(StackNestSessions)。
        stackNestProgress = nil
        stackNestBook = nil
        stackNestPrimeTask?.cancel()
        stackNestPrimeTask = nil
        cancelStackNestPageInfoTasks()
        Task { [pageLoader] in await pageLoader.releaseAllResources() }
    }

    /// 新しい本を開いたときの、保持冊数の上限による整理(init の prunesTrackedBooksAfterFirstSpread のコメント)。1 度だけ走る。
    /// 中身は以前 init で直接呼んでいたものと同じ(今どこかのウインドウで開いている本は消さない)。
    private func pruneTrackedBooksIfPending() {
        guard pendingTrackedBooksPrune else { return }
        pendingTrackedBooksPrune = false
        readingStates.pruneIfNeeded(
            maxTrackedBooks: max(Int(preferences.maxTrackedBooksCount), 1),
            // この本は開いている本の一覧に載っているはずだが、外れた後に呼ばれても消さないよう明示的に足す。
            excludingBookIDs: Self.openBookIDs.union([openBookRegistryID])
        )
    }

    /// 保存データ・環境設定の知らせの購読をすべて外す(releaseResources から。後始末の後は何にも反応しない)。
    private func stopObservingChanges() {
        let center = NotificationCenter.default
        for observer in [bookmarksChangeObserver, readingStatesDeleteObserver, layoutDataChangeObserver, metadataChangeObserver] {
            if let observer { center.removeObserver(observer) }
        }
        bookmarksChangeObserver = nil
        readingStatesDeleteObserver = nil
        layoutDataChangeObserver = nil
        metadataChangeObserver = nil
        singlePageAspectRatioThresholdObserver = nil
        pageImageCacheLimitObserver = nil
        nestedArchiveMemoryLimitObserver = nil
        displayLanguageObserver = nil
    }

    deinit {
        #if DEBUG
        DebugLiveInstances.didRelease("ViewerViewModel")
        #endif
        // releaseResources()が走っていれば、そこで既に減らしてある。
        if !hasReleasedResources {
            Self.unregisterOpenBook(openBookRegistryID)
        }
        if let bookmarksChangeObserver {
            NotificationCenter.default.removeObserver(bookmarksChangeObserver)
        }
        if let readingStatesDeleteObserver {
            NotificationCenter.default.removeObserver(readingStatesDeleteObserver)
        }
        if let layoutDataChangeObserver {
            NotificationCenter.default.removeObserver(layoutDataChangeObserver)
        }
        if let metadataChangeObserver {
            NotificationCenter.default.removeObserver(metadataChangeObserver)
        }
    }

    // MARK: - 開いている本の一覧

    // 以前はここに開いている本の冊数(openBookCount)もあり、サイドパネルのリソースモニタが「n 冊開いています」と出していた。
    // 2026-10-11 からモニタはメモリの内訳(MemoryUsageRegistry)で本を 1 冊ずつ出すので、冊数は無くした。

    /// いま開いている本のbookID → 開いているウインドウ/タブの数(同じ本を複数のウインドウで
    /// 開けるため件数で持つ)。LibraryDataPrunerが「開いている本の読書位置は消さない」ために
    /// 見る(監査で指摘: 開いている本の行を消すと、そのViewerViewModelが削除済みの
    /// オブジェクトへ書き続ける)。initで足しreleaseResources()
    /// (無ければdeinit)で引く。`nonisolated`なロックなのはdeinitがactor隔離の外で走るため。
    private nonisolated static let openBookIDRegistry = OSAllocatedUnfairLock(initialState: [String: Int]())
    nonisolated static var openBookIDs: Set<String> { openBookIDRegistry.withLock { Set($0.keys) } }

    private nonisolated static func registerOpenBook(_ bookID: String) {
        openBookIDRegistry.withLock { $0[bookID, default: 0] += 1 }
    }

    private nonisolated static func unregisterOpenBook(_ bookID: String) {
        openBookIDRegistry.withLock { registry in
            guard let count = registry[bookID] else { return }
            if count <= 1 {
                registry[bookID] = nil
            } else {
                registry[bookID] = count - 1
            }
        }
    }

    /// リソースモニタ向けに、この本のメモリキャッシュとメモリ常駐の状態を取る。
    /// 1秒ごとに呼ばれる想定。PageLoaderの帳簿を読むだけで、画像には触れない。
    ///
    /// 読み方向も渡すのは、モニタの帯が「前のページ/後のページ」を画面のどちら側に並べるかを
    /// 読み方向に合わせるため(右開きなら後のページが左)。
    func resourceSnapshot() async -> ResourceMonitorSnapshot {
        let statistics = await pageLoader.cacheStatistics()
        return ResourceMonitorSnapshot(
            statistics: statistics,
            memoryOwnerID: pageLoader.memoryOwnerID,
            pageIDs: book.pages.map(\.id),
            currentIndex: currentIndex,
            prefetchRadius: max(Int(preferences.prefetchPageCount), 0),
            displayedPageCount: lastDisplayedPageRange?.count ?? max(currentImages.count, 1),
            isRightToLeft: readingDirection == .rightToLeft
        )
    }

    // MARK: - ツールバーの表示名(ユーザー要望: メタデータを登録済みならファイル名の代わりに
    // 「[著者] タイトル」を表示する)

    /// displayTitleを、現在のDBの登録内容から作り直す。init、およびメタデータ変更通知から呼ぶ。
    ///
    /// タイトルが未登録(空文字)の場合は、著者だけが登録されていてもファイル名表示のままにする。
    /// 「[著者] 」だけを表示しても本の識別には役立たず、ユーザー要望も「タイトルが登録されて
    /// いる場合」を前提に2パターンだけを挙げているため。
    private func refreshDisplayTitle() {
        // 後始末の後は DB(メタデータ)に触れない(表示言語の知らせから 1 ホップ遅れて届くことがある。reloadLayoutData と同じ)。
        guard !hasReleasedResources else { return }
        // 変わったときだけ代入する(2026-09-25 の監査)。`@Published` は同じ値でも代入のたびに発火するので、本を問わない
        // メタデータの知らせ(メタデータ生成が 500 冊ずつ書くたび)で、開いている全冊のビューアが描き直されていた。
        let title = resolvedDisplayTitle()
        if title != displayTitle { displayTitle = title }
    }

    private func resolvedDisplayTitle() -> String {
        // DBの登録が最優先。無ければ、シークレットウインドウでファイルから読んだメモリ上の
        // メタデータ(ephemeralMetadata)を使う。
        let rawTitle: String
        let rawAuthor: String
        if let metadata = metadataStore.metadata(forBookID: book.id) {
            rawTitle = metadata.title
            rawAuthor = metadata.author
        } else if let metadata = ephemeralMetadata {
            rawTitle = metadata.title
            rawAuthor = metadata.author
        } else {
            return book.displayName(locale: preferences.effectiveLocale)
        }
        let title = rawTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else {
            return book.displayName(locale: preferences.effectiveLocale)
        }
        let author = rawAuthor.trimmingCharacters(in: .whitespaces)
        return author.isEmpty ? title : "[\(author)] \(title)"
    }

    /// 「前回表示したページから再開しますか?」の確認ダイアログへの回答を反映する。
    /// shouldResume が false のときは先頭ページへジャンプし直す。
    func confirmResumeFromLastPage(_ shouldResume: Bool) {
        needsResumeConfirmation = false
        if !shouldResume {
            jump(toPageIndex: 0)
        }
    }

    var pageCount: Int { book.pages.count }

    /// forward: true = 物語的に「次のページ」へ進む、false = 「前のページ」へ戻る
    /// 前進のステップ数はforwardStepSize(from:fallback:)参照(EPUB/DB由来の明示指定が
    /// baseIndexにあればそれを優先し、無ければ「今表示している画像の枚数」に近似する。
    /// 横長画像で単ページ表示になっている場合は1枚分だけ進むようにするため。見開き設定でも
    /// 常に2ページ分ずれるわけではない)。後退のステップ数はbackwardStepSize(from:fallback:)
    /// 参照(「今表示している画像の枚数」をそのまま歩幅に使うと、baseIndexが待ち行列中の
    /// 未表示の目的地を指している場合や、直前の見開きの実際の枚数と食い違う場合に不具合が
    /// 起きるため、別ロジックにしている)。
    func advance(forward: Bool) {
        // まだ表示できていない待ち行列中の目的地があれば、そこを起点に次の目的地を計算する
        // (currentIndexは、待ち行列の処理がまだ追いついていない古い値のことがあるため)。
        let baseIndex = pageFlipQueue.last ?? currentIndex
        // 「今表示している画像の枚数」(currentImages.count)は、待ち行列が空でない間は
        // baseIndex(=次に着地する予定の、まだ表示できていない目的地)ではなく、現在画面に
        // 出ている別のページ(処理待ちのアニメーション途中のコマ、または古いページ)の枚数を
        // 指してしまっている。スクロールホイールで素早く連続してページ送りすると、この
        // ズレたforwardStepでbaseIndexへ加算してしまい、EPUB/DBのpage-spread-left/right
        // 指定を持つページの組の片方(特に「見開き右」ページ)だけへ直接着地することがあった
        // (本来は必ずその直前のページとセットで着地しなければならない)。結果、着地後に
        // currentSoleImageForcedSpreadPosition(EPUB仕様6.1.4節)が働き、実際には組になる
        // ページが存在するにもかかわらず、片割れを空白ページとして描画してしまっていた
        // (ユーザー報告: epubやレイアウト情報がある本で、スクロールホイールを高速で回して
        // ページ送りし、止まった際に見開きの半分が空白ページになる)。
        // forwardStepSize(from:fallback:)はbackwardStepSize(from:fallback:)と同じ考え方で、
        // baseIndex自身にEPUB/DB由来の明示指定があるときはそれを同期的に使って正しい歩幅を
        // 決め、明示指定が無い(横長画像ヒューリスティックの判定に画像読み込みが必要な)場合
        // だけ、従来通りcurrentImages.countへフォールバックする。
        let forwardStep = forwardStepSize(from: baseIndex, fallback: max(currentImages.count, 1))
        if forward {
            if baseIndex + forwardStep < book.pages.count {
                enqueuePageFlip(to: baseIndex + forwardStep)
            } else if pageFlipQueue.isEmpty {
                // アニメーションで通過中(待ち行列に処理待ちが残っている)にページ境界へ
                // 達した場合、次の本への移動などの境界処理は待ち行列が空になってから、
                // あらためてこの関数が呼ばれたときに行う(ここでは何もしない)。
                handleForwardBoundary()
            }
        } else {
            let step = backwardStepSize(from: baseIndex, fallback: forwardStep)
            if baseIndex - step >= 0 {
                enqueuePageFlip(to: baseIndex - step)
            } else if baseIndex != 0 {
                enqueuePageFlip(to: 0)
            } else if pageFlipQueue.isEmpty {
                handleBackwardBoundary()
            }
        }
    }

    /// advance(forward: false)(前のページへ戻る)のステップ数を決める。
    ///
    /// 経緯(ユーザー報告): 「今表示している画像の枚数」をそのまま戻り幅に使っていたところ、
    /// レイアウト自動計算(3.1節)などでパリティがずれ、見開きの並びの途中に単独ページが
    /// 1枚だけ挟まっているケース(例: …見開きA/B, 単独C, 見開きD/E…)で、見開きD/Eの表示中に
    /// 「前のページへ戻る」と、今表示中の枚数(2枚)をそのまま戻り幅に使ってしまうため、
    /// 単独ページCを飛び越えて見開きB(実際にはAとのペアの後半)へ直接着地してしまっていた
    /// (Cが未表示のまま、Bが「見開きの片方だけ表示され反対側は空白」という誤った見た目に
    /// なる不具合も併発していた)。
    ///
    /// 正しい戻り幅は、今表示中の枚数ではなく、baseIndexの直前にある見開きが実際に何枚で
    /// 構成されているか(baseIndex-2とbaseIndex-1がshouldPairWithNextPageと同じ基準で
    /// ペアと判定されるか)によって決まる。shouldPairWithNextPage自体は横長画像ヒューリス
    /// ティックのフォールバックのために画像の読み込み(非同期)を必要とするが、advance自体は
    /// 同期的なAPIのため画像を読み込めない。ただし、layoutHint(at:)(EPUB/DB由来の明示指定)
    /// だけで判定がつく場合は画像を読み込む必要が無い(shouldPairWithNextPageのコメント
    /// 参照: currentPosition/nextPositionのどちらかでも非nilなら、横長ヒューリスティックの
    /// フォールバックまで行かずに結論が出る)。そのため、明示指定だけで判定できる範囲はここで
    /// 同期的に正しく計算し、判定できない(どちらの位置にも明示指定が無く、横長ヒューリス
    /// ティックの結果を画像無しに知りようが無い)場合だけ、従来通りの近似(fallback。今表示中の
    /// 枚数)にフォールバックする。
    private func backwardStepSize(from index: Int, fallback: Int) -> Int {
        // 規則の本体はSpreadPairing。明示指定で決まらないときにwideImageCache
        // (一度でも表示したページの横長判定)を見て、それも無ければfallbackへ落とす。
        //
        // 経緯(ユーザー報告): 1ページ目が横長画像で単独ページ、2ページ目以降は縦長画像で
        // 通常通り2ページずつ組になる本で、見開き表示中に「前のページへ戻る」を実行すると、
        // 本来は間にある単独ページ(1ページ目)を経由して2ページ目が単独表示されるべきところ、
        // このキャッシュが無い頃は「今表示中の枚数(2枚)」をそのまま戻り幅として使う近似に
        // 頼っており、1ページ目・2ページ目をまとめて飛び越えてしまっていた。
        SpreadPairing.backwardStepSize(
            from: index, fallback: fallback, displayMode: displayMode,
            readingDirection: readingDirection, hint: { self.layoutHint(at: $0) },
            cachedIsWide: { self.cachedIsWideImage(at: $0) }
        )
    }

    /// advance(forward: true)(次のページへ進む)のステップ数を決める。backwardStepSizeの
    /// 前進版(コメント参照)。
    ///
    /// 経緯(ユーザー報告): 以前はadvance(forward:)が常にforwardStep = currentImages.count
    /// (今表示している画像の枚数)をそのままbaseIndexへの加算幅に使っていた。baseIndexは
    /// 「待ち行列中の目的地(まだ表示できていない、これから着地する予定の位置)」なのに対し、
    /// currentImages.countは「現在画面に実際に出ているページ(待ち行列の処理がまだ追いついて
    /// いない、別の位置のことがある)」の枚数であり、スクロールホイールなどで素早く連続して
    /// advanceが呼ばれる(画像の読み込みが追いつく前に次のadvanceが呼ばれる)と、この2つが
    /// 指す位置がずれる。ずれたforwardStepでbaseIndexに加算すると、EPUB/DB由来の
    /// page-spread-left/right指定を持つページの組の片方(特に「見開き右」側)へ、相方の
    /// ページを経由せずに直接着地してしまうことがあり、着地後にcurrentSoleImageForced-
    /// SpreadPositionが働いて本来組になるはずのページを空白扱いにしてしまっていた
    /// (epubやレイアウト情報がある本で、スクロールホイールを高速で回してページ送りし、
    /// 止まった際に見開きの半分が空白ページになる)。
    ///
    /// backwardStepSizeと同じく、baseIndex自身とその次のページ(baseIndex+1)がEPUB/DB由来の
    /// 明示指定だけで判定できる範囲はここで同期的に正しく計算し(shouldPairWithNextPageと
    /// 同じ基準)、判定できない(どちらにも明示指定が無く、横長ヒューリスティックの結果を
    /// 画像無しに知りようが無い)場合だけ、従来通りの近似(fallback)にフォールバックする。
    private func forwardStepSize(from index: Int, fallback: Int) -> Int {
        // 規則の本体はSpreadPairing。以下のコメントは、その中のisDisplayedIndexと
        // cachedIsWideの使い分けがなぜこの順序なのかの経緯。
        //
        // indexが現在実際に表示中のページ(currentIndex)と一致する場合、fallback
        // (max(currentImages.count, 1)、advance参照)は「今まさに画面に出ている、実際の
        // 表示状態」をそのまま表しているため、wideImageCacheによる横長判定だけの予測より
        // 優先して信頼できる。
        //
        // 経緯(ユーザー報告): shouldPairWithNextPageには、直前に表示していたページを新しい
        // ペアの相方として再利用しない制約(previousDisplayedRange、lastDisplayedPageRangeの
        // コメント参照)を追加した。この制約により、横長画像でなくても「直前の見開きの相方
        // だった」という理由で単ページ化されることがあるが、wideImageCache単体の判定
        // (indexのページ自身が横長かどうか)はこの制約を知らないため、実際には単ページ化
        // されているページを「横長ではないから次と組むはず」と誤って予測し、本来1ページだけ
        // 進むべきところを2ページ分進めて次のページを飛び越えてしまっていた。fallbackは
        // その制約も含めて実際にレンダリングされた結果(currentImages.count)をそのまま使うため、
        // この問題が起きない。
        //
        // indexが現在表示中のページと一致しない(スクロールホイールなどで素早く連続して
        // advanceが呼ばれ、待ち行列に複数の目的地が積まれている)場合は、fallbackの元になる
        // currentImages.countが「今画面に実際に出ている(baseIndexとは別の、処理待ちの)ページ」
        // の枚数を指してしまうため信頼できない(advance内のforwardStepのコメント参照)。
        // この場合に限り、wideImageCacheを参照する(indexのページを過去に一度でも表示して
        // いれば、shouldPairWithNextPageと同じ基準(indexのページ自身が横長かどうか)で、
        // fallbackよりはましな判定ができる。前述のpreviousDisplayedRangeによる制約までは
        // 反映できないため完全ではないが、素の近似よりは精度が高い)。キャッシュにも判定結果が
        // 無い場合だけ、従来通りの近似(fallback)にフォールバックする。
        return SpreadPairing.forwardStepSize(
            from: index, fallback: fallback, pageCount: book.pages.count,
            isDisplayedIndex: index == currentIndex, displayMode: displayMode,
            readingDirection: readingDirection, hint: { self.layoutHint(at: $0) },
            cachedIsWide: { self.cachedIsWideImage(at: $0) }
        )
    }

    /// advance(forward:)から呼ばれる、待ち行列への追加とアニメーション開始。
    private func enqueuePageFlip(to index: Int) {
        guard index != (pageFlipQueue.last ?? currentIndex) else { return }
        pageFlipQueue.append(index)
        guard pageFlipTask == nil else { return }
        pageFlipTask = Task { [weak self] in
            await self?.drainPageFlipQueue()
        }
    }

    /// 待ち行列に積まれた目的地へ移動・表示していく。
    /// 通常のキー入力・ボタンクリックなど「1回だけ」の操作(待ち行列にこの1件しか
    /// 積まれていない場合)は、以前と同じくアニメーションなしで即座に目的のページへ移動する
    /// (見開き表示で2ページ先へ進む場合も、間のページを経由して見せたりはしない)。
    /// スクロールホイールなどで素早く連続して呼ばれ、待ち行列に複数の目的地が積まれている
    /// ときだけ、通過するページも(見開き表示中はその見た目のまま)1ページずつ一瞬表示する。
    private func drainPageFlipQueue() async {
        defer { pageFlipTask = nil }
        let transitSource = flipTransitFrameSource()
        while !pageFlipQueue.isEmpty {
            if pageFlipQueue.count == 1 {
                let target = pageFlipQueue.removeFirst()
                // 目的地は積んだ時点ではページ数の範囲内だが、そこから実際に処理するまでの間に
                // レイアウト変更(除外ページの追加)でbook.pagesが縮んでいることがある。
                // 範囲内へ収め直してから代入する(範囲外のcurrentIndexは、そのまま
                // persistState()で読書位置として保存されてしまう)。
                guard !book.pages.isEmpty else { break }
                currentIndex = min(max(target, 0), book.pages.count - 1)
                persistState()
                await loadCurrentSpread(prefetch: true)
                continue
            }

            let target = pageFlipQueue.removeFirst()
            let isFinalQueueItem = pageFlipQueue.isEmpty
            let direction = target > currentIndex ? 1 : (target < currentIndex ? -1 : 0)
            let generation = pageFlipGeneration
            // 条件を「まだ目的地に着いていない」(currentIndex != target)ではなく
            // 「目的地の手前にいる」と書くこと。**この内側ループにはawait(通過コマの表示と
            // 表示時間のsleep)があり、その間にcurrentIndexが外から書き換わりうる**:
            // プログレスバーのクリック(jump)・1ページずらし(shiftByOnePage)・ループ設定に
            // よる折り返し・レイアウト変更に伴う再配置(reloadLayoutData)のいずれもcurrentIndexを
            // 直接代入する。directionはループに入る時点で固定されるため、目的地を
            // **追い越した**位置へ飛ばされると != の条件は二度と成立せず、currentIndexを
            // 際限なく増減させ続ける無限ループになっていた(ビューアが固まり、pageFlipTaskが
            // nilに戻らないため以後のページ送りも一切効かなくなり、範囲外のインデックスが
            // persistState()で読書位置として保存される)。
            //
            // あわせて、cancelPendingPageFlip()は待ち行列を空にするだけでこのループを止め
            // られなかったため、世代番号でも中断できるようにする。
            // 最後の条件は、上と同じ「進んでいる間にbook.pagesが縮む」場合への備え
            // (目的地が範囲外になっていても、範囲の端で止まる)。
            while direction != 0, generation == pageFlipGeneration,
                  direction > 0 ? currentIndex < target : currentIndex > target,
                  book.pages.indices.contains(currentIndex + direction) {
                currentIndex += direction
                let isLandingFrame = isFinalQueueItem && currentIndex == target
                if isLandingFrame {
                    // 本当に止まったページ: ここでだけ本来のページ組み合わせでの見開きペアリングと
                    // 先読みを行う(通過中のペアリングはあくまで見た目重視の簡易表示のため)。
                    persistState()
                    await loadCurrentSpread(prefetch: true)
                } else {
                    // 通過中のコマ: 先読みは行わないが、見開き表示中は見た目を保つため
                    // このページを含む隣接ページとのペア表示を試みる。
                    await loadTransitFrame(at: currentIndex, flipGeneration: generation, source: transitSource)
                    // このコマの表示時間(下のsleep)を使って、次に表示する予定のページ(と、
                    // 見開き表示中ならそのペア相手)のデコードを先に始めておく(結果は待たない)。
                    // ページによってデコード時間にばらつきがあっても、1コマ分前もって着手して
                    // おくことでその待ち時間が表示中の時間と重なり、回し始めと回し終わりで
                    // 更新間隔がばらつくのを防ぐ。
                    let lookaheadIndex = currentIndex + direction
                    let loader = pageLoader
                    if transitSource == .cachedOnly {
                        // StackNest の本の通過コマは手元に届いている絵だけを出す(loadTransitFrame)ので、次のコマではなく
                        // **着地する先**を先に取り寄せておく(2026-10-19 の実測、1 ページの往復 300 ms: 次のコマを頼んでいたころは、
                        // 着地のページを頼むのが通過の終わり近くになり、最後のキーから着地まで 560 ms。着地する先を頼むと 480 ms)。
                        let destination = pageFlipQueue.last ?? target
                        let shownPageCount = displayMode == .spread ? 2 : 1
                        Task {
                            await loader.prefetch(around: destination, radius: 1, displayedPageCount: shownPageCount)
                        }
                    } else if book.pages.indices.contains(lookaheadIndex) {
                        Task {
                            await loader.prefetch(around: lookaheadIndex, radius: 1)
                        }
                    }
                    try? await Task.sleep(nanoseconds: pageFlipFrameDuration)
                }
            }
        }
    }

    /// ページめくりアニメーションの通過中コマ用の表示。先読みは行わないが、見開き表示中は
    /// (実際に止まったときの見た目に近づけるため)このページと次のページのペア表示を試みる
    /// 横長画像であれば単ページのまま。単ページ表示中は常にこのページ1枚だけを表示する。
    ///
    /// **代入の前に、待っている間に取り消されていないか・ほかの表示が始まっていないかを確かめる**(2026-10-04 の監査 V-1)。
    /// 以前は世代も取り消しも見ずに代入していたので、ホイールで数ページ先まで積んだ最中にジャンプ・1 ページずらし・
    /// 見開きの切り替えをすると、移動先の読み込み(キャッシュからすぐ終わる)の後にこのコマが届き、ページ番号は移動先なのに
    /// 画像は通過ページのまま次の操作まで残った(`currentImages.didSet` が拡大鏡の元画像・相方・1 ページずらしの淡色も
    /// 食い違った枚数で計算する)。`loadCurrentSpread` は `loadGeneration` で古い結果を捨てているので、同じ形にそろえる。
    ///
    /// - Parameter source: 通過コマの絵の取り方(`flipTransitFrameSource`)。
    private func loadTransitFrame(at index: Int, flipGeneration: Int, source: TransitFrameSource) async {
        let spreadGeneration = loadGeneration
        func isStillCurrent() -> Bool {
            !Task.isCancelled && flipGeneration == pageFlipGeneration
                && spreadGeneration == loadGeneration && currentIndex == index
        }
        // StackNest の本では、通過コマのページを取り寄せて待たない: 手元に届いている絵だけを出し、無ければこのコマは何も出さずに
        // 次へ進む(着地のページだけを loadCurrentSpread が取り寄せる。drainPageFlipQueue はその先を先に頼んでおく)。2026-10-19 の
        // 実測: 1 ページの往復に 300 ms かかる StackNest でキーを 30 回続けて押すと、通過する 60 ページを 1 枚ずつ待ったので、着地まで
        // 最後のキーから 12.6 秒(60 回で 33 秒)かかった。相方が届いていないコマも出さない ―― 1 枚だけの見開きがちらつくうえ、出ている
        // 枚数は次の歩幅の手がかりにもなる(SpreadPairing.forwardStepSize の fallback)。
        //
        // ネットワークボリュームの上の本(`.decodesBriefly`)は、手元に無い絵を `transitDecodeBudget` まで待つ(2026-10-25 の
        // ハング・クラッシュの監査 #14)。以前は 1 枚ずつ伸長し終えるまで待ったので、応答の遅い共有ではキーを離した後も長く走った。
        // 速い共有・取り寄せ終えた本では予算の中で伸長が終わるので、通過コマは今までどおり出る。
        let remote = source != .decodes
        let loader = pageLoader
        func transitImage(at page: Int) async -> CGImage? {
            switch source {
            case .decodes:
                return await loader.pageImage(at: page)
            case .cachedOnly:
                return await loader.cachedPageImage(at: page)
            case .decodesBriefly:
                if let cached = await loader.cachedPageImage(at: page) { return cached }
                return try? await FileIO.withDeadline(Self.transitDecodeBudget) { await loader.pageImage(at: page) }
            }
        }
        let loadedFirst = await transitImage(at: index)
        guard let firstImage = loadedFirst, isStillCurrent() else { return }
        var images = [firstImage]
        if shouldPairWithNextPage(at: index, firstImage: firstImage) {
            if let secondImage = await transitImage(at: index + 1) {
                guard isStillCurrent() else { return }
                images.append(secondImage)
                // loadCurrentSpreadと同じ理由でwideImageCacheへ記録しておく(コメント参照)。
                _ = isWideImage(width: secondImage.width, height: secondImage.height, pageIndex: index + 1)
            } else if remote {
                // 相方がまだ届いていない。1 枚だけの見開きは出さない(上のコメント)。
                return
            }
        }
        showImages(images, forIndex: index)
    }

    /// ページ送りの通過コマの絵の取り方(loadTransitFrame)。
    enum TransitFrameSource {
        /// 伸長し終えるまで待つ(ローカルの本)。
        case decodes
        /// 手元にある絵だけ(StackNest の本)。
        case cachedOnly
        /// 手元に無ければ `transitDecodeBudget` まで待つ(ネットワークボリュームの上の本。2026-10-25 の監査 #14)。
        case decodesBriefly
    }

    /// 通過コマ 1 枚の伸長を待つ上限(`.decodesBriefly`)。
    static let transitDecodeBudget: Duration = .milliseconds(100)

    /// この本の通過コマの絵の取り方。ネットワークボリュームかどうかはマウント表だけで決める(共有そのものには触らない。
    /// 読み込み層の隠し設定とは関わらせない)。
    private func flipTransitFrameSource() -> TransitFrameSource {
        if book.isStackNestReference { return .cachedOnly }
        return MountTable.current().isRemote(book.sourceURL) ? .decodesBriefly : .decodes
    }

    /// プログレスバーでのジャンプなど、通過ページの表示が不要な「即座に移動する」操作の前に呼び、
    /// 進行中のページめくりアニメーションの残りをキャンセルする。
    /// (すでに実行中の1コマ分の表示はそのまま完了させ、それ以降の待ち行列だけを空にする。
    ///  Task自体を強制中断すると非同期処理の後始末が複雑になるため、待ち行列を空にして
    ///  自然に終了させる方式にしている)
    private func cancelPendingPageFlip() {
        pageFlipQueue.removeAll()
        // 待ち行列を空にするだけでは、既に走っている1件分のアニメーション(drainPageFlipQueueの
        // 内側ループ)は止まらない。世代番号を進めて、そちらにも中断を伝える。
        pageFlipGeneration &+= 1
    }

    /// 見開きで2ページとも表示しているときの、相方ページ(currentIndex + 1)。単ページ表示中や、
    /// 見開きでも実際には1枚しか出ていない場合(横長画像の自動単ページ化、EPUBの見開き位置指定、
    /// 最終ページなど)はnil。実際に表示している枚数(currentImages.count)で判定する。
    ///
    /// 「今表示している画像」を印で示す一覧 ―― プログレスバーのフィルムストリップ、ページ一覧
    /// パネル、サイドパネルのページモード/本の中身/ブックマーク ―― が**すべて同じ判定**を
    /// 使えるように、ここへ集約している(ユーザー報告: 見開きで2枚表示しているのに印が1枚に
    /// しか付かないのは違和感がある)。サイドパネルはViewerViewModelを直接参照できないため、
    /// ViewerViewがAppState.currentPartnerPageIndexへ橋渡しする。
    var partnerPageIndex: Int? {
        guard currentImages.count > 1 else { return nil }
        let partner = currentIndex + 1
        return book.pages.indices.contains(partner) ? partner : nil
    }

    /// 見開き/単ページ設定にかかわらず、常にちょうど1ページだけ進む/戻る。
    /// 見開きのページの組み合わせ(奇数/偶数ペア)がずれてしまったときに、手動で調整するための操作。
    /// (advanceと違い、ページ境界に達しても隣の本へは移動しない。あくまで微調整用)
    ///
    /// 経緯(ユーザー報告): 例えばページ3・4を見開き表示中に「1枚だけ前の画像へ」を使うと、
    /// ページ2・3の見開きに切り替わることが期待されるが、実際にはページ2が単独ページとして
    /// 表示されていた。原因はloadCurrentSpread/shouldPairWithNextPageが持つ
    /// 「直前に表示していたページ(lastDisplayedPageRange)を新しい組み合わせの相方として
    /// 再利用しない」という制約(そのコメント参照)。この制約自体は、advance(forward:)で
    /// 見開き丸ごと分の「前のページへ戻る」を行った際に、手動でずらした組み合わせの片方
    /// (直前まで別のページと組んでいたページ)を誤って巻き込まないようにするためのものだが、
    /// shiftByOnePageはその制約が想定する操作(advance)ではなく、まさに「組み合わせを1ページ分
    /// 意図的にずらす」ための操作自体であるため、この制約を適用すると新しく組みたいはずの
    /// 相方まで拒否してしまっていた。shiftByOnePage自身の再読み込みに限り、この制約を無視する
    /// ことで、常に新しい組み合わせを素直に(横長判定/レイアウト指定に基づいて)再計算する
    /// ようにする(この呼び出しの結果でlastDisplayedPageRangeは新しい実際の表示範囲に更新される
    /// ため、その後のadvance()では引き続き正しく保護がかかる)。
    func shiftByOnePage(forward: Bool) {
        guard !book.pages.isEmpty, !isPageShiftLocked else { return }
        cancelPendingPageFlip()
        if forward {
            guard currentIndex + 1 < book.pages.count else { return }
            currentIndex += 1
        } else {
            guard currentIndex - 1 >= 0 else { return }
            currentIndex -= 1
        }
        persistState()
        reloadAsync(ignorePreviousDisplayedRange: true)
    }

    /// プログレスバーをクリック/ドラッグした位置のページへ直接ジャンプする。
    /// 着地先はnormalizedAnchorIndexで補正するため、EPUBがpage-spread-rightを指定している
    /// ページを直接指定しても、実際にはその1つ前(組になるページ)へ着地し、正しい組み合わせで
    /// 表示される。
    func jump(toPageIndex index: Int) {
        guard !book.pages.isEmpty else { return }
        cancelPendingPageFlip()
        let clamped = max(0, min(index, book.pages.count - 1))
        let normalized = normalizedAnchorIndex(clamped)
        guard normalized != currentIndex else { return }
        currentIndex = normalized
        persistState()
        reloadAsync()
    }

    /// 数字キー(0〜9)によるページジャンプ用。全ページ数に対する割合(0〜100)を指定し、
    /// 対応するページへジャンプする(0なら先頭ページ、90なら全ページ数の90%に相当するページ)。
    /// 実際の着地先の補正・境界チェックはjump(toPageIndex:)にそのまま委譲する。
    func jump(toPercentile percentile: Int) {
        guard !book.pages.isEmpty else { return }
        jump(toPageIndex: PageLanding.pageIndex(forPercentile: percentile, pageCount: book.pages.count))
    }

    /// 現在表示中の見開きに、EPUBのpage-spread-left/right/rendition:page-spread-center指定
    /// (またはDB由来の同等の設定。3.2節で明示的に設定したもの)を持つページが含まれている間はtrue。
    /// この状態で「1ページだけ送る」調整を行うと、明示的に指定したページの組み合わせが
    /// 崩れてしまうため、shiftByOnePage()自体が何もしない。
    var isPageShiftLocked: Bool {
        guard displayMode == .spread, book.pages.indices.contains(currentIndex) else { return false }
        if layoutHint(at: currentIndex) != nil { return true }
        let partnerIndex = currentIndex + 1
        guard currentImages.count > 1, book.pages.indices.contains(partnerIndex) else { return false }
        return layoutHint(at: partnerIndex) != nil
    }

    /// 見開き/単ページを切り替える。
    ///
    /// ユーザー要望による方針転換: 以前は、EPUB/PDFのファイル側が見開きを強制している間、および
    /// BookLayoutSettingsに見開き強制が設定されている間、この操作自体を無効化(グレーアウト)して
    /// いた。現在はファイル側の指定もDBの初期値として取り込むだけの扱いになったため、
    /// 「取り込んだ結果ユーザーが何も変更できなくなる」ことがないよう、ロックは廃止した。
    ///
    /// そのうえで、BookLayoutSettingsに見開き強制が設定されている本では、切り替えた結果を
    /// BookReadingState(この本を最後にどう表示していたか)ではなくBookLayoutSettings側へ
    /// 書き戻す。そうしないと、本を開き直すたびに初期化時の優先順位(BookLayoutSettings >
    /// BookReadingState)により元の強制値へ戻ってしまい、切り替えが保存されない。
    ///
    /// 切り替えたら着地の補正を掛け直し、「同じ位置の描き直し」として組み直す(2026-10-04 の監査 V-10)。
    /// 上書きのある本は書いた知らせ → reloadLayoutData で組み直されていたが、上書きの無い本(自窓のトグルだけで
    /// 変わる本)はそのままだった ―― 単ページで「見開きの2枚目」指定のページ(V-5 の直しで単ページでは寄せなく
    /// なった)から見開きへ切り替えると、そのページを起点にして片側が空白の見開きになる。補正の掛け方は
    /// reloadLayoutData の focus 無しの読み直しと同じ(条件1だけ。honorsPredecessorClaim のコメント参照)
    /// にして、上書きの有無で結果が変わらないようにしてある。ignorePreviousDisplayedRange: true なのも同じ理由
    /// (単ページで表示していたページが新しい組の相方になる ―― 「直前に表示したページを相方にしない」制約を
    /// 当てると組めない)。
    func toggleDisplayMode() {
        resetPinchZoom()
        cancelPendingPageFlip()
        displayMode = (displayMode == .spread) ? .single : .spread
        if skipsPersistence { hasUserChangedDisplayModeInMemory = true }
        if bookLayoutSettings?.forcedDisplayMode != nil, !skipsPersistence {
            layoutStore.setForcedDisplayMode(for: book, displayMode)
        }
        currentIndex = normalizedAnchorIndex(currentIndex, honorsPredecessorClaim: false)
        persistState()
        reloadAsync(ignorePreviousDisplayedRange: true)
    }

    /// 本単位で記憶された、古いスキャン本を白黒補正して表示する機能(ユーザー要望)のON/OFFを
    /// 切り替える。BookLayoutSettings側へ書き戻す必要が無い(この設定は本ごとの
    /// BookReadingStateにしか持たない)ため、toggleDisplayMode/toggleReadingDirectionと異なり
    /// 書き戻し先の出し分けは無い。
    ///
    /// forcedDisplayMode等(BookLayoutEditorViewModel経由でのみ書き込まれる)と異なり、これは
    /// 表示中のこのビューア自身がBookLayoutSettingsへ直接書き込む初めてのケースのため、
    /// layoutStoreへの書き込み(他ウインドウにも影響しうる永続化)と、pageLoaderへの反映+
    /// 再表示(このウインドウの見た目を即座に更新する)を両方その場で行う。layoutStore書き込みは
    /// Notification.Name.layoutDataDidChange経由でreloadLayoutDataも呼び出すが、そちらは
    /// isContrastCorrectionEnabledが既にここで更新済みのため差分無しの無害な再確認になるだけ
    /// (reloadLayoutDataのコメント参照)。
    func toggleContrastCorrection() {
        let newValue = !isContrastCorrectionEnabled
        isContrastCorrectionEnabled = newValue
        // シークレットウインドウでは本ごとの設定として保存しない(この本を開いている間だけ効く)。
        if skipsPersistence { hasUserChangedContrastCorrectionInMemory = true }
        if !skipsPersistence {
            layoutStore.setContrastCorrectionEnabled(for: book, newValue)
        }
        let loader = pageLoader
        startRedraw { viewer in
            await loader.setContrastCorrectionEnabled(newValue)
            // reloadLayoutDataと同じ理由でignorePreviousDisplayedRange: true。ここも
            // 「同じ位置の描き直し」であってページ送りではないため、直前に表示していたページ
            // (=いま描き直そうとしている見開きそのもの)を相方から外してはいけない
            // (reloadLayoutDataの経緯のコメント参照)。
            await viewer.loadCurrentSpread(ignorePreviousDisplayedRange: true)
        }
    }

    /// 「同じ位置の描き直し」のTaskを投げ、終わるまでredrawTasksに控えておく(redrawTasksのコメント参照)。
    /// 以前の`Task { [weak self] in guard let self else { return } ... }`と同じく、selfは弱く捕まえて
    /// 走り出す時点で取り直す(閉じた本のビューアを描き直しのためだけに生かさない)。
    private func startRedraw(_ body: @escaping @MainActor (ViewerViewModel) async -> Void) {
        let id = nextRedrawTaskID
        nextRedrawTaskID &+= 1
        // メインアクター上で作ったTaskは、この関数が戻るまで走り出さない。
        // 下の辞書への登録は、Task自身の後始末(登録の削除)より必ず先に済む。
        redrawTasks[id] = Task { [weak self] in
            guard let self else { return }
            await body(self)
            self.redrawTasks[id] = nil
        }
    }

    /// 読み方向を切り替える。ロックを廃止した理由と、BookLayoutSettings側へ書き戻す理由は
    /// toggleDisplayMode()と同じ(そちらのコメント参照)。
    func toggleReadingDirection() {
        hasUserChangedReadingDirection = true
        resetPinchZoom()
        readingDirection = (readingDirection == .rightToLeft) ? .leftToRight : .rightToLeft
        if bookLayoutSettings?.readingDirectionOverride != nil, !skipsPersistence {
            layoutStore.setReadingDirectionOverride(for: book, readingDirection)
        }
        // 明示指定の無い本では、表示中の画像は変わらず並びだけがViewer側で反転するので読み直しは要らない。
        // 近くに見開きの指定があると、どちらが「2枚目」かが読み方向で入れ替わる(SpreadPairing の型コメント)ので、
        // 着地を補正して組み直す(2026-10-04 の監査 V-10。以前は読み直さず、上書きの無い本では組が古い向きのまま
        // 残った ―― 上書きのある本は知らせ → reloadLayoutData で組み直されていた)。
        if displayMode == .spread, hasSpreadHint(near: currentIndex) {
            currentIndex = normalizedAnchorIndex(currentIndex, honorsPredecessorClaim: false)
            persistState()
            reloadAsync(ignorePreviousDisplayedRange: true)
            return
        }
        persistState()
    }

    /// `index` とその前後 1 ページのどれかに見開きの明示指定があるか(toggleReadingDirection が組み直すかどうかの判定)。
    private func hasSpreadHint(near index: Int) -> Bool {
        ((index - 1)...(index + 1)).contains { layoutHint(at: $0) != nil }
    }

    func cycleScalingMode() {
        resetPinchZoom()
        scalingMode = scalingMode.next
        persistState()
    }

    /// メニューバーの「表示モード切替」サブメニューから、特定のモードへ直接切り替えるために使う
    /// (cycleScalingModeが常に「次のモード」へ進めるのに対し、こちらは指定したモードへ直接移る)。
    func setScalingMode(_ mode: ScalingMode) {
        guard scalingMode != mode else { return }
        resetPinchZoom()
        scalingMode = mode
        persistState()
    }

    /// ページ一覧(グリッド)のセルや、プログレスバーのホバープレビュー用の軽量なサムネイル取得。
    /// @Publishedプロパティを経由しないため、1件の読み込みがViewerViewModel全体を
    /// 購読している他のView(ページ本体の巨大な画像領域や他のセルなど)の再描画を
    /// 引き起こさない。(実体のキャッシュはPageLoaderのNSCacheが担うので、
    /// 呼び出し側でThumbnailを保持しておけば、二重にキャッシュすることにはならない)
    func loadThumbnail(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.thumbnail(at: index)
    }

    /// ページ一覧(グリッド)用。セルの大きさに合わせた解像度でサムネイルを返す
    /// (ぼやけ対策。PageLoader.gridThumbnail参照)。maxPixelSizeは呼び出し側で計算・量子化する。
    /// その番号のページの鍵(PageRef.sortKey)。範囲外なら nil。
    func pageKey(at index: Int) -> String? {
        book.pages.indices.contains(index) ? book.pages[index].sortKey : nil
    }

    /// その鍵のページの、今の並びでの番号。並びに無い(除外された・消えた)なら nil。
    ///
    /// パネル・確認を待つ間に別のウインドウでページの並びが変わると、待つ前に取った番号は別のページを指す。待つ前に鍵を控え、
    /// 待った後にこれで番号へ引き直す(2026-10-04、状態と画面の監査 V-12。docs/07「ブックマーク」の「ページは鍵で突き合わせる」)。
    func pageIndex(forPageKey key: String) -> Int? {
        book.pages.firstIndex { $0.sortKey == key }
    }

    func loadGridThumbnail(at index: Int, maxPixelSize: CGFloat) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.gridThumbnail(at: index, maxPixelSize: maxPixelSize)
    }

    /// ページ一覧(グリッド)のセルにカーソルをホバーしたときの拡大プレビュー用
    /// (ユーザー要望。ThumbnailGridView参照)。loadThumbnail(at:)は軽量版(進捗バー用の
    /// 低解像度)で、そのまま拡大表示すると粗くなるため、こちらはビューアと同じ解像度
    /// (ImageDecoder.pageMaxPixelSize)の画像を返す。BookLayoutEditorViewModel.pageImage
    /// (rawIndex:)と同じ考え方(ホバーしたときだけ呼ばれる想定で、常時読み込むと重くなるため)。
    /// サムネイルにカーソルを合わせたときの拡大プレビュー用の画像。ポップオーバーの
    /// 枠に合わせた解像度(AppPreferences.thumbnailHoverPreviewPixelSize)でデコードする。
    /// 以前は原寸のpageImage(at:)を使っていた(同プロパティのコメント参照)。
    /// ディスクキャッシュには載せない(PageLoader.gridThumbnailのusesDiskCache参照)。
    /// - Parameter isHovered: 利用者がいまホバーしているプレビューか(StackNest の本では表示の列で取り寄せる ――
    ///   PageLoader.gridThumbnail の asksAsDisplay)。環境設定「表示中のサムネイルの拡大画像を先読み」の先読みは false。
    func loadPreviewImage(at index: Int, isHovered: Bool = true) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.gridThumbnail(
            at: index, maxPixelSize: preferences.thumbnailHoverPreviewPixelSize, usesDiskCache: false,
            asksAsDisplay: isHovered
        )
    }

    func pageImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.pageImage(at: index)
    }

    // MARK: - 画像のエクスポート(要望)

    /// 「このページをエクスポート」で書き出す画像データと、その拡張子。
    ///
    /// バグ修正(コード読みで発見。ユーザー報告ではない): 以前はここが
    /// `pageLoader.rawImageData(at:)`をそのまま返しており、**PDFの本では必ずnilになって
    /// いた**。あちらはPageSourceが`.pdf`のとき「実際には呼ばれない」前提でnilを返す
    /// プレースホルダーで(PageLoader.rawData(for:)のコメント参照)、PDFのページ画像は
    /// 別経路(renderPDFPage)で描画されるため。結果として、PDFの本でコンテキストメニューや
    /// ファイルメニューから「このページをエクスポート」を選ぶと、保存先を選んだあとで必ず
    /// 「画像を読み込めませんでした」になっていた。
    ///
    /// PDFも含めて1ページ分を書き出せる窓口は`PageLoader.exportableImage(at:)`として
    /// 既に存在していた(EPUB書き出しの対象へPDFの本を含めたときに作られたもの)ので、
    /// そちらへ委譲する。書き出す拡張子も一緒に返るため、呼び出し側は
    /// PDFのときだけ拡張子を読み替える、といった場合分けを持たずに済む。
    func exportableImage(at index: Int) async throws -> (data: Data, fileExtension: String)? {
        guard book.pages.indices.contains(index) else { return nil }
        return try await pageLoader.exportableImage(at: index)
    }

    /// 上が返すであろう拡張子だけを、画像データを読まずに求める。
    /// 保存先を尋ねるパネルは書き出しより先に出るので、そこに入れる既定のファイル名
    /// (拡張子)を決めるのに使う。PDFのページは、中の画像がJPEGならjpg、可逆形式なら
    /// pngになるため、`ImageExporter.fileExtension(for:)`の「PDFなら常にjpg」では
    /// **中身と拡張子が食い違う**(PNGのデータが.jpgという名前で保存される)。
    func exportableImageFileExtension(at index: Int) async throws -> String? {
        guard book.pages.indices.contains(index) else { return nil }
        return try await pageLoader.exportableImageFileExtension(at: index)
    }

    /// 「見開きを結合してエクスポート」で、2枚の画像を合成するために使う、ダウンサンプリング
    /// しないフルサイズの画像。
    func fullResolutionImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.fullResolutionImage(at: index)
    }

    /// 「原寸大」のウインドウに出す、表示用より大きい元の寸法の画像(PageLoader.actualSizeImage)。表示用と同じなら nil。
    func actualSizeImage(at index: Int) async -> CGImage? {
        guard book.pages.indices.contains(index) else { return nil }
        return await pageLoader.actualSizeImage(at: index)
    }

    /// 保存データの変更の知らせ(`.bookmarksDidChange` / `.layoutDataDidChange`)がこの本に関わるか。`"bookID"` があればその本だけ、
    /// 付け替えの知らせ(`BookRelocationPlan.relocatedBookIDsUserInfoKey`)ならそこに入っている本だけ、どちらも無い知らせ
    /// (全件のリセット・読み込み)はすべての本に関わる。
    nonisolated static func notificationConcerns(_ bookID: String, _ notification: Notification) -> Bool {
        if let changedBookID = notification.userInfo?["bookID"] as? String { return changedBookID == bookID }
        if let relocated = notification.userInfo?[BookRelocationPlan.relocatedBookIDsUserInfoKey] as? Set<String> {
            return relocated.contains(bookID)
        }
        return true
    }

    // MARK: - ブックマーク

    /// - Parameter prefetched: 呼び出し側が取ったばかりの Bookmark の全件(本を開いた直後。init のコメント)。nil ならここで取る。
    private func reloadBookmarks(prefetched: [Bookmark]? = nil) {
        // 後始末の後は DB に触れない(reloadLayoutData と同じ)。
        guard !hasReleasedResources else { return }
        let bookID = book.id
        // #Predicateでの絞り込み(旧実装)が、レイアウト変更直後などに0件を誤って返すことがある
        // 不具合が実機で確認された(LayoutStore.pageOverrides(forBookID:)のコメント参照)ため、
        // 絞り込み無しで全件取得してからSwift側でfilter・sortする。
        let all = prefetched ?? (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
        let mine = all.filter { $0.bookID == bookID }
        // ページ番号は鍵から**毎回**導出し直す(Bookmark.pageKey参照)。init時に一度だけでは
        // 足りない ―― ページの並べ替え・除外は
        // 本を開いたまま起きるため、そのたびに番号を振り直さないと、鍵は正しいのに番号だけが
        // 古い並びのまま残り、**別のページにブックマークが付いているように見える**
        // (実機で確認した不具合)。鍵を持たない行(1.36以前・本を開かずに追加された行)は、
        // ここでも必ず従来順で鍵へ変換する。
        let currentOrderedKeys = book.pages.map(\.sortKey)
        // ephemeralBookmarks(シークレットウインドウで目次から取り込んだ分。DBには無い)も
        // 一緒に解決する。どのModelContextにも属さないため書き込みの心配は無いが、
        // persists: falseでは書き換えられないので、下の対応表経由で番号を反映する。
        let targets = mine + ephemeralBookmarks
        // 従来順の鍵は、鍵を持たない行があるときだけ作る(resolveKeys が読むのはその行だけ。表示の切り替えの監査の 13、
        // 2026-09-27 ―― 以前は本を開くたび・レイアウトを読み直すたびに全ページを従来順で並べ直していた。init の
        // legacyOrderedKeys のコメント)。作る式は以前のまま。
        let legacyOrderedKeys: [String]
        if targets.contains(where: { $0.pageKey == nil }) {
            legacyOrderedKeys = EffectivePageOrder.orderedPages(
                for: rawPages, pageOrderSource: book.pageOrderSource,
                pageOrderOverride: bookLayoutSettings?.pageOrderOverride,
                excludedKeys: Set(pageLayoutStates.filter { $0.value == .excluded }.map(\.key)),
                usesLegacyOrder: true
            ).map(\.sortKey)
        } else {
            legacyOrderedKeys = []
        }
        let (resolved, didChange) = BookmarkStore.resolveKeys(
            for: targets, legacyOrderedKeys: legacyOrderedKeys,
            currentOrderedKeys: currentOrderedKeys, persists: !skipsPersistence
        )
        if didChange { try? modelContext.save() }
        // DBへ書けないウインドウ(シークレット・その場限りの本)では、resolveKeysは行を
        // 書き換えず「あるべき番号」を対応表で返すだけ(persists: false)。共有ModelContextの
        // マネージドオブジェクトをsave()せずに書き換えることもできない ―― mainContextは
        // 自動保存されるため、書き換えた時点で実質DBへ書いたのと同じになる。そこで、番号が
        // ずれている行だけ、表示・ジャンプ用の独立したコピー(どのModelContextにも属さない。
        // ephemeralBookmarksと同じ扱い)へ差し替えて、対応表の番号を反映する。シークレット
        // ウインドウのブックマークは表示とジャンプ専用(追加・削除はUIとaddBookmark側の
        // 両方で無効化済み)なので、コピーで害は無い。
        // 通常ウインドウ(persists: true)ではresolveKeysが行そのものを書き換えるため、
        // ずれは常に0件で、この差し替えは起きない(挙動は従来と完全に同じ)。
        let displayed = mine.map { bookmark -> Bookmark in
            guard let resolvedIndex = resolved[bookmark.id], resolvedIndex != bookmark.pageIndex else {
                return bookmark
            }
            let copy = Bookmark(
                bookID: bookmark.bookID, pageIndex: resolvedIndex, pageKey: bookmark.pageKey,
                name: bookmark.name, isEpubDerived: bookmark.isEpubDerived
            )
            copy.id = bookmark.id
            copy.createdAt = bookmark.createdAt
            copy.updatedAt = bookmark.updatedAt
            return copy
        }
        // ephemeralBookmarksはコピー不要で、番号を直接振り直せる(上記の通りDBとは無関係)。
        for bookmark in ephemeralBookmarks {
            if let resolvedIndex = resolved[bookmark.id], resolvedIndex != bookmark.pageIndex {
                bookmark.pageIndex = resolvedIndex
            }
        }
        // シークレットウインドウでファイルから読んだ分(ephemeralBookmarks。DBには無い)も合成する。
        //
        // **今の並びに鍵の無いブックマーク(除外したページのもの)は出さない**(2026-10-04、監査 V-4)。resolveKeys はそれらの番号を
        // 据え置くので、以前は詰まった並びの同じ番号 ―― 隣の別のページ ―― に印・ページ一覧の「削除」・メニューの一覧が出て、
        // そこでの「追加」は番号の重複で黙って何もせず、トグルは隠れたページのブックマークを消し、一覧から飛ぶと別のページへ着いた。
        // 行は残る(除外を解けば戻る。「ブックマーク・レイアウトの編集」ウインドウでは除外ページの行に出る)。鍵の無い古い行は
        // 判定できないので今までどおり出す。
        let presentKeys = Set(currentOrderedKeys)
        let combined = displayed + ephemeralBookmarks
        hasAnyBookmark = !combined.isEmpty
        bookmarks = combined.filter { bookmark in
            guard let key = bookmark.pageKey else { return true }
            return presentKeys.contains(key)
        }.sorted { $0.pageIndex < $1.pageIndex }
    }

    /// EPUBの目次(nav.xhtml)から、ブックマークを自動的に取り込む(設計コンセプト7.5節「逆方向」)。
    /// この本にまだブックマークが1件も無い場合に限り行う。目次が無い/解析できない/リンク先が
    /// どのページにも一致しない場合は何もしない。EPUB2形式のtoc.ncxへのフォールバックは
    /// 未対応(EpubStructureResolver.resolveTableOfContentsのコメント参照)。
    ///
    /// EPUBのzipコンテナを(BookLoader.loadEpubとは別に)もう一度読み直す必要がある
    /// (MangaBook自体は目次データを保持していないため。本を開くたびに毎回この処理を行うのは
    /// 無駄になるが、実際にファイルへ書き込む(ブックマークを追加する)のは最初の1回だけで、
    /// 2回目以降はbookmarks.isEmptyがfalseになるため、そもそもこのメソッド自体が呼ばれない)。
    private func autoImportEpubTableOfContentsAsBookmarksIfNeeded() async {
        guard !hasAnyBookmark else { return }
        // 前に開いたとき目次が空だった(同じ本体のまま)なら、読み直さない(sourceProbe のコメント)。
        if await sourceProbe()?.tableOfContentsIsEmpty == true { return }
        let sourceURL = book.sourceURL
        // nil = 読めなかった(「目次が無い」とは覚えない。2026-09-26 ―― 瞬断した NAS の本が、ファイルが変わるまで目次を取り込まれ
        // なくなった。EpubStructureResolver.resolveTableOfContentsIfReadable)。
        // 本のファイルを読むブロッキング I/O なので FileIO の上で(2026-10-06 の応答性の点検 R7。以前は `Task.detached` で、応答しない
        // 共有の本を開くと協調スレッドプールのスレッドを塞いだ)。下の書誌・ComicInfo・アウトラインも同じ。
        let entries: [EpubTOCEntry]? = await FileIO.perform(qos: .utility) { () -> [EpubTOCEntry]? in
            guard let reader = try? makeArchiveReader(kind: .zip, url: sourceURL),
                  let structure = try? EpubStructureResolver.resolve(reader: reader)
            else { return nil }
            return EpubStructureResolver.resolveTableOfContentsIfReadable(reader: reader, structure: structure)
        }
        // 後始末をしたビューアは書かない(importComicInfoIfNeeded の頭のコメント)。
        guard let entries, !hasReleasedResources else { return }
        if entries.isEmpty { noteSourceProbe(.init(tableOfContentsIsEmpty: true)) }
        importAutoTOCEntries(entries.map { (title: $0.title, pageIndex: $0.pageIndex) })
    }

    /// この本のファイルに取り込むものが無かった記録(BookPageListCache.Entry.sourceProbe。2026-09-25 の監査)。取り込み
    /// (ComicInfo.xml・目次・アウトライン・書誌情報)の前に見て、前に開いたときに無かったもの(同じ本体のまま)を探し直さない。
    /// 記録の残らない本(シークレットウインドウ・その場限りの本)は読みも書きもしない(キャッシュを書かない約束。
    /// AppState.isPrivateWindow のコメント)。
    private func sourceProbe() async -> BookPageListCache.Entry.SourceProbe? {
        guard !skipsPersistence, usesSharedDiskCaches else { return nil }
        return await diskCaches.pageLists.sourceProbe(forBookID: book.id, sourceURL: book.sourceURL)
    }

    /// 取り込むものが無かったことを書き足す(sourceProbe)。待たない。
    private func noteSourceProbe(_ probe: BookPageListCache.Entry.SourceProbe) {
        guard !skipsPersistence, usesSharedDiskCaches else { return }
        let bookID = book.id
        let sourceURL = book.sourceURL
        let pageListCache = diskCaches.pageLists
        Task.detached(priority: .background) {
            await pageListCache.storeSourceProbe(probe, forBookID: bookID, sourceURL: sourceURL)
        }
    }

    // MARK: - 書誌メタデータの自動取り込み(ユーザー要望)

    /// EPUB/PDFのファイル自身が持つ書誌メタデータを、その本を初めて開いたときにDBへ取り込む。
    ///
    /// 取り込むのは**ロックしていない行に 1 冊につき 1 度だけ**で、利用者が直した欄は変えない(利用者の指示 2026-09-22:
    /// ロックしていない本はファイル内の値で上書きし、手で直した欄は残す。`BookMetadataStore.importSourceMetadata`)。
    /// 以前は「行が無い本だけ」に取り込んでいたが、解析した本はすべて行を持つようになったので、取り込んだかどうかを
    /// 行の印(`BookMetadata.didImportSourceMetadata`)で覚える。ファイル側に意味のある値が1つも無い場合は何もしない。
    ///
    /// 読み込み・解析は本を開く処理をブロックしないよう FileIO の上で行う
    /// (autoImportEpubTableOfContentsAsBookmarksIfNeededと同じ方針)。
    private func importSourceMetadataIfNeeded(isEpub: Bool) async {
        guard needsSourceMetadataImport else { return }
        // 前に開いたとき書誌情報が空だった(同じ本体のまま)なら、読み直さない(sourceProbe のコメント)。行に「取り込み済み」の印を
        // 付けて済ませないのは、印の無い行だけが「ファイル名の読みだけの行」として掃除の対象になるため(BookMetadata.isParsedOnly)。
        if await sourceProbe()?.sourceMetadataIsEmpty == true { return }
        let sourceURL = book.sourceURL
        // nil = 読めなかった(「書誌情報が無い」とは覚えない。2026-09-26。resolveMetadataIfReadable)。
        let metadataOrNil = await FileIO.perform(qos: .utility) { () -> SourceBookMetadata? in
            if isEpub {
                guard let reader = try? makeArchiveReader(kind: .zip, url: sourceURL) else { return nil }
                return EpubStructureResolver.resolveMetadataIfReadable(reader: reader)
            }
            return PDFStructureResolver.resolveMetadataIfReadable(url: sourceURL)
        }

        // 後始末をしたビューアは書かない(importComicInfoIfNeeded の頭のコメント)。
        guard let metadata = metadataOrNil, !hasReleasedResources else { return }
        guard !metadata.isEmpty else {
            noteSourceProbe(.init(sourceMetadataIsEmpty: true))
            return
        }
        storeSourceMetadata(metadata)
    }

    /// ファイルの書誌情報を取り込む必要があるか(ロックした本・取り込み済みの本は要らない)。
    /// シークレットウインドウ・シークレットフォルダの本では、DB に行が無ければ(メモリに置くために)要る。
    /// (2026-09-21〜10-03 の「メタデータの登録の対象外のフォルダ」は、ここでメモリにも置かなかった。シークレットフォルダへ
    /// 作り直したときに、シークレットウインドウと同じ「メモリにだけ置く」へ揃えた。)
    private var needsSourceMetadataImport: Bool {
        guard let row = metadataStore.metadata(forBookID: book.id) else { return true }
        return !row.isLocked && !row.didImportSourceMetadata && !skipsPersistence
    }

    /// 読んだ書誌情報を DB へ(シークレットウインドウならメモリへ)。解析中に他の経路でロックされた・取り込まれた
    /// 可能性があるので、書く側(`importSourceMetadata`)がもう一度確かめる。
    private func storeSourceMetadata(_ metadata: SourceBookMetadata) {
        if skipsPersistence {
            // シークレットウインドウ: DBには書かず、表示用にメモリへ置くだけ。
            guard metadataStore.metadata(forBookID: book.id) == nil else { return }
            ephemeralMetadata = metadata
        } else {
            metadataStore.importSourceMetadata(bookID: book.id, source: metadata,
                                               rules: MetadataRulesStore.currentAppWideRules,
                                               anchors: book.recordAnchors)
        }
        refreshDisplayTitle()
    }

    // MARK: - ComicInfo.xmlの自動取り込み(ユーザー要望: cbzの書き出しと対になる読み取り)

    /// cbz/cbr/cb7・画像フォルダを初めて開いたときに、ルート直下の`ComicInfo.xml`から
    /// 書誌メタデータ・読み方向・ブックマークをDBの初期値として取り込む。
    ///
    /// EPUB/PDFの取り込み(importSourceMetadataIfNeeded / autoImport*AsBookmarksIfNeeded)と
    /// 同じ方針:
    /// - 既にDB側に値がある項目には触れない(ファイル側はあくまで初期値)。
    /// - 読み込み・解析は本を開く処理をブロックしないよう FileIO の上で行う。
    ///
    /// EPUB/PDFと違い、3種類の情報がすべて1つのXMLに入っているため、解析も1回にまとめている。
    /// そのぶん「3つとも取り込む必要が無い」ことを先に確かめ、必要が無ければ書庫を開くこと自体を
    /// 行わない — この判定が無いと、同じ本を開くたびに毎回ComicInfo.xmlを読み直すことになる
    /// (EPUBの目次取り込みがbookmarks.isEmptyで早期に抜けるのと同じ考え方)。
    private func importComicInfoIfNeeded() async {
        // 後始末をしたビューアでは何もしない(取り消した Task でも本体は走る)。保存先が先に手放されていると、行に触れた途端に
        // 「This model instance was destroyed by calling ModelContext.reset」で落ちる(2026-10-11、CI の Debug。差し替え検知の
        // 「設定を破棄」が予約したこの取り込みが、テストの後始末の後に走った ―― クラッシュレポートで確かめた)。待った後も見る。
        guard !hasReleasedResources, !Task.isCancelled else { return }
        let needsMetadata = needsSourceMetadataImport
        let needsBookmarks = !hasAnyBookmark
        // 読み方向の取り込み済みフラグは、EPUB/PDFのレイアウト取り込みと同じものを使う
        // (LayoutStore.importSourceLayoutIfNeeded / BookLayoutSettings.didImportSourceLayout)。
        // 差し替えの疑いを確かめている間は、向きを DB の行へ取り込まない(2026-10-04 の監査 V-13。疑わしい行に新しいファイルの向きが
        // 書かれていた。init が EPUB/PDF のヒントの取り込みを見送るのと同じ)。確かめた後で resolveLayoutReplacement が取り込み直す。
        let needsReadingDirection = pendingLayoutReplacementStatus == nil
            && layoutStore.bookLayoutSettings(forBookID: book.id)?.didImportSourceLayout != true
        guard needsMetadata || needsBookmarks || needsReadingDirection else { return }
        // 前に開いたとき(同じ本体のまま)、要るものが ComicInfo.xml に無かったなら探し直さない(sourceProbe のコメント。
        // フォルダの本は中の一覧を取り直し、書庫の本は全エントリの名前を見て回るので、開くたびに払っていた)。
        let probe = await sourceProbe()
        guard !hasReleasedResources, !Task.isCancelled else { return }
        if let probe {
            let absent = probe.comicInfoIsAbsent == true
            let lacksAllNeeded = (!needsMetadata || absent || probe.comicInfoLacksMetadata == true)
                && (!needsBookmarks || absent || probe.comicInfoLacksBookmarks == true)
                && (!needsReadingDirection || absent || probe.comicInfoLacksReadingDirection == true)
            if lacksAllNeeded { return }
        }

        let sourceURL = book.sourceURL
        // 本そのものが書庫なら、PageLoader が開いている書庫の reader で読む(同じ書庫の一覧を取り直さない。
        // PageLoader.bookArchiveComicInfo のコメント)。フォルダの本は従来どおり actor の外で探す。
        //
        // **7z は例外**(2026-09-27 の監査): 7z はソリッドなので、表示に使っている reader で ComicInfo.xml(名前順ではページの後ろ、
        // つまりブロックの末尾に来やすい)を読むと、PageLoader の actor の上でブロックを丸ごと伸長してページの読みを止め、しかも
        // 伸長器が末尾へ進むので次のページが「後方読み」になってブロックの先頭からやり直す。7z だけは従来どおり、actor の外で
        // 別の reader(書庫順に読む)で読む。一覧の読み直しは、ネットワーク上なら読み込み層の共有で手元から済む。
        let lookup: ComicInfoResolver.Lookup
        if isArchiveFile(sourceURL.lastPathComponent), archiveKind(forFileName: sourceURL.lastPathComponent) != .sevenZip {
            lookup = await pageLoader.bookArchiveComicInfo()
        } else {
            lookup = await FileIO.perform(qos: .utility) { () -> ComicInfoResolver.Lookup in
                ComicInfoResolver.lookup(bookAt: sourceURL)
            }
        }
        guard !hasReleasedResources, !Task.isCancelled else { return }
        // 「無い」と「読めなかった」を分ける(2026-09-26)。読めなかった(NAS の瞬断・本を開いてすぐ閉じて PageLoader が解放
        // された)ものまで「無い」と覚えると、ファイルが変わるまで ComicInfo.xml の取り込みが二度と試されなくなる。
        let comicInfo: ComicInfo
        switch lookup {
        case .found(let info):
            comicInfo = info
        case .absent:
            noteSourceProbe(.init(comicInfoIsAbsent: true))
            return
        case .unreadable:
            return
        }
        noteSourceProbe(.init(
            comicInfoIsAbsent: false,
            comicInfoLacksMetadata: comicInfo.sourceBookMetadata.isEmpty,
            comicInfoLacksReadingDirection: comicInfo.readingDirection == nil,
            comicInfoLacksBookmarks: comicInfo.bookmarks.isEmpty
        ))

        // 解析中に他の経路(「メタデータの編集」ウインドウなど)でロックされた可能性があるため、
        // 書く側がもう一度確かめる(importSourceMetadataIfNeededと同じ)。
        let metadata = comicInfo.sourceBookMetadata
        if needsMetadata, !metadata.isEmpty {
            storeSourceMetadata(metadata)
        }

        // 読み方向。EPUB/PDFのヒントと同じ経路(LayoutStore.importSourceLayoutIfNeeded)へ
        // 流し込むことで、「DB側に値があればそちらを優先」「取り込みは1冊につき1回だけ」という
        // 既存の規則をそのまま適用する。そのためだけに、ヒントを差し込んだbookのコピーを渡す。
        if needsReadingDirection, skipsPersistence {
            // シークレットウインドウ: 通常ウインドウなら初回オープンで取り込まれていた状況
            // (DBに上書きが無く、保存済みの読書状態も無い)のときだけ、メモリ上で読み方向を
            // 切り替える(init側のprivateHintと同じ優先順位)。
            if let direction = comicInfo.readingDirection,
               bookLayoutSettings?.readingDirectionOverride == nil, !hasSavedReadingState,
               !hasUserChangedReadingDirection {
                readingDirection = direction
            }
        } else if needsReadingDirection, pendingLayoutReplacementStatus == nil, let fileDirection = comicInfo.readingDirection {
            // ComicInfo.xml を読んでいる間に利用者が向きを変えていたら、**利用者の向きを取り込んだことにする**(2026-09-25)。
            // 以前はファイルの向きで上書きしていたので、初めて開いた本で読み込みが終わる前に切り替えると(ネットワーク上の本では
            // 数秒の隙があった)、画面の向きが戻され、次に開いても戻っていた。取り込まずに見送ると次に開いたときにまた取り込んで
            // しまうので、利用者の向きを上書きとして記録し、取り込み済みにする。
            let direction = hasUserChangedReadingDirection ? readingDirection : fileDirection
            var seeded = book
            seeded.sourceLayoutHint = SourceLayoutHint(pageProgressionDirection: direction, forcedDisplayMode: nil)
            layoutStore.importSourceLayoutIfNeeded(for: seeded)
            // 取り込んだ結果を今表示している本へ明示的に反映する。既にユーザーが設定していた
            // 場合は上の取り込みが値を書き換えないため、ここで代入しても現在値と同じになる。
            // reloadLayoutDataも通知経由で読み方向の上書きを反映するようになった(そちらの
            // コメント参照)が、あちらはデバウンス越しの後追いのため、ここでの即時反映は残す
            // (どちらが先に走っても同じ値を代入するだけで害は無い)。
            if let imported = layoutStore.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride {
                readingDirection = imported
            }
        }

        // ブックマーク(<Pages>のBookmark属性)。EPUBの目次・PDFのアウトラインと同じ挿入処理を
        // 使う(この本にまだブックマークが1件も無い場合に限る、という判定もそちらが持っている)。
        //
        // ComicInfoのページ番号は、書庫のファイル名の**正準順**を指す(CbzExporterが書き出し時に
        // 番号を振るのと同じ順。外へ出るファイルはアプリ内の表示設定に左右させない、という規則)。
        // 一方importAutoTOCEntriesが受け取る番号はビューアの実効順(環境設定「並び順をFinderに
        // 揃える」がOFFだと従来順)なので、正準順の一覧(rawPages)で画像を特定してから、
        // 実効順での位置へ変換して渡す。並びが入れ替わらない命名の本では従来と同じ結果になる。
        // 実効順に無いページ(除外済み等)はスキップする。
        var effectiveIndexByKey: [String: Int] = [:]
        effectiveIndexByKey.reserveCapacity(book.pages.count)
        for (index, page) in book.pages.enumerated() where effectiveIndexByKey[page.sortKey] == nil {
            effectiveIndexByKey[page.sortKey] = index
        }
        importAutoTOCEntries(comicInfo.bookmarks.compactMap { bookmark in
            guard rawPages.indices.contains(bookmark.pageIndex),
                  let index = effectiveIndexByKey[rawPages[bookmark.pageIndex].sortKey]
            else { return nil }
            return (title: bookmark.name, pageIndex: index)
        })
    }

    /// PDFのアウトライン(しおり)から、ブックマークを自動的に取り込む。autoImportEpub
    /// TableOfContentsAsBookmarksIfNeededのPDF版で、役割・タイミングの制約(ブックマークが
    /// 1件も無い場合に限る等)はすべて同じ(詳細はそちらのコメント参照)。
    ///
    /// PDFもEPUBと同じく(BookLoader.loadPDFとは別に)PDFKitでもう一度読み直す必要がある
    /// (MangaBook自体はアウトラインデータを保持していないため。BookLoader側はページ描画に
    /// 使うCGPDFDocumentしか開いておらず、アウトラインの読み取りにはPDFKitを使うため
    /// (PDFStructureResolver.resolveOutline参照)、どのみち専用の読み込みが必要になる)。
    private func autoImportPDFOutlineAsBookmarksIfNeeded() async {
        guard !hasAnyBookmark else { return }
        let sourceURL = book.sourceURL
        if await sourceProbe()?.tableOfContentsIsEmpty == true { return }
        // nil = PDF を開けなかった(「アウトラインが無い」とは覚えない。2026-09-26。resolveOutlineIfReadable)。
        let entriesOrNil = await FileIO.perform(qos: .utility) { () -> [PDFOutlineEntry]? in
            PDFStructureResolver.resolveOutlineIfReadable(url: sourceURL)
        }
        // 後始末をしたビューアは書かない(importComicInfoIfNeeded の頭のコメント)。
        guard let entries = entriesOrNil, !hasReleasedResources else { return }
        if entries.isEmpty { noteSourceProbe(.init(tableOfContentsIsEmpty: true)) }
        importAutoTOCEntries(entries.map { (title: $0.title, pageIndex: $0.pageIndex) })
    }

    /// EPUBの目次/PDFのアウトラインから取り込んだ項目を、実際にブックマークとしてSwiftDataへ
    /// 挿入する共通処理。呼び出し元(autoImportEpubTableOfContentsAsBookmarksIfNeeded/
    /// autoImportPDFOutlineAsBookmarksIfNeeded)が FileIO の上の読み込みを待っている間に、
    /// ユーザーが手動でブックマークを追加した可能性もゼロではないため、書き込み直前に
    /// もう一度bookmarks.isEmptyを確認する。
    private func importAutoTOCEntries(_ entries: [(title: String, pageIndex: Int)]) {
        guard !entries.isEmpty, !hasAnyBookmark else { return }

        let bookID = book.id
        if skipsPersistence {
            // シークレットウインドウ: DBへは挿入せず、メモリ上(ephemeralBookmarks)に置く。
            // 保存も変更通知も行わない(他のウインドウには関係の無い、このウインドウ限りの一覧)。
            var added: [Bookmark] = []
            for entry in entries where book.pages.indices.contains(entry.pageIndex) {
                guard !bookmarks.contains(where: { $0.pageIndex == entry.pageIndex }),
                      !added.contains(where: { $0.pageIndex == entry.pageIndex }) else { continue }
                added.append(Bookmark(
                    bookID: bookID, pageIndex: entry.pageIndex,
                    pageKey: book.pages[entry.pageIndex].sortKey,
                    name: entry.title, isEpubDerived: true
                ))
            }
            ephemeralBookmarks.append(contentsOf: added)
            reloadBookmarks()
            return
        }
        // 行には手がかり(識別子・ブックマーク)を書かない(段 8b。本は開いたときに同定の記録へ登録済み)。
        for entry in entries {
            guard book.pages.indices.contains(entry.pageIndex) else { continue }
            guard !bookmarks.contains(where: { $0.pageIndex == entry.pageIndex }) else { continue }
            // isEpubDerived: true — 「ブックマーク・レイアウトの編集」ウインドウには表示しない
            // (BookmarkStore.reload()/bookmarks(forBookID:)側のフィルタ、Bookmark.swiftの
            // isEpubDerivedのコメント参照。名前はEPUB由来だが、PDFのアウトラインから自動的に
            // 取り込んだブックマークにも同じ扱いとしてtrueを立てる)。
            modelContext.insert(
                Bookmark(
                    bookID: bookID, pageIndex: entry.pageIndex,
                    pageKey: book.pages[entry.pageIndex].sortKey,
                    name: entry.title, isEpubDerived: true
                )
            )
        }
        try? modelContext.save()
        reloadBookmarks()
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": bookID])
    }

    /// 現在の起点ページ(currentIndex)にブックマークを追加する。以前はこのメソッドが
    /// 唯一のブックマーク追加経路で、見開き表示中でも常にcurrentIndex側だけを対象にしていたが、
    /// ユーザー報告(見開き表示でのブックマーク追加対象を左右で正しく指定できるようにしてほしい)
    /// を受けて、対象ページを明示的に指定できるaddBookmark(atIndex:)を新設した。こちらは
    /// その薄いラッパーとして残している(呼び出し元を洗い出したところ、見開きの相方ページを
    /// 意図的に対象にする経路は無く、すべてcurrentIndexを渡していたことを確認済み)。
    @discardableResult
    func addBookmark() -> Bool {
        addBookmark(atIndex: currentIndex)
    }

    /// `indices` のページに**表示している**ブックマーク(`bookmarks`)を、ストアの行で返す(ビューアのトグルの削除側。削除はストアの
    /// 行に対して行う ―― ViewerView.toggleCurrentPageBookmark のコメント)。
    ///
    /// 番号だけでストアの全行から拾ってはいけない(2026-10-05 の監査 A3-1)。除外したページのブックマークは今の並びに鍵が無いので番号が
    /// 据え置かれ(BookmarkStore.resolveKeys)、詰まった並びの同じ番号 ―― 隣の別のページ ―― と重なる。V-4 でそれらを表示から外した
    /// 後もトグルだけは番号で拾っていたので、見た目は「追加」なのに、押すと見えていないページのブックマークを消していた。表示している
    /// 一覧から id を取り、その行だけを相手にする。
    func storedBookmarksShown(atPageIndices indices: [Int], in bookmarkStore: BookmarkStore) -> [Bookmark] {
        let shownIDs = Set(bookmarks.filter { indices.contains($0.pageIndex) }.map(\.id))
        guard !shownIDs.isEmpty else { return [] }
        return bookmarkStore.bookmarks(forBookID: book.id).filter { shownIDs.contains($0.id) }
    }

    /// 指定したページインデックスにブックマークを追加する。見開き表示中、クリック位置
    /// (コンテキストメニュー)や環境設定(SpreadBookmarkTargetBehavior)に応じて、起点ページ
    /// (currentIndex)ではなく相方ページ(currentIndex + 1)を対象にしたい場合があるため、
    /// インデックスを明示的に指定できるようにしている(ViewerView.toggleCurrentPageBookmark/
    /// contextMenuContent参照)。
    ///
    /// - Returns: 足したか。足さなかった(シークレット・同じページに既にある)ときは false ―― 呼ぶ側が鳴らす(2026-10-04 のレビュー
    ///   R5-1。以前は戻り値が無く、見開きの左右を尋ねるダイアログで既にある側を選ぶと、何も足さないのに既存の行を見つけて
    ///   「追加しました」と出した)。
    @discardableResult
    func addBookmark(atIndex index: Int) -> Bool {
        // シークレットウインドウでは追加しない(UI側でも無効化してあるが、キー割り当て等の
        // 経路が増えても漏れないようここでも止める)。
        guard !skipsPersistence else { return false }
        // 同じページに対するブックマークが既にある場合は、重複して追加しない(要望)。
        // bookmarksはreloadBookmarks()で都度読み直しているため、ここでの判定は常に最新の状態を見る。
        guard !bookmarks.contains(where: { $0.pageIndex == index }) else { return false }
        // ブックマークの名前(SwiftDataに永続化される実データ)は、後から表示言語を切り替えても
        // 変わらない「作成時点の言語」で作られる。作成時点の表示言語設定(preferences.effectiveLocale)を
        // 使ってその場で解決することで、システム言語とは独立したアプリ内表示言語にも対応する。
        let pagePrefix = String(localized: "Page", language: preferences.effectiveLocale)
        // 行には手がかり(識別子・ブックマーク)を書かない(段 8b)。「ブックマークの編集」ウインドウから今開いていない本を開いて
        // ジャンプするときは、同定の記録のブックマークで届く(本は開いたときに記録へ登録済み ―― StoredBookLocator)。以前はここで
        // 行に開いたときのブックマークと識別子を添えていた。
        let bookmark = Bookmark(
            bookID: book.id,
            pageIndex: index,
            // 鍵を必ず持たせる(Bookmark.pageKey参照)。並び順が変わっても同じ画像を指し続ける。
            pageKey: book.pages.indices.contains(index) ? book.pages[index].sortKey : nil,
            name: "\(pagePrefix) \(index + 1)"
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        reloadBookmarks()
        postBookmarksDidChange()
        return true
    }

    // 以前はここに削除(removeBookmark)・リネーム(renameBookmark)もあったが、「ブックマークの
    // 編集」ウインドウがすべての本を横断する構成になり、BookmarkStore.delete(_:)/
    // rename(_:to:)がSwiftDataを直接操作するようになったため(本を開いているかどうかに関わらず
    // 操作できる必要があるため)、これらは不要になり削除した。この本を今開いている間の反映は
    // 上のbookmarksChangeObserverが担う。

    /// 「ブックマークの編集」ウインドウ(横断的に全ての本を扱うBookmarkStore)側にも、この本の
    /// ブックマークが変更されたことを伝える。
    ///
    /// object: selfで投げるのは、上のbookmarksChangeObserverが「自分自身が投げた通知」を
    /// 判別して読み飛ばせるようにするため。以前はこの重複を「reloadBookmarks()をもう一度
    /// 呼ぶだけの無害な重複」として許容していたが、reloadBookmarks()はBookmarkテーブルの
    /// 絞り込み無し全件フェッチであり(#Predicateでの絞り込みが誤って0件を返す不具合を避ける
    /// ためこの形にしている。reloadBookmarks参照)、ブックマークを1件追加するだけで全件
    /// フェッチが2回走っていた。BookmarkStore側の同種のガードと同じ考え方で除外する。
    private func postBookmarksDidChange() {
        NotificationCenter.default.post(name: .bookmarksDidChange, object: self, userInfo: ["bookID": book.id])
    }

    /// ブックマークへ飛ぶ(メニューバーの「ブックマーク一覧」)。**この本のブックマークでなければ何もせず false**(呼ぶ側が鳴らす)
    /// (2026-10-04 の監査 M-1)。メニューの一覧はフォーカス中のウインドウから読むので、本を替えた直後に古い一覧が残ると、以前は
    /// 前の本のブックマークのページ番号で今の本の同じ番号のページへ黙って飛んだ。番号より鍵で引く(並びが変わっていても同じページへ)。
    @discardableResult
    func jump(to bookmark: Bookmark) -> Bool {
        guard bookmark.bookID == book.id else { return false }
        let index = bookmark.pageKey.flatMap { pageIndex(forPageKey: $0) } ?? bookmark.pageIndex
        jump(toPageIndex: index)
        return true
    }

    /// 起点は**画面に出ている最後のページ**(見開きなら相方)。以前は `currentIndex` だったので、表示中の見開きの
    /// 相方ページのブックマークが「次」になり、そこに「2枚目」の指定があると(自動レイアウトの本・EPUB では普通)
    /// 着地の補正で今の起点へ戻って jump が何もせず、何度押しても先へ進まなかった。指定が無ければ相方へ着地して
    /// 組が 1 ページずれていた(2026-10-04 の監査 V-6)。補正した着地先が今の位置と同じものも飛ばす(同じ見開きの中)。
    func jumpToNextBookmark() {
        let lastShown = partnerPageIndex ?? currentIndex
        guard let next = bookmarks.first(where: {
            $0.pageIndex > lastShown && normalizedAnchorIndex($0.pageIndex) != currentIndex
        }) else { return }
        jump(toPageIndex: next.pageIndex)
    }

    func jumpToPreviousBookmark() {
        guard let previous = bookmarks.last(where: { $0.pageIndex < currentIndex }) else { return }
        jump(toPageIndex: previous.pageIndex)
    }

    // MARK: - スライドショー

    func toggleSlideshow() {
        if isSlideshowActive {
            stopSlideshow()
        } else {
            startSlideshow()
        }
    }

    func startSlideshow() {
        guard !isSlideshowActive else { return }
        isSlideshowActive = true
        slideshowTask = Task { [weak self] in
            while !Task.isCancelled {
                // 間隔は周回のたびに読み直す。以前は開始時の値を取り込んだきりで、実行中に
                // 環境設定で変えても止めて始め直すまで効かなかった(監査で指摘)。待っている間は
                // selfを掴んでおかない(weakのまま値だけ取り出す)。
                guard let intervalSeconds = self?.preferences.slideshowInterval else { return }
                try? await Task.sleep(nanoseconds: UInt64(max(intervalSeconds, 0.5) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                guard let self else { return }
                await MainActor.run {
                    guard self.isSlideshowActive else { return }
                    let step = max(self.currentImages.count, 1)
                    if self.currentIndex + step < self.book.pages.count {
                        self.advance(forward: true)
                    } else {
                        self.handleSlideshowReachedEnd()
                    }
                }
            }
        }
    }

    /// スライドショーが最後のページに達したとき(最後のページを 1 間隔ぶん見せた後)。
    ///
    /// 環境設定「最後のページで」に従う ―― cooViewer と同じ(2026-09-27、利用者の指示)。cooViewer のスライドショーは
    /// 手でページを送るのと同じ処理を呼び、最後のページでは「ループ」の設定で分かれる: ループなら先頭へ戻って続け、
    /// 次のフォルダ・アーカイブへなら次の本を開いて**そのまま続け**、「しない」のときだけ止まる(coo-ona/cooViewer の
    /// Controller.m `lockedImageDisplay`)。以前のこのアプリは設定に関係なく止まるだけだった。
    ///
    /// - ループ: 先頭へ戻り、スライドショーは続く。
    /// - 次の本へ(最初のページへ): ここでは止め、開いた本で始め直してもらう。次の本は同じウインドウに新しい
    ///   ビューアとして出るので、このビューモデルのタスクは続けられない(AppState.pendingStartsSlideshow)。次の本が
    ///   無ければ何も開かず、止まったままになる。
    /// - ホームへ戻る・タブ/ウインドウを閉じる・何もしない: 止めてから、その動作をする。
    /// - 毎回確認: 止めてから、手で送ったときと同じシートを出す(選んだ動作ではスライドショーを続けない ――
    ///   尋ねるために止まったので、続けるかどうかは改めて決めてもらう)。
    func handleSlideshowReachedEnd() {
        let behavior = preferences.lastPageBehavior
        switch behavior {
        case .loop:
            performLastPageBehavior(.loop)
        case .nextBookFirstPage, .nextBook:
            stopSlideshow()
            pendingBoundaryPrompt = nil
            onPageBoundaryRequest?(.openSiblingBook(
                forward: true, landsOnEdge: behavior == .nextBookFirstPage, continuesSlideshow: true
            ))
        case .ask:
            stopSlideshow()
            pendingBoundaryPrompt = .forward
        case .returnToWelcome, .closeTab, .closeWindow, .none:
            stopSlideshow()
            performLastPageBehavior(behavior)
        }
    }

    func stopSlideshow() {
        isSlideshowActive = false
        slideshowTask?.cancel()
        slideshowTask = nil
    }

    // MARK: - ピンチ拡大

    /// 環境設定で決まる、ピンチ拡大の上限倍率(1.0=拡大しない)。
    var maxPinchZoomFactor: CGFloat {
        max(1, CGFloat(preferences.maxPinchZoomPercent) / 100)
    }

    /// ピンチ拡大の倍率を設定する。1.0未満(初期状態より縮小)と上限超えは、ここで一括して
    /// 丸める。呼び出し側(ViewerView)は生の計算結果をそのまま渡してよく、実際に採用された
    /// 値はこのメソッドから戻ったあとのpinchZoomFactorを読めば分かる。
    func setPinchZoomFactor(_ value: CGFloat) {
        // NaN/無限大が来ても壊れないようにしておく(ジェスチャーの値は外部入力のため)。
        let sanitized = value.isFinite ? value : 1
        let clamped = min(max(sanitized, 1), maxPinchZoomFactor)
        guard clamped != pinchZoomFactor else { return }
        let didNeedHighResolutionSource = needsHighResolutionSource
        pinchZoomFactor = clamped
        // 「拡大していない ⇄ 拡大している」を跨いだときだけ、高解像度ソースの取得・破棄を
        // 切り替える(拡大中の倍率変更のたびにデコードし直さない)。
        if needsHighResolutionSource != didNeedHighResolutionSource {
            updateHighResolutionSourceIfNeeded()
        }
    }

    /// ピンチ拡大を解除して初期状態(等倍)へ戻す。
    func resetPinchZoom() {
        setPinchZoomFactor(1)
    }

    /// 環境設定の上限が拡大中に引き下げられた場合に、現在の倍率をその上限まで下げる
    /// (ViewerViewが環境設定の変更を受けて呼ぶ)。
    func clampPinchZoomToCurrentLimit() {
        setPinchZoomFactor(pinchZoomFactor)
    }

    // MARK: - ルーペ

    func toggleLoupe() {
        isLoupeActive.toggle()
        updateHighResolutionSourceIfNeeded()
        // 高解像度ソースが既に揃っている(ピンチ拡大中に拡大鏡を出した等)なら、結合画像は
        // ここで作る。まだなら、揃った時点でscheduleHighResolutionSourceLoadが作る。
        rebuildLoupeCombinedSourceImageIfNeeded()
    }

    /// 高解像度ソース(highResolutionSourceImages)を今必要としているか。利用者は
    /// 拡大鏡(ルーペ)とピンチ拡大の2つで、どちらか一方でも有効なら必要になる。
    private var needsHighResolutionSource: Bool {
        isLoupeActive || pinchZoomFactor > 1
    }

    /// 高解像度ソースの取得を、今の必要・不要に合わせる。必要になった瞬間(拡大鏡ON、
    /// ピンチ拡大開始)と不要になった瞬間(両方とも解除)の両方から呼ぶ。不要になったら
    /// 破棄してメモリを解放する(1枚あたり最大256MB程度になりうるため。
    /// ImageDecoder.highResolutionMaxPixelSize参照)。
    private func updateHighResolutionSourceIfNeeded() {
        if needsHighResolutionSource {
            // 今の見開き分が既に揃っていれば読み直す必要はない(拡大鏡とピンチ拡大は
            // 同じソースを共有するため、拡大したまま拡大鏡を出し入れしても
            // 同じ画像を何度もデコードし直さないようにする)。
            // 枚数だけでなくページの鍵でも照合する(監査 V-2)。
            guard highResolutionSourceImages.count != currentImages.count
                    || highResolutionSourceKeys != currentSpreadPageKeys else { return }
            scheduleHighResolutionSourceLoad()
        } else {
            highResolutionSourceLoadTask?.cancel()
            highResolutionSourceLoadTask = nil
            highResolutionSourceImages = []
            highResolutionSourceKeys = []
            loupeCombinedSourceImage = nil
        }
    }

    /// 画面に出ている見開き(currentIndex..<currentIndex+currentImages.count)のページの鍵。
    private var currentSpreadPageKeys: [String] {
        (currentIndex..<(currentIndex + currentImages.count)).compactMap { pageKey(at: $0) }
    }

    /// 現在表示中の見開き(currentIndex..<currentIndex+currentImages.count)分の高解像度画像を
    /// 非同期に取得し、highResolutionSourceImagesへ反映する。実画像が2枚とも取得できた場合は、
    /// 画面上の左右の並びで1枚に結合したものもloupeCombinedSourceImageへ反映する(拡大鏡が
    /// 見開きの境目をまたいで拡大できるようにするため。ユーザー報告)。拡大鏡ON時・ピンチ拡大
    /// 開始時・そのどちらかが有効なままcurrentImagesが更新された(=ページが切り替わった)ときの
    /// たびに呼ばれる(currentImagesのdidSet参照)。取得中にさらにページが切り替わった場合は、
    /// 古いページ分の結果が後から遅れて届いて新しいページに反映されてしまわないよう、
    /// 前回分のタスクを都度キャンセルする。
    private func scheduleHighResolutionSourceLoad() {
        highResolutionSourceLoadTask?.cancel()
        let indices = Array(currentIndex..<(currentIndex + currentImages.count))
        guard !indices.isEmpty else {
            highResolutionSourceImages = []
            highResolutionSourceKeys = []
            loupeCombinedSourceImage = nil
            return
        }
        // 別のページへ移ったなら、取得を待たずに前のページの像を捨てる(監査 V-2)。その間は ViewerView が表示用の
        // currentImages へフォールバックする(枚数が合わないため)。同じページの描き直し(補正の切り替えなど)では
        // 捨てない ―― 拡大鏡が一瞬だけ粗い像に落ちるのを避ける。
        let keys = currentSpreadPageKeys
        if keys != highResolutionSourceKeys {
            highResolutionSourceImages = []
            highResolutionSourceKeys = []
            loupeCombinedSourceImage = nil
        }
        // ここで取得するimages自体はbook順(currentIndexが先頭)のまま保持する
        // (highResolutionSourceImagesはcurrentImagesと同じ順序であるという前提を崩さないため)。
        // 画面上の左右に並べ替えるのは結合画像を作るときだけ
        // (rebuildLoupeCombinedSourceImageIfNeeded参照)。
        highResolutionSourceLoadTask = Task { [weak self] in
            guard let self else { return }
            var images: [CGImage] = []
            for index in indices {
                guard !Task.isCancelled else { return }
                guard let image = await pageLoader.highResolutionImage(at: index) else { return }
                images.append(image)
            }
            guard !Task.isCancelled else { return }
            self.highResolutionSourceImages = images
            self.highResolutionSourceKeys = keys
            // 前のページの結合画像は古い。捨ててから、拡大鏡が出ていれば作り直す。
            self.loupeCombinedSourceImage = nil
            self.rebuildLoupeCombinedSourceImageIfNeeded()
        }
    }

    /// 拡大鏡が見開きの境目をまたぐための結合画像(loupeCombinedSourceImage)を、**必要な
    /// ときだけ**作る。
    ///
    /// 以前は高解像度ソースが揃うたびに無条件で結合していた。結合画像は2枚を横に並べた1枚の
    /// ビットマップで、8000px上限の2枚なら16000×8000×4byte≒512MBになり、元の2枚
    /// (各≤256MB)と合わせて瞬間的に1GB近くになりうる(監査で指摘)。しかも結合画像を使うのは
    /// 拡大鏡だけなのに、ピンチ拡大(highResolutionSourceImagesしか使わない)でも作られていた。
    /// 拡大鏡がONの間だけ持ち、OFFなら捨てる。ONにした瞬間に高解像度ソースが既に揃って
    /// いればその場で作る(描画1回ぶん。以前はページを切り替えたときに同じコストを払って
    /// いたので、合計の仕事量は増えない)。
    private func rebuildLoupeCombinedSourceImageIfNeeded() {
        guard isLoupeActive, currentImages.count == 2, highResolutionSourceImages.count == 2 else {
            loupeCombinedSourceImage = nil
            return
        }
        guard loupeCombinedSourceImage == nil else { return }
        // 結合時の左右の並びは画面上の表示順(orderedCurrentImagesと同じ考え方)に合わせる。
        let images = highResolutionSourceImages
        let isRightToLeft = readingDirection == .rightToLeft
        let screenLeft = isRightToLeft ? images[1] : images[0]
        let screenRight = isRightToLeft ? images[0] : images[1]
        loupeCombinedSourceImage = ImageExporter.combinedCGImage(leftImage: screenLeft, rightImage: screenRight)
    }

    // MARK: - 境界処理(最初/最後のページでの挙動)

    private func handleForwardBoundary() {
        // 「毎回確認」だけは、ここでは何も実行せずViewerViewへシートの表示を頼む。
        // 選ばれた挙動はperformLastPageBehavior(_:)へ戻ってくる。
        guard preferences.lastPageBehavior != .ask else {
            pendingBoundaryPrompt = .forward
            return
        }
        performLastPageBehavior(preferences.lastPageBehavior)
    }

    private func handleBackwardBoundary() {
        guard preferences.firstPageBehavior != .ask else {
            pendingBoundaryPrompt = .backward
            return
        }
        performFirstPageBehavior(preferences.firstPageBehavior)
    }

    /// 最後のページで「次のページへ」の操作をしたときの挙動を実行する。
    /// 環境設定がそのまま実行できる場合(handleForwardBoundary)と、「毎回確認」のシートで
    /// ユーザーが選んだ場合(ViewerView)の両方から呼ばれる。
    func performLastPageBehavior(_ behavior: LastPageBehavior) {
        pendingBoundaryPrompt = nil
        switch behavior {
        case .loop:
            cancelPendingPageFlip()
            currentIndex = normalizedAnchorIndex(0)
            persistState()
            reloadAsync()
        case .nextBookFirstPage:
            onPageBoundaryRequest?(.openSiblingBook(forward: true, landsOnEdge: true))
        case .nextBook:
            onPageBoundaryRequest?(.openSiblingBook(forward: true, landsOnEdge: false))
        case .returnToWelcome:
            onPageBoundaryRequest?(.returnToWelcome)
        case .closeTab:
            onPageBoundaryRequest?(.closeTab)
        case .closeWindow:
            onPageBoundaryRequest?(.closeWindow)
        // .askはシートの選択肢には出さない(LastPageBehavior.promptChoices参照)ので、
        // ここへ来るのは環境設定が.askのまま渡された場合だけ。無限にシートを出し直しても
        // 仕方がないので何もしない。
        case .none, .ask:
            break
        }
    }

    /// 最初のページで「前のページへ」の操作をしたときの挙動を実行する
    /// (performLastPageBehavior(_:)の逆向き。呼ばれ方も同じ)。
    func performFirstPageBehavior(_ behavior: FirstPageBehavior) {
        pendingBoundaryPrompt = nil
        switch behavior {
        case .loop:
            cancelPendingPageFlip()
            let step = max(currentImages.count, 1)
            let rawIndex = max(0, book.pages.count - step)
            // ページ数と表示枚数だけから計算した折り返し先は、EPUBのpage-spread-right指定を
            // 持つページに直接着地する可能性がある(詳細はnormalizedAnchorIndexのコメント参照)。
            currentIndex = normalizedAnchorIndex(rawIndex)
            persistState()
            reloadAsync()
        case .previousBookLastPage:
            onPageBoundaryRequest?(.openSiblingBook(forward: false, landsOnEdge: true))
        case .previousBook:
            onPageBoundaryRequest?(.openSiblingBook(forward: false, landsOnEdge: false))
        case .none, .ask:
            break
        }
    }

    // MARK: - 内部処理

    private func persistState() {
        // StackNest へ書き戻すページ。番号は今の並び(除外・並べ替えの後)の位置ではなく、ページの名前が持つ StackNest の
        // ページ番号(StackNestPageNaming)。読書位置の行を消した後(readingStateDiscarded)でも StackNest の位置は進めてよいので、
        // その判定より前に置く。
        if let stackNestProgress, book.pages.indices.contains(currentIndex),
           let page = StackNestPageNaming.pageIndex(fromEntryName: book.pages[currentIndex].sortKey) {
            stackNestProgress.note(page: page)
        }
        // 削除済みの行へは何も書かない(readingStateDiscardedのコメント参照)。
        guard !readingStateDiscarded else { return }
        // 鍵も一緒に保存する。並び順が変わっても同じページに戻れるようにするため
        // (Bookmark.pageKey / BookReadingState.lastPageKeyのコメント参照)。
        let pageKey = book.pages.indices.contains(currentIndex) ? book.pages[currentIndex].sortKey : nil
        // 読み方向・見開き/単ページ・拡大縮小は、**このウインドウで変わったときだけ書く**(2026-09-25)。同じ本を 2 つの
        // ウインドウで開いていると(「次の本へ」などは、その本が別のウインドウで開いていても自分のウインドウで開く)、両方が同じ
        // 行を握る。以前は毎回すべての項目を書いていたので、片方で向きを変えても、もう片方がページを送るたびに古い向きで
        // 書き戻していた。読書位置は、最後に読んだウインドウのものを残す(従来どおり)。
        let displayChanged = displayMode != persistedDisplaySettings.displayMode
            || readingDirection != persistedDisplaySettings.readingDirection
        let changedDisplayMode = displayMode != persistedDisplaySettings.displayMode ? displayMode : nil
        let changedReadingDirection = readingDirection != persistedDisplaySettings.readingDirection ? readingDirection : nil
        let changedScalingMode = scalingMode != persistedDisplaySettings.scalingMode ? scalingMode : nil
        persistedDisplaySettings = (displayMode, readingDirection, scalingMode)

        // シークレットウインドウ・記録を残さない本: 値の写しだけを直し、窓口には書かない(保存もしない ―― 他の保留中の変更まで巻き込んで書かないため)。
        guard !skipsPersistence, let readingStateHandle else {
            ephemeralReadingState.lastPageIndex = currentIndex
            ephemeralReadingState.lastPageKey = pageKey
            if let changedDisplayMode { ephemeralReadingState.displayMode = changedDisplayMode }
            if let changedReadingDirection { ephemeralReadingState.readingDirection = changedReadingDirection }
            if let changedScalingMode { ephemeralReadingState.scalingMode = changedScalingMode }
            ephemeralReadingState.updatedAt = Date()
            return
        }
        readingStates.recordPosition(readingStateHandle, pageIndex: currentIndex, pageKey: pageKey,
                                     displayMode: changedDisplayMode, readingDirection: changedReadingDirection,
                                     scalingMode: changedScalingMode)
        scheduleSave()
        // 本を開いていない画面(編集ウインドウの右ペイン)の「最後に表示していた向き」を読み直させる(2026-10-04 の監査 BE-5。
        // ReadingStateStore.lastShownDisplaySettingsDidChange)。ページ送りだけでは出さない。
        if displayChanged {
            readingStates.noteDisplaySettingsChanged(forBookID: book.id)
        }
    }

    /// 読書位置の行をディスクへ書く(少し待ってまとめて)。シークレットウインドウでは書かない。
    private func scheduleSave() {
        // 手放した後は保存しない(releaseResources のコメント。取り消した描き直しの残りがここへ来ることがある)。
        guard !skipsPersistence, !hasReleasedResources else { return }
        // 実際のディスクへの保存は、ホイール操作などで素早く連続してページ送りされるたびに毎回行うとメインスレッドの処理が詰まり、
        // 画像の更新が遅れる原因になる。そのため保存だけは少し間隔を空けてまとめて行う(デバウンス。2026-12-08 から窓口が持つ ―― 表 D の D-10)。
        hasScheduledSave = true
        readingStates.scheduleSave()
    }

    /// デバウンス待ちの保存が残っている状態で本を閉じたり切り替えたりしても
    /// 読書位置が失われないよう、保留中の保存があれば即座に確定させる。
    /// ViewerViewのonDisappearから呼ばれる。
    func flushPendingSave() {
        // StackNest への書き戻しは、読書位置の保存が無くても送り切る(下の guard より前)。releaseResources もここを通る。
        // ここへ来るのは本を閉じるとき(onDisappear・ホームへ戻る・releaseResources)だけなので、閉じる扱いで送る: 飛んでいた
        // 送信が失敗したら止まっていた新しいページを 1 度だけ試し、以後のページの合図は受け付けない(部品の close())。
        stackNestProgress?.close()
        guard !skipsPersistence, !readingStateDiscarded, hasScheduledSave else { return }
        hasScheduledSave = false
        readingStates.flushPendingSave()
    }

    /// - Parameter ignorePreviousDisplayedRange: trueの場合、lastDisplayedPageRangeによる
    ///   「直前に表示していたページを新しい相方として再利用しない」制約を今回の読み込みに限り
    ///   適用しない。shiftByOnePage()のように、組み合わせを意図的に1ページ分ずらすための操作
    ///   自身の再読み込みで使う(shiftByOnePageのコメント参照)。
    private func reloadAsync(ignorePreviousDisplayedRange: Bool = false) {
        // 前回の読み込みタスクが残っていれば、まずキャンセルしてから新しいタスクを開始する。
        // こうしないと、素早く連続してページ送りしたときに古いリクエストのデコード処理が
        // キャンセルされずキューに残り続け、最新のページの表示が遅れてしまう。
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            await self?.loadCurrentSpread(ignorePreviousDisplayedRange: ignorePreviousDisplayedRange)
        }
    }

    private func loadCurrentSpread(prefetch: Bool = true, ignorePreviousDisplayedRange: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        let targetIndex = currentIndex
        // まだ上書きされていない、直前にloadCurrentSpreadが表示したページの範囲を保持しておく
        // (このロードの結果でlastDisplayedPageRangeを新しい範囲に更新する前に読む必要がある)。
        // shouldPairWithNextPageへ渡し、直前のページを再利用したペア化を防ぐために使う
        // (lastDisplayedPageRangeのコメント参照)。ignorePreviousDisplayedRangeがtrueの場合は
        // この制約自体を今回に限り適用しない(reloadAsyncのコメント参照)。
        let previousRange = ignorePreviousDisplayedRange ? nil : lastDisplayedPageRange

        guard !Task.isCancelled else { return }

        // wideImageCacheのカバー範囲をtargetIndex付近に広げておく(バックグラウンドで行うため
        // ここでは待たない)。詳細はprimeWideImageCacheのコメント参照。読みかけの本を「前回の
        // 続きから」再開した直後など、targetIndexより前のページを一度も表示していない状態で
        // すぐに「前のページへ戻る」を行うケースに備える。
        primeWideImageCache(around: targetIndex, radius: max(Int(preferences.prefetchPageCount), 2))
        // 前の表示が始めた「情報を見る」の先回り取得も止める(StackNest の本だけが控える。cachePageImageInfo)。
        cancelStackNestPageInfoTasks()

        // StackNest の本は、表示するページを頼む**前に**先読みを始める(2026-10-19 の実測: 1 ページの往復に 300 ms かかる StackNest で、
        // 先読みの外へ飛ぶと 660 ms かかった ―― 見開きの 2 枚目を 1 枚目が届いてから頼むので、往復 2 回ぶん待っていた)。先読みは
        // 表示中のページの直後から並べるので、相方のページも 1 枚目と並行して取り寄せ始め、下の 2 枚目の表示要求はそこへ合流する
        // (PageLoader.pixels の合流と、門の表示の列への格上げ)。手元の本では取り出しが速いので、これまでどおり表示の後に始める。
        if book.isStackNestReference, prefetch {
            await pageLoader.prefetch(
                around: targetIndex, radius: max(Int(preferences.prefetchPageCount), 0),
                displayedPageCount: displayMode == .spread ? 2 : 1
            )
        }

        // StackNest の本の見開きでは、相方のページも 1 枚目と同時に**表示として**頼む(2026-10-19 の実測: 先読みに任せると、相方は
        // 背景の列で前の位置の先読みの後ろに並び、1 枚目が届いて表示の要求が合流するまで動かなかった ―― 往復 2 回ぶん、670 ms)。
        // 組まないと分かったら(1 枚目が横長など)取り消す。先読みの範囲に入っていれば、取り寄せは先読みとして続く。
        let partnerIndex = targetIndex + 1
        let partnerTask: Task<CGImage?, Never>? =
            book.isStackNestReference && displayMode == .spread && book.pages.indices.contains(partnerIndex)
            ? Task { [pageLoader] in await pageLoader.pageImage(at: partnerIndex) } : nil
        defer { partnerTask?.cancel() }

        var images: [CGImage] = []
        if let firstImage = await pageLoader.pageImage(at: targetIndex) {
            guard !Task.isCancelled else { return }
            images.append(firstImage)

            if shouldPairWithNextPage(at: targetIndex, firstImage: firstImage, previousDisplayedRange: previousRange),
               let secondImage = await partnerImage(partnerTask, at: partnerIndex) {
                images.append(secondImage)
                // ペアの相方(targetIndex + 1)自身の横長判定はこの組み合わせの成立可否には
                // 使っていない(shouldPairWithNextPageはfirstImage側だけを見る)が、実際に
                // 画像を読み込めた以上、wideImageCacheへ記録しておく手間は小さく、backward/
                // forwardStepSizeが後で同期的に参照できるようになる恩恵の方が大きい
                // (wideImageCacheのコメント参照)。
                _ = isWideImage(width: secondImage.width, height: secondImage.height, pageIndex: targetIndex + 1)
            }
        }

        // 読み込み中にさらに新しいページ送りが起きていたら、この結果は古いので捨てる
        guard generation == loadGeneration, !Task.isCancelled else { return }
        // StackNest の参照ファイルの本で、表示するページが読めず、この本に恒久的な失敗(施錠が変わった・期限切れ など)が
        // 記録されていたら、理由を知らせる(以前は真っ黒のまま案内が無かった)。同じ種類は 1 度だけ。
        showImages(images, forIndex: targetIndex)
        if images.isEmpty { showStackNestPageFailureIfNeeded(at: targetIndex) }
        // 直前の表示範囲との比較で、ユーザーがどちらへ読み進めているかを決める(先読みの向き。
        // PageLoader.prefetchのdirection参照)。同じ位置の再表示や開いた直後は「不明」。
        let direction: PageLoader.PrefetchDirection
        if let previous = lastDisplayedPageRange, targetIndex != previous.lowerBound {
            direction = targetIndex > previous.lowerBound ? .forward : .backward
        } else {
            direction = .unknown
        }
        // 次にloadCurrentSpreadが呼ばれたときに参照できるよう、今回実際に表示した範囲を
        // 記録しておく(lastDisplayedPageRangeのコメント参照)。
        lastDisplayedPageRange = targetIndex..<(targetIndex + images.count)
        // 最後のページが写っているかを読書位置と一緒に残す(BookReadingState.isAtLastPage のコメント)。
        // **保存してある位置がこの画面のときだけ**書く。位置そのもの(lastPageIndex)は persistState の持ち物で、ここでは
        // 触らない ―― 「いつも最初から」で開いた最初の画面は保存した位置と違うので、ここで位置ごと書くと、残しておくはずの
        // 読書位置を先頭で上書きしてしまう(ViewerViewModelTests「いつも最初から」が捕まえた。2026-09-22)。
        let isAtLastPage = !book.pages.isEmpty && targetIndex + images.count >= book.pages.count
        // 削除済みの行は読まない(readingStateDiscarded を先に見る。SwiftData の消した行を読むと落ちうる。2026-09-27 の監査)。
        if !readingStateDiscarded {
            let stored = readingStateValue
            if stored.lastPageIndex == targetIndex, stored.isAtLastPage != isAtLastPage {
                if let readingStateHandle, !skipsPersistence {
                    readingStates.recordAtLastPage(readingStateHandle, isAtLastPage)
                } else {
                    ephemeralReadingState.isAtLastPage = isAtLastPage
                }
                scheduleSave()
            }
        }

        // コンテキストメニュー「情報を見る」(ユーザー要望)向けに、実際に表示するページの
        // 画像ファイル情報をバックグラウンドで取得しておく(pageImageInfoCacheのコメント参照)。
        // StackNest の本で表示できなかったページは、先回りして取りに行かない(2026-11-23): 読めなかった直後に、同じページを失敗している
        // StackNest へもう一度頼むことになる。CI で一度、StackNest が直る前に出したこの要求(500)に、直った後の同じページの表示が
        // 相乗りして読めなかった(StackNestPageFailureTests。primeWideImageCache の止め方も同じ件。表示できたページの分は控えて次の
        // 表示で取り消す ―― cachePageImageInfo)。「情報を見る」のパネルは開いたときに取りに行く(pageImageInfo(forPageKey:))。
        if !(book.isStackNestReference && images.isEmpty) {
            cachePageImageInfo(at: targetIndex)
        }
        if images.count > 1 {
            cachePageImageInfo(at: targetIndex + 1)
        }

        // キャンセル済みなら、先読み(周辺ページのデコード)は行わずここで打ち切る。
        // これも「古いリクエストが最新のリクエストのデコード処理待ちを引き起こす」ことを防ぐため。
        guard !Task.isCancelled, prefetch else { return }
        let radius = max(Int(preferences.prefetchPageCount), 0)
        // 見開きなら「表示中の2ページの前後にradius枚ずつ」。相方のページを先読み枠で
        // 数えてしまわないようにする(PageLoader.prefetchのdisplayedPageCount参照)。
        await pageLoader.prefetch(
            around: targetIndex, radius: radius, displayedPageCount: images.count, direction: direction
        )
    }

    /// 見開きの相方の絵。先に頼んでおいた分(`partnerTask`。StackNest の本)があればそれを待ち、待つ側が取り消されたら頼んだ分も
    /// 取り消す(切り離した Task には呼び出し側の取り消しが届かない)。無ければ、ここで頼む。
    private func partnerImage(_ partnerTask: Task<CGImage?, Never>?, at index: Int) async -> CGImage? {
        guard let partnerTask else { return await pageLoader.pageImage(at: index) }
        return await withTaskCancellationHandler {
            await partnerTask.value
        } onCancel: {
            partnerTask.cancel()
        }
    }

    /// 見開き表示中でも単ページとして扱うべき横長画像かどうかを判定する。
    ///
    /// pageIndexを渡すと、判定結果をwideImageCacheに記録する(そのページについて画像を
    /// 読み込んで実際に判定した、という事実そのものが後から同期的に再利用できる価値を持つため。
    /// wideImageCacheのコメント参照)。呼び出し側がどのページの判定かを特定できない場合
    /// (現状は無いが将来のため)はnilのままでよく、その場合は単に判定結果を返すだけで
    /// キャッシュへの記録は行わない。
    private func isWideImage(width: Int, height: Int, pageIndex: Int? = nil) -> Bool {
        guard height > 0 else { return false }
        let ratio = Double(width) / Double(height)
        let result = ratio >= preferences.singlePageAspectRatioThreshold
        if let pageIndex, book.pages.indices.contains(pageIndex) {
            wideImageCache[book.pages[pageIndex].sortKey] = result
        }
        return result
    }

    /// wideImageCacheに記録済みの横長判定結果があれば返す(無ければnil)。
    /// backwardStepSize/forwardStepSizeが、画像を読み込み直さずに同期的に参照するために使う
    /// (wideImageCacheのコメント参照)。
    private func cachedIsWideImage(at index: Int) -> Bool? {
        guard book.pages.indices.contains(index) else { return nil }
        return wideImageCache[book.pages[index].sortKey]
    }

    /// コンテキストメニュー「情報を見る」(ユーザー要望)から、指定ページの画像ファイル情報を
    /// 同期的に参照する。pageImageInfoCacheのコメント参照。まだ取得できていない場合はnilを
    /// 返す(通常は現在表示中のページのため、loadCurrentSpreadの時点で取得を開始しており、
    /// メニューを開くまでには揃っているはず)。
    func pageImageInfo(atIndex index: Int) -> PageImageInfo? {
        guard book.pages.indices.contains(index) else { return nil }
        return pageImageInfoCache[book.pages[index].sortKey]
    }

    /// 鍵のページの画像ファイル情報。キャッシュに無ければ取得して入れてから返す。「情報を見る」のパネルが、
    /// 取得が終わるのを待って描き直すために使う(2026-10-04 の監査 V-11。pageImageInfoCache は @Published でないので、
    /// 以前のパネルは「読み込み中…」のまま残った)。今の並びに無いページ(除外された・消えた)なら nil。
    func pageImageInfo(forPageKey key: String) async -> PageImageInfo? {
        if let cached = pageImageInfoCache[key] { return cached }
        guard let index = pageIndex(forPageKey: key),
              let info = await pageLoader.pageImageInfo(at: index) else { return nil }
        // 待つ間に並びが変わっていたら、取った情報は別のページのものかもしれない。鍵で確かめ直す。
        guard pageKey(at: index) == key else { return nil }
        pageImageInfoCache[key] = info
        return info
    }

    /// indexのページの画像ファイル情報を取得し、pageImageInfoCacheへ格納する。既に取得済みの
    /// ページは何もしない(同じページに何度も右クリックしても取得し直さない)。
    private func cachePageImageInfo(at index: Int) {
        guard book.pages.indices.contains(index) else { return }
        let key = book.pages[index].sortKey
        guard pageImageInfoCache[key] == nil else { return }
        let task = Task { [weak self] in
            guard let self, let info = await self.pageLoader.pageImageInfo(at: index) else { return }
            self.pageImageInfoCache[key] = info
        }
        // StackNest の本では控えておき、次の表示(loadCurrentSpread)で取り消す(2026-11-23 のレビュー)。表示したページでもヘッダーの
        // 控え(PageLoader.headerInfoCache)が無ければ StackNest へもう一度頼むので、控えずにいると、StackNest が直る前に出したこの
        // 要求(500)に、直った後の同じページの表示が相乗りして読めない(primeWideImageCache の止め方と同じ件)。取り消しは Task の
        // 取り消しで部品の要求まで届く(pageImageInfo → rawData → pageData は同じ Task の中)。
        if book.isStackNestReference {
            stackNestPageInfoTasks.append(task)
        }
    }

    /// StackNest の本で、直前の表示が始めた「情報を見る」の先回り取得(`cachePageImageInfo`)。
    private var stackNestPageInfoTasks: [Task<Void, Never>] = []

    /// `stackNestPageInfoTasks` を取り消して空にする。
    private func cancelStackNestPageInfoTasks() {
        for task in stackNestPageInfoTasks { task.cancel() }
        stackNestPageInfoTasks = []
    }

    /// index付近(前後radius枚)のうち、まだwideImageCacheに判定結果が無いページについて、
    /// 画像のヘッダー情報(PageLoader.pageSize(at:)、ピクセルデコードを伴わない)だけを使って
    /// 横長判定を行い、キャッシュへ記録しておく。
    ///
    /// PageLoader.prefetch(around:radius:)は、フルサイズ画像をデコードしてPageLoader自身の
    /// キャッシュへ格納するだけで、isWideImageによる横長判定までは行わない(判定はあくまで
    /// ViewerViewModel側の責務のため)。そのため、prefetchだけではwideImageCacheは埋まらない。
    ///
    /// 経緯(ユーザー報告): 読みかけの本を「前回の続きから」開いた場合、再開位置(targetIndex)
    /// より前のページは一度も表示・判定していないため、この本を開いた直後にwideImageCacheは
    /// 空に近い状態になる。この状態のまま「前のページへ戻る」を行うと、backwardStepSizeは
    /// キャッシュを参照できず、横長画像ヒューリスティックのフォールバック(近似)に頼ることに
    /// なり、修正前と同じ理由でページが飛ばされる不具合が再現しうる。そのため、実際に
    /// 見開きを表示するたび(loadCurrentSpread、本を開いた直後を含む)に、その付近を
    /// あらかじめ判定してキャッシュを温めておく。
    ///
    /// ピクセルデコードを伴わないPageLoader.pageSize(at:)を使うのはwideImageAspectRatios
    /// (自動レイアウト計算)と同じ理由(体感速度優先。以前はサムネイルデコードを使っていたが、
    /// 判定に必要なのは縦横比だけのため、ヘッダー読み取りだけで済むこちらに置き換えた)。
    /// 結果を待たずバックグラウンドで行い(prefetchと同じ考え方)、呼び出し元
    /// (loadCurrentSpread)をブロックしない。既に判定済みのページはmissingIndicesに
    /// 含めないため、同じ範囲に対して繰り返し呼んでも(通常のページ送りのたびに呼ばれる)
    /// 無駄な再判定は発生しない。
    private func primeWideImageCache(around index: Int, radius: Int) {
        // StackNest の本では、前のページで始めた下調べを止める(下の stackNestPrimeTask の置き換えのコメント)。新しい範囲に
        // 調べるページが無くても止める(2026-11-23): 以前は置き換えるときにだけ止めていたので、調べ終えた近傍へ戻ると、離れた
        // 場所の下調べが走り続けた。CI で一度、StackNest が直る前に出したその下調べの要求(500)に、直った後の同じページの表示が
        // 相乗り(部品は同じページの飛んでいる要求をまとめる)して読めなかった(StackNestPageFailureTests)。
        if book.isStackNestReference {
            stackNestPrimeTask?.cancel()
            stackNestPrimeTask = nil
        }
        guard book.pages.indices.contains(index), radius > 0 else { return }
        let lower = max(0, index - radius)
        let upper = min(book.pages.count - 1, index + radius)
        guard lower <= upper else { return }
        let missingIndices = (lower...upper).filter { cachedIsWideImage(at: $0) == nil }
        guard !missingIndices.isEmpty else { return }

        let isRemote = book.isStackNestReference
        let task = Task { [weak self] in
            guard let self else { return }
            for pageIndex in missingIndices {
                guard !Task.isCancelled else { return }
                guard let size = await self.pageLoader.pageSize(at: pageIndex) else {
                    // StackNest の本で寸法を取れなかったら(つながらない・応答しない)、残りも取れないとみなして止める
                    // (2026-10-18 の実測: 応答しない StackNest へ、近傍の 20 枚を 25 秒ずつ順に問い合わせ続けた)。
                    if isRemote { return }
                    continue
                }
                _ = self.isWideImage(width: size.width, height: size.height, pageIndex: pageIndex)
            }
        }
        // StackNest の本では、前のページで始めた下調べを止める(2026-10-18 のレビュー): 寸法は 1 枚ずつ取り寄せるほかなく、
        // ページを速く送ると、送るたびに始まる直列の下調べが積み重なって、もう見ていないページを何分も取り寄せ続けた。
        // ほかの本は今までどおり(手元の読み取りは速く、積み重なっても待たない)。
        if book.isStackNestReference {
            stackNestPrimeTask = task
        }
    }

    /// StackNest の本の、いちばん新しい近傍の下調べ(`primeWideImageCache`)。読めるのは試験のため(`settle()` はこれを待たない:
    /// 応答しない StackNest では待ち時間の上限まで戻らないので、待つ試験が自分で待つ)。
    private(set) var stackNestPrimeTask: Task<Void, Never>?

    /// StackNest の失敗を知らせる。読書は止めない。文言は部品の既定の文言を、表示言語とアプリの名前で(StackNestText)。
    ///
    /// 恒久的な失敗は、同じ種類なら 1 度だけ(ページが読めなかった道でも、位置の書き戻しの道でも。どちらが先に見ても、
    /// 同じ理由を 3 秒後にもう一度出さない)。一時的な失敗は毎回出す。
    private func showStackNestFailure(_ failure: StackNestViewerError) {
        if failure.isPermanent, failure.noticeKind == lastStackNestNoticeKind { return }
        lastStackNestNoticeKind = failure.noticeKind
        stackNestNotice = ViewerNotice(message: StackNestText.message(for: failure, locale: preferences.effectiveLocale))
    }

    /// ページが読めなかったときに、理由を知らせる(StackNestSessions.Book.pageFailureToShow: 恒久的な失敗、無ければその
    /// ページの一時的な失敗)。ページを送るたびに呼ばれる。恒久的な失敗は、直前に知らせたのと同じ種類なら showStackNestFailure が
    /// 出さない。一時的な失敗は読めなかったページのたびに出す(直ったかどうかは、次に読めるかで分かる)。
    private func showStackNestPageFailureIfNeeded(at index: Int) {
        let page = book.pages.indices.contains(index)
            ? StackNestPageNaming.pageIndex(fromEntryName: book.pages[index].sortKey) : nil
        guard let failure = stackNestBook?.pageFailureToShow(page: page) else { return }
        showStackNestFailure(failure)
    }

    /// ウインドウで本を開くときの、記録の決まり(ContentView.makeViewerModel と試験の ViewerHarness が同じ式を使う)。
    /// シークレットウインドウか、記録を残さない本(MangaBook.leavesNoRecord)なら DB へは書かない。StackNest の本の位置を
    /// StackNest へ返すのは、シークレットウインドウでないときだけ(init の writesBackToStackNest)。
    nonisolated static func recordingRule(
        bookLeavesNoRecord: Bool, isPrivateWindow: Bool
    ) -> (skipsPersistence: Bool, writesBackToStackNest: Bool) {
        (isPrivateWindow || bookLeavesNoRecord, !isPrivateWindow)
    }

    /// 参照ファイルの本で、開くページ(参照ファイルの startPage)の `PageRef.id`。番号は除外・並べ替えの前の本で数える
    /// (startPage は StackNest のページ番号)。範囲外なら最後のページ。参照ファイルの本でなければ nil。
    /// そのページを利用者が除外していると、並びを組み直した本に ID が無いので init は通常の判定へ落ちる(環境設定が「尋ねる」
    /// なら再開の確認が出る。まれなので受け入れる)。
    static func stackNestStartPageID(for book: MangaBook) -> String? {
        guard let reference = book.stackNestReference, !book.pages.isEmpty else { return nil }
        let name = StackNestPageNaming.entryName(
            forPage: StackNestBookReference.clampedStartPage(reference.startPage, pageCount: book.pages.count)
        )
        return book.pages.first { $0.sortKey == name }?.id
    }

    /// 開いた本の全体を走査してよいか(横長の判定の下調べ)。参照ファイルの本はしない: 1 ページごとに
    /// StackNest への往復(ページ全体の取得)になり、開くたびにページ数ぶんの要求が走る。横長の判定は表示したページの近傍
    /// (primeWideImageCache)だけで行う(レイアウトの自動計算は、記録を残さない本なのでそもそも走らない ―― skipsPersistence)。
    static func scansWholeBook(_ book: MangaBook) -> Bool {
        book.stackNestReference == nil
    }

    /// 開いた本をメタデータ(メタデータ生成の母体)に登録するか。シークレットウインドウの本は登録しない(従来どおり)。
    /// StackNest の参照ファイルの本も登録しない: 行が StackNest の Application Support の中のパスを指し、
    /// 参照ファイルが消えると「見つからない」本として残る。書誌は StackNest の側で持つ。
    static func registersMetadata(for book: MangaBook, skipsPersistence: Bool) -> Bool {
        !skipsPersistence && !book.isStackNestReference
    }

    /// 本全体の下調べが、最初の先読みの終わりを待つ上限(秒)。
    private static let warmUpPrefetchWaitLimit: TimeInterval = 10

    /// 本を開いた直後に、本全体のページについて横長判定を低優先度のバックグラウンドタスクで
    /// 先に済ませておく。
    ///
    /// 経緯(ユーザー報告): primeWideImageCache(around:radius:)は表示するたびにcurrentIndex
    /// 付近だけを先読みするが、スクロールホイールを高速に連続して回した場合、advance(forward:)
    /// は待ち行列(pageFlipQueue)へ次々に目的地を積みながらそのつど同期的に歩幅
    /// (backwardStepSize/forwardStepSize)を計算するため、その付近の先読み判定用バックグラウンド
    /// タスクが完了するより先に、まだ判定していない遠いページの歩幅計算に到達してしまうことが
    /// ある(そうなると結局、横長ヒューリスティックのフォールバック(近似)に頼ることになり、
    /// ページが飛ばされる不具合が再発しうる)。
    ///
    /// これを補うため、本を開いた時点でcurrentIndexを起点に近い順(前後交互)へ本全体を
    /// バックグラウンドで先読み判定しておく。優先度を.utilityにし、実際のページ表示に使う
    /// フルサイズ画像のデコード(.userInitiated、PageLoader.decodedImage参照)より優先度を
    /// 下げているため、通常の読書体験(表示速度)を妨げない。ピクセルデコードを伴わない
    /// PageLoader.pageSize(at:)を使うのはwideImageAspectRatiosと同じ理由(以前はサムネイル
    /// デコードを使っていたが、ヘッダー読み取りだけで済むこちらに置き換えた)。
    ///
    /// ヘッダー読み取りのみのため、以前のサムネイルデコードに比べて大幅に軽いが、数百ページ
    /// 規模の本では合計の所要時間がゼロにはならない。低優先度のバックグラウンド処理のため
    /// 許容している。開いた直後・再開位置からごく近い範囲は既にprimeWideImageCache(即座に、
    /// 同じくバックグラウンドで)がカバーするため、この関数はあくまで「その先の、より広い
    /// 範囲への保険」という位置づけ。
    ///
    /// 書庫の本では、分かった寸法を構造キャッシュへ永続化する(PageLoader.persistPageSizesIfNeeded)。
    /// 2回目以降はそこから読むので、この下調べは書庫に触らず一瞬で終わる。ソリッド7zでは
    /// 本1冊ぶんの伸長を毎回払っていた(監査 2026-09-04)ため。読む側の工夫(専用reader、
    /// サムネイルの同時生成)はPageLoader.scanPageのコメント参照。
    ///
    /// **始めるのは最初の見開きと、その周りの先読み(環境設定の枚数)を読み終えてから**(`firstSpread`、2026-09-24/25)。
    /// 下調べは PageLoader の actor の上で書庫を読むので、同時に始めると最初の見開きの読み出しや先読みと同じ列に並ぶ。ローカル
    /// では誤差だが、ネットワークボリューム上の本では 1 ページごとに往復が要り、最初の見開きがその後ろで待たされた
    /// (docs/plans/network-volume-study.md §2.1)。先読みまで待つのは、開いた直後の数ページのページ送りを先に速くするため
    /// (利用者の指摘 2026-09-25)。近傍の即時判定は primeWideImageCache が最初の見開きと一緒に済ませるので、遅らせても
    /// 高速スクロールの保険としての役目は変わらない。先読みはページを送るたびに始め直されるので、待つのは上限
    /// (`warmUpPrefetchWaitLimit`)まで。
    private func warmUpWideImageCacheForEntireBook(after firstSpread: Task<Void, Never>) {
        guard Self.scansWholeBook(book) else { return }
        let total = book.pages.count
        guard total > 0 else { return }
        let start = min(max(currentIndex, 0), total - 1)

        // currentIndexから**末尾まで書庫順**に判定し、そのあと先頭からcurrentIndexの手前までを
        // 同じく書庫順に判定する。高速スクロールで壊れやすいのは「今いる位置から少し離れた、
        // まだ見ていないページ」で、読み進める方向は前方が基本なので、前方を先に片付ける。
        //
        // 以前はcurrentIndexから前後交互に広げていたが、これはソリッド7z(7-Zipの既定)で
        // 致命的だった: 1ブロック=1本のストリームで、ライブラリは後方へは辞書の範囲(直近
        // 16〜64MB)しか戻れず、その外はブロック先頭からの伸長し直しになる。交互に広げると
        // 辞書の外へすぐ出て、一歩ごとにやり直しが起きる。監査(2026-09-04)の実測では、
        // 250MB・100ページのソリッドcb7を中央から再開すると、このウォームアップと先読みだけで
        // 275秒(辞書からの戻りを足しても228秒)の展開がPageLoaderのactorを塞ぎ、その間ページ送りが
        // 数秒ずつ待たされた。書庫順に改めて10秒(旧経路のブロック丸ごと展開は6.9秒)。
        // 詳細はSevenZipArchiveReaderの型コメント参照。zip/rar/フォルダは順序で差が出ない。
        // 近傍の即時判定はprimeWideImageCache(around:radius:)が別途担っている。
        var order: [Int] = Array(start..<total)
        order += Array(0..<start)

        // PageLoaderだけを強く捕まえる(selfは各ページで弱参照から取り直す。本を閉じたら
        // ViewerViewModelが解放されて止まる。PageLoaderは解放後の要求を空振りにする)。
        let pageLoader = self.pageLoader
        startupTasks.append(Task(priority: .utility) { [weak self] in
            await firstSpread.value
            // 最初の見開きの周りの先読み(loadCurrentSpread の終わりで始まる)が終わるまで待つ。上限あり。
            let deadline = Date().addingTimeInterval(Self.warmUpPrefetchWaitLimit)
            while !Task.isCancelled, Date() < deadline, await pageLoader.isPrefetching {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            await pageLoader.loadPersistedPageSizes()
            await pageLoader.beginWholeBookScan()
            for pageIndex in order {
                guard !Task.isCancelled, let self else { break }
                // 判定済みのページ(primeWideImageCacheが近傍を先に判定している)でもscanPageは
                // 呼ぶ ―― 初回の下調べにはサムネイルを作る仕事があり、飛ばすとその近傍だけ
                // サムネイルが無い状態になる(実測: 24ページ中14枚)。作る仕事が無ければ
                // 寸法のキャッシュを返すだけで一瞬。
                guard let size = await pageLoader.scanPage(at: pageIndex) else { continue }
                guard !Task.isCancelled else { break }
                if self.cachedIsWideImage(at: pageIndex) == nil {
                    _ = self.isWideImage(width: size.width, height: size.height, pageIndex: pageIndex)
                }
            }
            await pageLoader.endWholeBookScan()
            await pageLoader.persistPageSizesIfNeeded()
        })
    }

    /// targetIndexのページを、次のページ(targetIndex + 1)と組にして見開き表示すべきかどうかを
    /// 判定する。loadCurrentSpread(実際に止まったページの表示)とloadTransitFrame(通過中の
    /// コマの簡易表示)の両方から共通で使う(ロジックが分かれていると、どちらかだけ直し忘れる
    /// バグの元になるため)。
    ///
    /// EPUBのpage-spread-left/right/rendition:page-spread-center指定(またはDB由来の同等の
    /// 設定。3.2節)がある場合は、その指定を横長画像の自動単ページ化ヒューリスティック
    /// (isWideImage)より優先する(詳細はlayoutHint(at:)参照)。
    ///
    /// page-spread-left/rightは実際の画面上の左右を指す(EPUB仕様上、page-progression-directionに
    /// 応じて著者側が画面上の位置として付与する値。DB由来のPageLayoutState.spreadLeft/
    /// spreadRightも、anchor(forPageAtIndex:explicitState:)/anchorPinStatesのコメントで説明して
    /// いる通り、常に画面上の左右と一致させる設計にしている)。そのため「targetIndex自身が
    /// 見開きの起点(1枚目、=読み順で先に読むページ)にはなれない位置」「次のページ
    /// (targetIndex+1)が単独、またはtargetIndexより後ろのページと組むべき位置」は、読み方向に
    /// よって画面上の左右が入れ替わる(右開き=読み順で先のページが画面右、左開き=画面左。
    /// orderedCurrentImages参照)ため、判定もそれに応じて入れ替える。
    /// - 右開き: targetIndex自身がcenter/left相当なら組めない(leftは2番目に読むページ=常に
    ///   直前のページと組む)。次のページがcenter/right相当なら組めない(rightは1番目に読む
    ///   ページ=常に次のページと組む)。
    /// - 左開き: 従来通り、targetIndex自身がcenter/right相当、次のページがcenter/left相当なら
    ///   組めない。
    /// - どちらのページにも明示指定が無い場合だけ、従来通り横長画像なら単ページ扱いにする
    ///   ヒューリスティックを適用する。ただしその場合でも、previousDisplayedRangeが指定されて
    ///   いれば、その範囲のページ(直前にloadCurrentSpreadが実際に表示していたページ)を
    ///   相方として再利用することはしない(lastDisplayedPageRangeのコメント参照。「1ページだけ
    ///   送る」操作等で見開きの組み合わせを手動でずらした状態から前後にページ送りしたとき、
    ///   直前の見開きの一方を無関係な別のページと組み直してしまう不整合を防ぐため)。
    ///
    /// - Parameter previousDisplayedRange: 直前にloadCurrentSpreadが実際に表示していたページの
    ///   範囲。loadCurrentSpread以外(loadTransitFrame、通過中コマの簡易表示)から呼ぶ場合は
    ///   デフォルトのnilのままでよい(通過中の表示はあくまで見た目重視の簡易表示のため、この
    ///   制約を適用する必要が無い)。
    private func shouldPairWithNextPage(
        at targetIndex: Int, firstImage: CGImage, previousDisplayedRange: Range<Int>? = nil
    ) -> Bool {
        // 規則の本体はSpreadPairing(Models/SpreadPairing.swift)。同じ規則がこのファイルの
        // 5箇所へ別々に書かれていたため、1つにまとめてある。
        SpreadPairing.shouldPairWithNextPage(
            at: targetIndex, pageCount: book.pages.count, displayMode: displayMode,
            readingDirection: readingDirection, hint: { self.layoutHint(at: $0) },
            previousDisplayedRange: previousDisplayedRange,
            // 明示指定で結論が出た場合は評価されない(isWideImageは判定結果をキャッシュへ
            // 書き込む副作用を持つため、呼ぶ・呼ばないの順序を変えないこと)。
            isFirstImageWide: {
                self.isWideImage(
                    width: firstImage.width, height: firstImage.height, pageIndex: targetIndex
                )
            }
        )
    }

    /// 現在1枚だけ表示中(見開き表示中だが相方が見つからない、または単ページ表示モード)の
    /// とき、そのページ自身にEPUB/DB由来の明示的な見開き左右指定(center以外)があれば返す。
    /// nilなら「そもそも指定が無い(横長画像ヒューリスティックによる単ページ化、または
    /// 単ページ表示モード)」ため、通常通り中央に単ページ表示すればよい。
    ///
    /// ViewerViewはこの値を使い、EPUB Reading Systems 3.3 6.1.4節の「page-spread-left/right
    /// の指定は、相方が見つからない場合でも空白ページを挿入してでも尊重しなければならない
    /// (MUST: 'it MUST be honored (e.g., by inserting a blank page)')」という挙動を再現する
    /// (qooViewerの画像ビューアはEPUB出力前のプレビューとして機能させたい、というユーザー要望
    /// による)。
    ///
    /// 返す値(.left/.right)は常に画面上の絶対位置を表す(EPUB仕様のpage-spread-left/right
    /// 自体が画面上の絶対位置を表すプロパティであり、読み方向に応じた変換は行わない設計。
    /// Task #82の調査・PageLayoutState.spreadLeft/spreadRightの設計、layoutHint(at:)の
    /// コメント参照)。そのためViewerView側でも読み方向による変換は不要で、.leftならそのまま
    /// 画面左に実画像・画面右に空白、.rightならその逆、という単純な対応でよい。
    var currentSoleImageForcedSpreadPosition: PageSpreadPosition? {
        guard displayMode == .spread, currentImages.count == 1 else { return nil }
        let position = layoutHint(at: currentIndex)
        return position == .center ? nil : position
    }

    /// 生のページインデックスを、そのページがEPUBのpage-spread-right指定(またはDB由来の
    /// 「見開き右」設定)を持つ場合に、正しい組み合わせの起点(1つ前のページ)へ補正する。
    ///
    /// page-spread-rightは「このページは見開きの右側に配置する」という指定であり、常に
    /// その直前のページと組みになる(shouldPairWithNextPage参照)。そのため、このページを
    /// そのままcurrentIndex(=見開きの起点/1枚目)として扱ってしまうと、本来一緒に表示される
    /// はずの直前のページが表示されないまま、指定されたページだけが単独表示されてしまう。
    ///
    /// 通常のページ送り(advance)は、直前の見開き判定(shouldPairWithNextPage)に基づいて
    /// 表示枚数(1枚か2枚か)を決めてから次の目的地を計算するため、自然に正しい起点に
    /// 着地する。この補正が必要になるのは、それまでの経緯を無視してどこか任意のページへ
    /// 直接着地する経路(jump(toPageIndex:)、本を開いたときの再開位置、ページ境界での
    /// ループ折り返し)だけである。
    ///
    /// インスタンスメソッド(以前はstatic)にしたのはlayoutHint(at:)(DB由来の設定を含む)を
    /// 参照するため。init内で呼ぶ場合は、book/pageLayoutStates/bookLayoutSettingsが
    /// 出揃った後(displayMode等の代入より後)でなければならない点に注意。
    ///
    /// shouldPairWithNextPageと同じ理由(コメント参照)で、「単独で着地してはいけない位置」は
    /// 読み方向によって入れ替わる(右開き=2番目に読むページ=.left相当、左開き=.right相当)。
    ///
    /// 補正条件は2つある(どちらも結論は「1つ前のページを起点にする」):
    /// 1. rawIndex自身に「2番目に読むページ」の明示指定がある場合(上記)。
    /// 2. rawIndex自身には明示指定が無いが、直前のページに「見開きの起点(1番目に読むページ)」の
    ///    明示指定がある場合。shouldPairWithNextPageの仕様上、起点指定を持つページは相方
    ///    (=rawIndex)が無指定なら必ずそのページと組む(明示指定が横長ヒューリスティックに
    ///    勝つ)ため、rawIndexへそのまま着地するとその組を割ってしまう。
    ///
    /// どちらの条件も、組の判定が意味を持つ見開き表示中に限って補正する(単ページ表示中に適用すると、
    /// 指定したページではなく1つ前のページが表示されてしまう)。以前は条件2だけがそうで、条件1は単ページでも
    /// 寄せていた(2026-10-04 の監査 V-5・決定 1。SpreadPairing.normalizedAnchorIndexのコメント参照)。
    /// そのぶん、単ページ → 見開きの切り替え(toggleDisplayMode)と、見開き中の読み方向の切り替え
    /// (toggleReadingDirection。どちらが「2枚目」かが入れ替わる)でもこの補正を掛け直す(監査 V-10)。
    ///
    /// 経緯(条件2のユーザー報告): レイアウトの保存が無い右開きの本を自動レイアウトで開き、
    /// 見開きの左ページ(=2番目に読むページ。自動レイアウトが「見開き左」を書き込んでいる)を
    /// 右クリック→「レイアウト情報を削除する」すると、見開きが単ページ表示に崩れていた。
    /// clearPageLayoutがreloadLayoutData(focusPageKey: 削除したページ)で削除対象のページへ
    /// 表示を寄せる際、削除直後のそのページはヒントがnilのため条件1では補正されず、そのまま
    /// 削除したページが起点になっていた。すると次のページ(次の見開きの起点指定を持つ)とは
    /// 組めず(shouldPairWithNextPageのdisallowedForNext)、1枚だけの表示に落ちていた。
    /// 相方(1つ前のページ)には起点指定が残っているのだから、その組へ着地し直すのが正しい。
    ///
    /// - Parameter honorsPredecessorClaim: falseの場合、条件2を適用しない。
    ///   reloadLayoutDataがfocusPageKey無しで呼ばれた場合(=どこかへ着地し直す要求ではなく、
    ///   「今表示している位置の描き直し」)だけfalseにする。条件2は「そのページ自身は何も
    ///   語っていない」状況で周囲の指定から組を推測する補正のため、描き直しにまで適用すると、
    ///   「1ページだけ送る」で意図的にずらした組み合わせ(起点指定を持つページの直後の無指定
    ///   ページを起点にした表示)が、本の表示位置と無関係な再読込(例: 別ウインドウでの
    ///   コントラスト補正切替が投げる通知)のたびに勝手に元へ引き戻されてしまう。
    ///   条件1は適用したままにする ―― そのページ自身が「2番目に読むページ」と明示している
    ///   以上、単独起点のままでは空白ページ入りの表示になってしまうし、開いた直後の
    ///   自動レイアウト(autoLayoutForBookWithoutLayoutData)が再開位置を見開きの2枚目に
    ///   変えた場合のfocus無し再読込は、この補正が無いと正しい組で表示できない。
    private func normalizedAnchorIndex(_ rawIndex: Int, honorsPredecessorClaim: Bool = true) -> Int {
        SpreadPairing.normalizedAnchorIndex(
            rawIndex, pageCount: book.pages.count, displayMode: displayMode,
            readingDirection: readingDirection, honorsPredecessorClaim: honorsPredecessorClaim,
            hint: { self.layoutHint(at: $0) }
        )
    }

    /// reloadLayoutDataで、いま画面に出ている見開き(起点index・相方index+1)が、更新後の
    /// レイアウトデータでも2枚組のまま成立するかを同期的に判定する(reloadLayoutDataの
    /// anchorPageKey選択のコメント参照)。
    ///
    /// 判定基準はshouldPairWithNextPageの明示指定部分と同じ。どちらのページにも明示指定が
    /// 無い場合だけは横長ヒューリスティックの判定が必要になるが、この関数は同期的なAPIで
    /// 画像を読み込めないため、backwardStepSize/forwardStepSizeと同じ考え方でwideImageCacheを
    /// 参照する ―― 起点のページは直前までまさに表示していたページなので、通常は判定結果が
    /// 残っている。残っていない場合はfalse(=見開きの維持はあきらめ、従来どおり操作対象の
    /// ページを基準にする安全側)に倒す。
    private func spreadPairStillDisplayable(atAnchorIndex index: Int) -> Bool {
        SpreadPairing.spreadPairStillDisplayable(
            atAnchorIndex: index, pageCount: book.pages.count, displayMode: displayMode,
            readingDirection: readingDirection, hint: { self.layoutHint(at: $0) },
            cachedIsWide: { self.cachedIsWideImage(at: $0) }
        )
    }

    // MARK: - レイアウト設定(BookLayoutSettings/PageLayoutOverride)の解決

    /// あるページについて、EPUB由来・DB由来のどちらかにレイアウトヒントがあれば返す
    /// (優先順位: EPUB > DB。設計コンセプト2.4節)。どちらも無ければnil(呼び出し側で
    /// isWideImageヒューリスティックにフォールバックする)。
    ///
    /// 戻り値はPageSpreadPosition(left/right/center)に統一する。EPUB由来はそのまま、
    /// DB由来のPageLayoutStateはasEpubEquivalentSpreadPositionで変換する。除外(excluded)は
    /// ここには現れない(prepareBook/applyLayoutDataの時点でbook.pagesから既に取り除かれて
    /// いるため。設計コンセプト12節「アーキテクチャ上の変更点」参照)。
    private func layoutHint(at index: Int) -> PageSpreadPosition? {
        guard book.pages.indices.contains(index) else { return nil }
        // 優先順位はDB(PageLayoutOverride) > EPUBのファイル側指定。以前は逆だったが、
        // ユーザー要望によりEPUBのページ単位の見開き配置もDBへ取り込む方式(LayoutStore.
        // importSourceLayoutIfNeeded)へ変更したため、取り込み後のユーザーの編集が
        // ファイル側の指定に負けないよう入れ替えてある。
        //
        // ファイル側の指定を見るのは、取り込みがまだ行われていない/何らかの理由で行が
        // 作られなかった場合のフォールバックとして(取り込み前後で表示が変わらないようにする)。
        let pageKey = book.pages[index].sortKey
        if let stored = pageLayoutStates[pageKey]?.asEpubEquivalentSpreadPosition { return stored }
        return book.pages[index].epubSpreadPosition
    }

    /// レイアウト設定(BookLayoutSettings/PageLayoutOverride)を、実際に読書フローで使う
    /// ページ一覧に適用する。BookLoaderが返す生のMangaBookに対して、
    /// (1) ページ順序の補正(2.3節のpageOrderOverride)、
    /// (2) 除外(非表示)ページの除去(2.2節)
    /// の2つを行う。差し替えの疑いがある場合(2.5節)は何も適用せず、生のbookと差し替え
    /// ステータスをそのまま返す(呼び出し元がViewerView経由で確認ダイアログを出し、
    /// resolveLayoutReplacement(applyExisting:)で解決するまで安全側に倒す)。
    /// - Parameter replacementStatus: 差し替え検知の結果。指紋の照合はファイルへの問い合わせを
    ///   伴うため、呼び出し側(init / reloadLayoutData)が済ませたものを受け取る。
    /// 1.36以前のレイアウトを持つ本の並びを、当時の並び(従来順)へ固定する。
    /// 固定が要る場合はその並びを返す(DBへ書けない場合=シークレットウインドウでも、
    /// 戻り値をprepareBookへ渡すことで見た目だけは同じになる)。
    private static func legacyPinIfNeeded(
        for book: MangaBook, layoutStore: LayoutStore,
        replacementStatus: LayoutContentReplacementStatus, persists: Bool
    ) -> [String]? {
        guard replacementStatus == .unaffected, book.pageOrderSource == .fileName else { return nil }
        guard layoutStore.bookLayoutSettings(forBookID: book.id)?.pageOrderOverride == nil else { return nil }
        guard !layoutStore.pageOverrides(forBookID: book.id).isEmpty else { return nil }
        let rawKeys = book.pages.map(\.sortKey)
        guard PageOrder.differsByOrderSetting(keys: rawKeys) else { return nil }
        // **必ず従来順で固定する。** 今の設定で固定すると、当時のレイアウトが前提にしていた
        // 並びとは違う並びを焼き込むことになる(Bookmark.pageKeyの変換と同じ理由)。
        let pinned = rawKeys.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        if persists { layoutStore.setPageOrderOverride(for: book, pinned) }
        return pinned
    }

    private static func prepareBook(
        from rawBook: MangaBook, layoutStore: LayoutStore,
        replacementStatus: LayoutContentReplacementStatus,
        fallbackPageOrderOverride: [String]? = nil
    ) -> (
        book: MangaBook,
        replacementStatus: LayoutContentReplacementStatus,
        settings: BookLayoutSettings?,
        overrides: [String: PageLayoutState],
        rotations: [String: Int]
    ) {
        guard replacementStatus == .unaffected else {
            return (rawBook, replacementStatus, nil, [:], [:])
        }

        let settings = layoutStore.bookLayoutSettings(forBookID: rawBook.id)
        var overridesByKey: [String: PageLayoutState] = [:]
        for override in layoutStore.pageOverrides(forBookID: rawBook.id) {
            overridesByKey[override.pageKey] = override.state
        }
        let adjustedPages = applyLayoutData(
            to: rawBook.pages, pageOrderSource: rawBook.pageOrderSource,
            pageOrderOverride: settings?.pageOrderOverride ?? fallbackPageOrderOverride,
            overridesByKey: overridesByKey
        )
        let adjustedBook = MangaBook(
            id: rawBook.id,
            title: rawBook.title,
            sourceURL: rawBook.sourceURL,
            pages: adjustedPages,
            // 引き継ぎ必須。落とすとPDF/EPUBが名前順の本と誤認され、並び順の設定で
            // 並べ替えられてしまう(MangaBook.pageOrderSource参照)。
            pageOrderSource: rawBook.pageOrderSource,
            sourceLayoutHint: rawBook.sourceLayoutHint,
            // これも引き継ぎ必須。既定値(.fileSystem)に落ちると、画像を直接開いた
            // 「その場限りの本」でisTransientがfalseになる。ビューア側の本からこれを読んで
            // いるのは右クリックの「本の書き出し」の無効化判定(ViewerView)で、落としたままだと
            // **本来グレーアウトするはずの項目が選べてしまい、1枚目だけが入った1ページの
            // ファイルが黙って出来上がる**(sourceURLが渡された画像の1枚目でしかないため。
            // ViewerViewの.disabled(...)のコメント参照)。
            origin: rawBook.origin,
            // これも引き継ぎ必須。落とすと、ページは読めても書き戻し・ディスクキャッシュの除外・下調べの省略が効かなくなる。
            stackNestReference: rawBook.stackNestReference,
            // これも引き継ぎ必須(落とすと、シークレットフォルダの本が並べ替えの後から記録の残る本に変わる)。
            isInSecretFolder: rawBook.isInSecretFolder,
            // これも引き継ぎ必須(落とすと、登録を断った本 ―― リンク・ゴミ箱の中 ―― が並べ替えの後から記録の残る本に変わる)。
            unregisteredReason: rawBook.unregisteredReason,
            // これも引き継ぎ必須(落とすと、レイアウト・ブックマークの行を作るたびにメインで元ファイルへ問い合わせる ――
            // MangaBook.sourceFacts。2026-10-11 の規約監査のレビュー)。
            sourceFacts: rawBook.sourceFacts
        )
        return (adjustedBook, .unaffected, settings, overridesByKey, layoutStore.pageRotations(forBookID: rawBook.id))
    }

    /// 生のページ一覧(正準順)から、実際に読書フローで使う並びを作る。
    /// pageOrderOverride(2.3節)による並べ替え・除外(excluded、2.2節)の除去を、この順に適用する。
    ///
    /// 実体はEffectivePageOrderに一本化してある。以前はここに同じロジックの写しがあり、
    /// 「一方を変更したらもう一方にも反映すること」という注意書きで運用していたが、
    /// 並び順の設定という入力が増えたのを機に統合した(この計算はBookmark.pageIndexが指す
    /// 位置そのものを決めるため、片方だけがずれると気付きにくい形で壊れる)。
    ///
    /// **渡すのは必ず正準順のページ一覧**(rawPages)。実効順を渡してはならない
    /// (EffectivePageOrder.orderedPagesのコメント参照)。
    private static func applyLayoutData(
        to pages: [PageRef], pageOrderSource: PageOrderSource,
        pageOrderOverride: [String]?, overridesByKey: [String: PageLayoutState]
    ) -> [PageRef] {
        let excludedKeys = Set(overridesByKey.filter { $0.value == .excluded }.map(\.key))
        return EffectivePageOrder.orderedPages(
            for: pages, pageOrderSource: pageOrderSource,
            pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys
        )
    }

    /// 差し替え検知(2.5節)の確認ダイアログへの回答を反映する。
    /// - applyExisting: true(「そのまま適用する」。ページ数が一致している場合のみ選べる)の
    ///   ときは、記録済みの指紋を今回の内容で更新し(LayoutStore.acceptCurrentContent)、
    ///   ページ単位/本全体の設定を読み直す。ページ順補正・除外ページの除去も含め、
    ///   reloadLayoutData側でその場でbook.pagesへ反映される(詳細はreloadLayoutData参照。
    ///   以前は本を開き直すまで反映されない制約があったが、ユーザー要望を受けて解消した)。
    /// - applyExisting: false(「破棄する」)のときは、この本の狭義のレイアウト(読み方向・見開き強制・ページ順・ページ単位の設定)を
    ///   削除する(LayoutStore.discardPageLayout)。コレクション表紙・切り出し位置・書き出し用のカバー・補正はページの中身と関係が
    ///   無いので残す(2026-10-04 の監査 BE-2。以前は行ごと消していた)。行が残ったときは、指紋を今の中身で記録し直す ―― 古い指紋の
    ///   ままだと、次に開くたびにまた「差し替えられた」と尋ねる(行ごと消していた頃は、行と一緒に指紋も消えていた)。
    ///
    /// 「エクスポートしてから破棄する」という3択目(2.5節)は、JSONエクスポート機能の実装後に
    /// 追加する予定(現時点では「破棄する」のみ)。
    func resolveLayoutReplacement(applyExisting: Bool) {
        guard pendingLayoutReplacementStatus != nil else { return }
        // 指紋は開いたときに取ったもの(openedFingerprint。ここで stat し直さない ―― R1-2)。
        if applyExisting {
            layoutStore.acceptCurrentContent(book: book, fingerprint: openedFingerprint)
        } else {
            layoutStore.discardPageLayout(forBookID: book.id)
            layoutStore.acceptCurrentContent(book: book, fingerprint: openedFingerprint)
        }
        pendingLayoutReplacementStatus = nil
        // 差し替えの疑いがある間は見送っていたEPUB/PDFのレイアウト情報の取り込みを、
        // ここで行う(init冒頭のコメント参照)。「破棄する」を選んだ場合はレイアウトが消え、取り込み済みの印も
        // 戻っているため(LayoutStore.discardPageLayout)ファイル側の指定で作り直され、「そのまま使う」を選んだ場合は取り込み済みフラグが
        // 残っていれば何もしない(=ユーザーが残すと決めた内容がそのまま残る)。
        layoutStore.importSourceLayoutIfNeeded(for: book)
        reloadLayoutData()
        // ComicInfo.xml の向きも、疑いがある間は見送っていた(V-13。importComicInfoIfNeeded)。EPUB/PDF 以外の本だけ読み直す
        // (取り込み済みなら中で何もしない)。
        let fileName = book.sourceURL.lastPathComponent
        if !skipsPersistence, !isEpubFile(fileName), !isPDFFile(fileName) {
            startupTasks.append(Task { [weak self] in await self?.importComicInfoIfNeeded() })
        }
    }

    /// layoutDataDidChange通知によるreloadLayoutDataを、ごく短い間だけまとめてから1回だけ実行する
    /// (layoutReloadDebounceTaskのコメント参照)。待ち時間は1フレーム相当で、体感できる遅延には
    /// ならない一方、1回の操作で立て続けに届く通知(NotificationCenterのqueue: .main経由のため、
    /// それぞれ別のメインキュー処理として届く)を確実に1回へまとめられる。
    ///
    /// 万一この待ち時間の外に通知がずれ込んでも、余分な読み直しが1回増えるだけで結果は変わらない
    /// (reloadLayoutDataは常に最新状態を読み直す冪等な処理のため)。
    private func scheduleLayoutDataReload(focusPageKey: String?) {
        // 後始末の後は予約しない(releaseResources の stopObservingChanges のコメント)。
        guard !hasReleasedResources else { return }
        // focusPageKeyは「ユーザーが直接操作したページ」を指す追加情報で、通知によっては
        // 付いていない。まとめる過程で失わないよう、非nilが来たら覚えておく。
        if let focusPageKey {
            pendingLayoutReloadFocusPageKey = focusPageKey
        }
        layoutReloadDebounceTask?.cancel()
        layoutReloadDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 16_000_000) // 約1フレーム
            guard !Task.isCancelled, let self, !self.hasReleasedResources else { return }
            self.layoutReloadDebounceTask = nil
            let pendingFocusPageKey = self.pendingLayoutReloadFocusPageKey
            self.pendingLayoutReloadFocusPageKey = nil
            self.reloadLayoutData(focusPageKey: pendingFocusPageKey)
        }
    }

    /// この本のBookLayoutSettings/PageLayoutOverrideを読み直す。layoutDataChangeObserver
    /// (他ウインドウでの変更)、resolveLayoutReplacement(差し替え確認の解決)、setPageLayout/
    /// clearPageLayout/autoLayoutFromCurrentView(3.2節・3.1節の個別ページ操作)のすべてから呼ぶ。
    ///
    /// 読み方向・見開き強制の上書き、および個々のページの単一/見開き左右の状態(pairing判定・
    /// ロック判定)は、book.pagesの構造を変えずに反映できるため常に即座に反映される。
    ///
    /// ページ順補正(pageOrderOverride)・除外ページ(excluded)は、book.pages自体の構造(並び順・
    /// 含まれるページ)に関わるため、以前はこの本を開き直すまで反映されない制約があった。
    /// コンテキストメニュー/Layoutメニューで除外したページが画像ビューアの表示へ即座に反映
    /// されず不便、というユーザー要望を受け、rawPages(除外・並べ替え適用前の生のページ一覧)
    /// から都度applyLayoutDataで再構築し直し、book.pagesを丸ごと差し替えることで解消した。
    /// book.pages自体を書き換える(要素を挿入・削除する)のではなく新しい配列を作って丸ごと
    /// 差し替えているのは、pageLoader(actor)側の内部状態(readers/キャッシュ等)を巻き込まずに
    /// 済む、単純で副作用の少ない方法のため。
    ///
    /// - Parameter focusPageKey: コンテキストメニュー・Layoutメニュー(このウインドウ自身での
    ///   操作)、または「ブックマーク・レイアウトの編集」ウインドウ(他ウインドウでの操作。
    ///   layoutDataChangeObserverがnotification.userInfoの"focusPageKey"から受け取って渡す)で
    ///   ユーザーが直接操作したページのsortKey。指定があれば、以前どのページを表示していたかに
    ///   関わらず、更新後の表示にこのページを含めるよう表示位置を移動する(ユーザー要望:
    ///   「更新後のビューア画面は、直接操作されたページを表示に含める」)。そのページ自身が
    ///   除外されて消えていた場合は、PageLanding.fallbackIndexで元々あった位置に一番近い現存ページへ
    ///   自動的にフォールバックする。nil(既定値)の場合は、以前どおり現在表示中のページを
    ///   維持しようとする(読み方向の上書きなど、対象となる特定のページが無い変更向け)。
    private func reloadLayoutData(focusPageKey: String? = nil) {
        // 後始末の後は DB に触れない(保存先が手放されていることがある。releaseResources の stopObservingChanges のコメント)。
        guard !hasReleasedResources else { return }
        // 差し替えの疑いを確かめている間は、DB のレイアウトを画面に当てない(2026-10-04 の監査 V-13)。init と自動レイアウトは
        // この間 DB のレイアウトに手を出さない約束なのに、ほかのウインドウ・関係の無い本の知らせでここが走ると、疑わしい行の
        // 向き・見開き・並びがそのまま画面に当たっていた。確かめた後は resolveLayoutReplacement が読み直す(この間の知らせは
        // そこで最新を読むので落ちない)。
        guard pendingLayoutReplacementStatus == nil else { return }
        // isContrastCorrectionEnabled(このインスタンスがpageLoaderへ最後に反映した値)を基準に
        // 差分を取る。bookLayoutSettings(SwiftDataのマネージドオブジェクト)を直接比較しないのは、
        // toggleContrastCorrectionが同じModelContext上のこのオブジェクトを直接書き換えるため、
        // 「変更前」を読みたいこの時点で既に新しい値になっており、差分が取れなくなるため。
        let previousContrastCorrectionEnabled = isContrastCorrectionEnabled
        bookLayoutSettings = layoutStore.bookLayoutSettings(forBookID: book.id)
        // DB へ書かない本でメモリの上だけ切り替えた項目(補正・見開き・読み方向)は、DB の値で戻さない(2026-10-04 の監査 V-14。
        // トグルは DB へ書かないのに、関係の無いレイアウトの知らせでここが走ると DB の値へ戻っていた)。
        let newContrastCorrectionEnabled = skipsPersistence && hasUserChangedContrastCorrectionInMemory
            ? isContrastCorrectionEnabled
            : bookLayoutSettings?.contrastCorrectionEnabled ?? false
        isContrastCorrectionEnabled = newContrastCorrectionEnabled

        // 読み方向・見開き強制の上書きも、この読み直しの時点でビューアへ反映する(ユーザー要望:
        // 「ブックマーク・レイアウトの編集」ウインドウで開いている本のレイアウトを変更したら、
        // 開き直しを待たず即時ビューアに反映されること)。以前はどちらもinit(と、ビューア自身の
        // トグル操作・ComicInfo取り込み)でしか代入されず、編集ウインドウの読み方向ドロップ
        // ダウンやJSONインポートで変わっても、本を開き直すまで表示に反映されなかった。
        //
        // 上書きがnil(未設定、または設定ごと削除)の場合は現在の表示を維持する。優先順位は
        // DB(BookLayoutSettings) > BookReadingStateで、ビューアの現在値はそのフォールバック側の
        // 値そのものだから、nilへ戻ったからといって表示を変える理由は無い。
        //
        // 差分はビューアの現在値(readingDirection/displayMode)との比較で取る(上のコントラスト
        // 補正と同じ理由: マネージドオブジェクトは既に新しい値になっていて「変更前」を読めない)。
        // ビューア自身のトグル操作(toggleReadingDirection/toggleDisplayMode)が書き込んだ場合の
        // 通知エコーは、この比較が同値になるため自然に無視され、ループしない。
        //
        // 反映後のペアの組み直し(見開き左右の許可判定は読み方向で入れ替わる。
        // shouldPairWithNextPage参照)は、この関数の末尾のloadCurrentSpreadが行う。ここでの
        // 代入は、後続のnormalizedAnchorIndex/spreadPairStillDisplayableの判定より前で
        // なければならない(どちらもreadingDirection/displayModeを参照する)。
        if !(skipsPersistence && hasUserChangedReadingDirection),
           let directionOverride = bookLayoutSettings?.readingDirectionOverride,
           directionOverride != readingDirection {
            // toggleReadingDirectionと同じ後始末(resetPinchZoom)。
            resetPinchZoom()
            readingDirection = directionOverride
        }
        if !(skipsPersistence && hasUserChangedDisplayModeInMemory),
           let forcedMode = bookLayoutSettings?.forcedDisplayMode, forcedMode != displayMode {
            // toggleDisplayModeと同じ後始末(resetPinchZoom+cancelPendingPageFlip)。
            resetPinchZoom()
            cancelPendingPageFlip()
            displayMode = forcedMode
        }

        var overridesByKey: [String: PageLayoutState] = [:]
        for override in layoutStore.pageOverrides(forBookID: book.id) {
            overridesByKey[override.pageKey] = override.state
        }
        pageLayoutStates = overridesByKey
        layoutDataRevision &+= 1

        // ページごとの画像の向き。変わったページは横長の判定と「情報を見る」の控えを捨てる(寸法が入れ替わりうる)。
        // PageLoader の絵のキャッシュは向きを含めた鍵で引くので捨てなくてよい(PageLoader.rotationOverrides のコメント)。
        let newRotations = currentRotations()
        let rotationsChanged = newRotations != pageRotations
        if rotationsChanged {
            let changedKeys = Set(newRotations.keys).union(pageRotations.keys)
                .filter { newRotations[$0] != pageRotations[$0] }
            for key in changedKeys {
                wideImageCache[key] = nil
                pageImageInfoCache[key] = nil
            }
            pageRotations = newRotations
            pageRotationRevision &+= 1
        }

        let rebuiltPages = Self.applyLayoutData(
            to: rawPages, pageOrderSource: book.pageOrderSource,
            pageOrderOverride: bookLayoutSettings?.pageOrderOverride, overridesByKey: overridesByKey
        )
        let oldPages = book.pages
        // sortKeyの配列を2本作って比較すると、この関数が呼ばれるたびにページ数ぶんの
        // String配列を2つ確保することになる。要素を順に突き合わせるだけで結論は同じなので、
        // 中間配列を作らないelementsEqualで比べる。
        let pagesChanged = !rebuiltPages.lazy.map(\.sortKey).elementsEqual(oldPages.lazy.map(\.sortKey))

        var updatedBook: MangaBook?
        if pagesChanged {
            var newBook = book
            newBook.pages = rebuiltPages
            book = newBook
            updatedBook = newBook
            // ページ番号で持っているもの(ブックマーク)を、新しい並びで振り直す。
            // **ページを差し替えた直後に、必ずここで**行うこと ―― 並び順の設定変更・
            // ページの並べ替え・除外は本を開いたまま起きるため、これを怠ると鍵は正しいのに
            // 番号だけが古い並びのまま残り、別のページにブックマークが付いているように見える
            // (実機で確認した不具合。Bookmark.pageKey / reloadBookmarksのコメント参照)。
            reloadBookmarks()
        }
        // pagesChangedならbook.pagesは既にrebuiltPagesに差し替え済み、そうでなければ従来どおり
        // oldPagesのまま(参照の便宜上、以後はbook.pagesを直接使う)。
        let newPages = book.pages

        // 表示の移動先を決める基準ページのsortKey。focusPageKeyが指定されていれば常にそれを
        // 優先する。指定が無ければ、以前どおり現在表示中のページを維持しようとする。
        var anchorPageKey = focusPageKey ?? (oldPages.indices.contains(currentIndex) ? oldPages[currentIndex].sortKey : nil)

        // focusPageKeyの目的は「直接操作したページを更新後の表示に含める」ことであって、
        // そのページを見開きの起点(1枚目)へ昇格させることではない。操作対象が「いま画面に
        // 出ている見開きの2枚目」で、更新後のデータでもその見開きが2枚のまま成立するなら、
        // 起点は動かさない(起点を2枚目へ移すと、元の1枚目が置き去りになったうえ、次のページと
        // 組めない場合に見開きが単ページ表示へ崩れてしまう)。
        //
        // 経緯(ユーザー報告と、その調査で見つけた同型の不具合): 見開き表示中に
        // 「レイアウト情報を削除する」を画面の2枚目のページ(右開きなら左ページ)へ実行すると、
        // 見開きが単ページ表示に崩れていた。normalizedAnchorIndexの条件2(直前ページの
        // 起点指定への引き寄せ)は1枚目側に明示指定が残っている場合しか救えず、先に1枚目の
        // 情報を削除してから2枚目を削除する順序では、どちらのページも無指定になるため
        // やはり崩れていた。表示中の見開きが維持できるかどうかを、削除後のデータで直接
        // 確かめてから起点を決めることで、削除の順序に関係なく見開きを維持する。
        if let focusPageKey,
           let displayedRange = lastDisplayedPageRange, displayedRange.count == 2,
           oldPages.indices.contains(displayedRange.lowerBound),
           oldPages.indices.contains(displayedRange.lowerBound + 1),
           oldPages[displayedRange.lowerBound + 1].sortKey == focusPageKey {
            let firstPageKey = oldPages[displayedRange.lowerBound].sortKey
            // 並べ替え・除外を経ても、新しい並びで1枚目が操作対象の直前に残っていること
            // (この時点でbook.pages/pageLayoutStatesは更新済みのため、
            // spreadPairStillDisplayableは新しいデータで判定できる)。
            if let newFirstIndex = newPages.firstIndex(where: { $0.sortKey == firstPageKey }),
               newPages.indices.contains(newFirstIndex + 1),
               newPages[newFirstIndex + 1].sortKey == focusPageKey,
               spreadPairStillDisplayable(atAnchorIndex: newFirstIndex) {
                anchorPageKey = firstPageKey
            }
        }

        let restoredIndex: Int
        if let anchorPageKey, let newIndex = newPages.firstIndex(where: { $0.sortKey == anchorPageKey }) {
            restoredIndex = newIndex
        } else if let anchorPageKey, let oldIndex = oldPages.firstIndex(where: { $0.sortKey == anchorPageKey }) {
            // 基準ページ自身が除外されて消えていた場合、元々あった位置(oldIndex)を基準に
            // 一番近い現存ページへフォールバックする(PageLanding.fallbackIndex参照)。
            restoredIndex = PageLanding.fallbackIndex(oldPages: oldPages, currentIndex: oldIndex, newPages: newPages)
        } else {
            restoredIndex = PageLanding.fallbackIndex(oldPages: oldPages, currentIndex: currentIndex, newPages: newPages)
        }
        let clampedIndex = newPages.isEmpty ? 0 : min(max(restoredIndex, 0), newPages.count - 1)
        // 見開き右ページ単独に着地してしまわないよう、他の着地経路(jump等)と同じく補正する
        // (normalizedAnchorIndexのコメント参照。この時点でbook.pagesは既に最新のnewPagesに
        // 揃っているため、安全に呼べる)。focusPageKeyが無い呼び出しは「今表示している位置の
        // 描き直し」なので、周囲の指定から組を推測する補正(条件2)は適用しない ―― 適用すると、
        // 「1ページだけ送る」でずらした組み合わせが無関係な再読込のたびに引き戻されてしまう
        // (honorsPredecessorClaimのコメント参照)。
        currentIndex = normalizedAnchorIndex(clampedIndex, honorsPredecessorClaim: focusPageKey != nil)

        // 以下2つの枝はどちらもignorePreviousDisplayedRange: trueでloadCurrentSpreadを呼ぶ。
        // レイアウトデータの読み直しは「同じ位置の描き直し」であってページ送りではないため、
        // 「直前に表示していたページを新しい相方として再利用しない」制約(lastDisplayedPageRange、
        // shouldPairWithNextPage参照)を適用してはいけない ―― その「直前に表示していたページ」は、
        // いままさに描き直そうとしている見開きそのものだから。
        //
        // 経緯(ユーザー報告): 環境設定「レイアウト」の「保存データ」を「削除する」にして、
        // 見開き表示中の本を右クリックから書き出すと、その見開きが一時的に単ページ表示に
        // なっていた。書き出し後の後始末(ViewerView.cleanUpExportedBook)がPageLayoutOverrideを
        // 消す → layoutDataDidChange → ここ、という流れで、ページ単位の明示指定が消えたことで
        // ペア判定が横長ヒューリスティック側へ落ち、そこで初めてこの制約に引っかかっていた
        // (明示指定が残っているうちはshouldPairWithNextPageが手前で結論を出すため表面化しない)。
        //
        // ページ一覧を作り直した場合(updatedBookがある側)は、lastDisplayedPageRangeの
        // インデックス自体が古い並びを指していて意味を失っているため、なおさら参照しない。
        if let updatedBook {
            startRedraw { viewer in
                // コントラスト補正設定が(他ウインドウ等から)変わっていれば、表示の再計算より
                // 前にpageLoaderへ反映しておく(setContrastCorrectionEnabledがキャッシュを
                // 消去するため、これより後にloadCurrentSpreadを呼ばないと古い見た目のまま
                // キャッシュから返ってしまう)。
                if newContrastCorrectionEnabled != previousContrastCorrectionEnabled {
                    await viewer.pageLoader.setContrastCorrectionEnabled(newContrastCorrectionEnabled)
                }
                if rotationsChanged { await viewer.pageLoader.setRotationOverrides(newRotations) }
                // pageLoader(actor)側のindex基準の参照も、新しいbook.pagesの並びに揃える。
                // 表示の再計算(loadCurrentSpread)より前に必ず終えておく必要があるため、
                // 同じTask内で順番に行う。
                await viewer.pageLoader.updateBook(updatedBook)
                await viewer.loadCurrentSpread(ignorePreviousDisplayedRange: true)
            }
        } else {
            // 読み方向・見開き強制(この関数の冒頭で反映済み)や、focusPageKeyによる表示移動、
            // コントラスト補正設定が変わった可能性があるため、現在の表示を再計算する。
            startRedraw { viewer in
                if newContrastCorrectionEnabled != previousContrastCorrectionEnabled {
                    await viewer.pageLoader.setContrastCorrectionEnabled(newContrastCorrectionEnabled)
                }
                if rotationsChanged { await viewer.pageLoader.setRotationOverrides(newRotations) }
                await viewer.loadCurrentSpread(ignorePreviousDisplayedRange: true)
            }
        }
    }

    /// この本のBookLayoutSettings/PageLayoutOverrideが、コンテキストメニュー・Layoutメニュー・
    /// 「ブックマーク・レイアウトの編集」ウインドウのいずれから変更された場合でも、この本を
    /// 開いている他のウインドウ/タブ(自分自身を含む)へ「どのページを直接操作したか」を伝える
    /// ための通知を投げる。layoutStore.setPageLayoutState等が既に投げているbookIDのみの通知
    /// (focusPageKeyを含まない)と共存し、この通知は「ユーザーが直接操作したページを更新後の
    /// 表示に含める」(ユーザー要望)ための追加の合図として使う。
    private func postLayoutFocusChange(pageKey: String) {
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: nil, userInfo: ["bookID": book.id, "focusPageKey": pageKey]
        )
    }

    // MARK: - レイアウト操作(3節)

    /// 現在表示中のページの並び(pageKey)。単一表示、または見開き表示中でも実際には
    /// 相手が見つからず1枚だけ表示されている場合は1件、見開きで2ページとも表示されている
    /// 場合は2件(読み順)。3.1節「自動でレイアウトする」の起点(anchor)、および3.2節の
    /// 個別ページ操作の対象特定に使う。
    private var currentAnchorPageKeys: [String] {
        guard book.pages.indices.contains(currentIndex) else { return [] }
        var keys = [book.pages[currentIndex].sortKey]
        let partnerIndex = currentIndex + 1
        if currentImages.count > 1, book.pages.indices.contains(partnerIndex) {
            keys.append(book.pages[partnerIndex].sortKey)
        }
        return keys
    }

    /// orderedPageKeysの各ページについて、横長画像(見開き表示中でも単ページ扱いにすべき)
    /// かどうかを判定する。PageLoader.pageSize(at:)(ピクセルデコードを伴わない、フォーマットの
    /// ヘッダー部分だけを読む取得)を使い、アスペクト比の判定にフル解像度のデコードは必要ない
    /// ため、体感速度を優先する。
    ///
    /// 自動レイアウト計算(3.1節)・伝播範囲を伴う個別ページ操作(3.2節・3.3節)は本全体を
    /// 対象にしうるが、ヘッダー読み取りのみのため、以前のサムネイルデコード方式に比べて
    /// 数百ページ規模の本でもかなり短時間で終わる(実装検討ドキュメント9章のリスク参照。
    /// なお万一のフォーマット非対応等でヘッダーが読めなかった場合に備え、プログレス表示・
    /// キャンセルは今後の改善課題として残している)。
    private func wideImageAspectRatios(for orderedPageKeys: [String]) async -> [String: Bool] {
        let keySet = Set(orderedPageKeys)
        var result: [String: Bool] = [:]
        for (index, page) in book.pages.enumerated() where keySet.contains(page.sortKey) {
            // 既に判定済みのページは、そのままwideImageCacheの結果を使う。
            //
            // 経緯: 以前はキャッシュを一切見ずに、対象ページすべてへpageLoader.pageSize(at:)を
            // かけ直していた。しかしwarmUpWideImageCacheForEntireBookが本を開いた時点で本全体の
            // 同じ判定を済ませてキャッシュしているため、この再取得はほぼ常に「答えが手元にあるのに
            // 取り直す」二度手間になっていた。しかもpageSize(at:)はアーカイブ本(zip/rar/7z)では
            // エントリの完全な展開を伴う(ZipArchiveReader.data(at:)参照)ため、本全体を対象にする
            // 自動レイアウト計算(3.1節)では、ページ数ぶんの解凍がまるごと無駄に走っていた。
            // どちらも同じしきい値(preferences.singlePageAspectRatioThreshold)による判定で、
            // しきい値が変わればsinglePageAspectRatioThresholdObserverがキャッシュを破棄するため、
            // キャッシュを信用して問題ない。
            if let cached = wideImageCache[page.sortKey] {
                result[page.sortKey] = cached
                continue
            }
            guard let size = await pageLoader.pageSize(at: index) else { continue }
            // isWideImage(pageIndex:)にindexを渡し、この計算のついでにwideImageCacheへも
            // 記録しておく(自動レイアウト計算(3.1節)は本全体を対象にしうるため、これを
            // きっかけに一気に多くのページの判定結果がキャッシュされ、backward/forwardStepSize
            // (通常のページ送り)の同期判定の精度向上にも波及する。wideImageCacheのコメント参照)。
            result[page.sortKey] = isWideImage(width: size.width, height: size.height, pageIndex: index)
        }
        return result
    }

    /// 3.2節の操作で選んだstateから、LayoutAutoCalculatorへ渡すべきAnchor(伝播計算の起点)を
    /// 組み立てる。
    ///
    /// 「見開き右」「見開き左」は、実際の画面上の右/左と常に一致させる(ユーザー報告:
    /// 右開きの本で自動レイアウトすると、画面右のページが「見開き左」、画面左のページが
    /// 「見開き右」として編集ウインドウに表示され、実際の表示とズレていた)。読み方向
    /// (readingDirection)によって「最初に読むページ(ファイル順で早い方)」が画面のどちら側に
    /// 表示されるかが変わる(右開き=右、左開き=左。orderedCurrentImages参照)ため、
    /// どちらのページと組むか(前のページ/次のページ)の判定も読み方向で入れ替える。
    /// - 右開き(readingDirection == .rightToLeft): 「見開き右」は最初に読むページ=次の
    ///   ページと組む(自身が見開きの起点)。「見開き左」は2番目に読むページ=直前のページと組む。
    /// - 左開き: 「見開き右」は直前のページと組む(従来通り)。「見開き左」は次のページと組む。
    private func anchor(forPageAtIndex index: Int, explicitState: PageLayoutState) -> LayoutAutoCalculator.Anchor {
        let pageKey = book.pages[index].sortKey
        let pairsWithNextPage: Bool
        switch explicitState {
        case .spreadRight:
            pairsWithNextPage = readingDirection == .rightToLeft
        case .spreadLeft:
            pairsWithNextPage = readingDirection != .rightToLeft
        case .single, .excluded:
            return .init(pageKeys: [pageKey])
        }
        if pairsWithNextPage {
            guard index + 1 < book.pages.count else { return .init(pageKeys: [pageKey]) }
            return .init(pageKeys: [pageKey, book.pages[index + 1].sortKey])
        } else {
            guard index - 1 >= 0 else { return .init(pageKeys: [pageKey]) }
            return .init(pageKeys: [book.pages[index - 1].sortKey, pageKey])
        }
    }

    /// anchorの示すページ(1件または2件)へ書き込むべき、明示的な状態を組み立てて返す。
    /// anchor.pageKeysは常に[先に読むページ, 2番目に読むページ]の順(anchor(forPageAtIndex:
    /// explicitState:)参照)。どちらに「見開き右」「見開き左」を割り当てるかは読み方向による
    /// (同コメント参照)。
    ///
    /// 以前(writeAnchorPin)はこの場でlayoutStore.setPageLayoutStateを1〜2回呼んで直接
    /// 書き込んでいたが、呼び出し元がその直前に既にsetPageLayoutStates(まとめ書き)を
    /// 行っているため、1回のレイアウト操作でsave()+通知が最大3回発生していた。値を返すだけに
    /// して呼び出し元でplannedへマージしてもらうことで、書き込みを1回のトランザクションに
    /// まとめられる(setPageLayoutStatesのコメントにある「連続した通知が再読み込みの競合を
    /// 生む」問題そのものへの対策)。マージの際にこちらの値がplannedを上書きすることで、
    /// 「ユーザーが直接指定したstateが常に勝つ」という従来の順序の意味も保たれる
    /// (setPageLayoutの該当箇所のコメント参照)。
    private func anchorPinStates(
        _ anchor: LayoutAutoCalculator.Anchor, explicitState: PageLayoutState
    ) -> [String: PageLayoutState] {
        if anchor.pageKeys.count >= 2, let earlier = anchor.pageKeys.first, let later = anchor.pageKeys.dropFirst().first {
            let isRTL = readingDirection == .rightToLeft
            // 辞書リテラルで一度に組み立てると、万一earlierとlaterが同じキーだった場合に
            // 実行時トラップ(duplicate keys)になる。以前は同じキーへ2回書き込むだけで
            // 済んでいた挙動を保つため、1件ずつ入れる(通常この2つは隣接する別ページのため
            // 一致しないが、ここでクラッシュさせる意味は無い)。
            var states: [String: PageLayoutState] = [:]
            states[earlier] = isRTL ? .spreadRight : .spreadLeft
            states[later] = isRTL ? .spreadLeft : .spreadRight
            return states
        } else if let only = anchor.pageKeys.first {
            return [only: explicitState]
        }
        return [:]
    }

    /// 3.2節: 指定したページ(単一表示なら現在のページ、見開き表示なら左右いずれか)を、
    /// 指定した状態に設定する。scopeが.thisPageOnly以外の場合、3.3節の伝播範囲選択に従って
    /// 周辺ページのレイアウトも横長ヒューリスティック+パリティ計算で再計算する。
    ///
    /// 画像のアスペクト比判定(サムネイル読み込み)が必要なため非同期。呼び出し中はViewerView側で
    /// 適宜ビジー表示を出すことを想定する(このメソッド自体はビジー状態を公開しない。
    /// 今後の改善課題)。
    ///
    /// 既知の制約: 除外(.excluded)に設定した場合、既存の除外ページを伝播範囲内で「解除する」
    /// 選択肢(2.3節・3.3節で触れられている「既存の除外設定を保持しますか、それとも解除しますか」)
    /// は未実装で、常に「保持する」(既存の除外ページには触れない)として動作する。
    func setPageLayout(atIndex index: Int, to state: PageLayoutState, scope: LayoutPropagationScope) async {
        guard !skipsPersistence, book.pages.indices.contains(index) else { return }
        // 呼び出し元(コンテキストメニュー/Layoutメニュー)が直接操作したページ。anchorPinStates/
        // 伝播計算より前、book.pagesがまだ書き換わっていない時点で控えておく(ユーザー要望:
        // 更新後のビューア画面にこのページを表示に含める。reloadLayoutData(focusPageKey:)参照)。
        let targetPageKey = book.pages[index].sortKey

        guard scope != .thisPageOnly else {
            // 「このページだけ」は、ユーザーが直接操作したページ自身の行だけを書き換える。
            // 以前はここでもwriteAnchorPin(見開き左/右の相方ページへの書き込みを含む)を
            // 呼んでいたが、「ページ2を見開き左に設定すると、指示していないページ3まで
            // 見開き右に変わる」というユーザー報告により、相方ページへは触れない仕様に変更した。
            // 見開き左/右は、相方ページに明示的な設定が無くても表示時に自動でペアと判定される
            // (shouldPairWithNextPage/layoutHint参照: 隣接する2ページのどちらか一方でも
            // 明示指定があれば、もう一方がcenter/left(または center/right)相当でない限りペア
            // 表示になる)ため、相方ページの行を書き換える必要は無い。
            layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: rawPages.map(\.sortKey))
            layoutStore.setPageLayoutState(for: book, pageKey: targetPageKey, state: state)
            reloadLayoutData(focusPageKey: targetPageKey)
            postLayoutFocusChange(pageKey: targetPageKey)
            return
        }

        let pageAnchor = anchor(forPageAtIndex: index, explicitState: state)

        // 除外に設定した場合、このページ自身はパリティ計算の対象から外す(2.2節・3.3節: 除外
        // ページは計算から除外する)。それ以外の既存の除外ページは、そもそもbook.pagesに
        // 含まれていない(prepareBook時点で除去済み)ため、自然に計算対象から外れている。
        var orderedKeys = book.pages.map(\.sortKey)
        if state == .excluded {
            orderedKeys.removeAll { $0 == book.pages[index].sortKey }
        }

        let wideness = await wideImageAspectRatios(for: orderedKeys)
        let planned = LayoutAutoCalculator.recalculate(
            orderedPageKeys: orderedKeys, anchor: pageAnchor, scope: scope,
            isWideImage: { wideness[$0] ?? false }, isRightToLeft: readingDirection == .rightToLeft
        )
        // 1件ずつではなく、まとめて1回のトランザクションとして書き込む
        // (LayoutStore.setPageLayoutStatesのコメント参照)。起点ページ自身への書き込み
        // (anchorPinStates)も、別の書き込みとして分けずにここへマージして1回で済ませる
        // (以前は後続のwriteAnchorPinが更に1〜2回setPageLayoutStateを呼んでいたため、
        // 1回のレイアウト操作でsave()+通知が最大3回発生していた。anchorPinStatesのコメント参照)。
        //
        // マージの向きは「anchorPinStatesがplannedを上書きする」。これは以前
        // writeAnchorPinをplannedの適用より後に呼んでいたのと同じ意味になる(以前はplannedより
        // 前に呼んでいたため、直後にplannedで上書きされてしまうケースがあった。下のコメント参照)。
        //
        // 経緯(ユーザー報告): 本の先頭ページを「見開き左」に設定しても、実際には「単一
        // ページ」に置き換わってしまう不具合があった。原因は書き込み順序にあった:
        // writeAnchorPinを先に呼ぶと、いったんは正しくspreadLeftが書き込まれるが、
        // scope==.wholeBookの場合、直後にLayoutAutoCalculator.recalculateが内部で
        // anchorPin(起点の組み合わせをそのまま固定する処理。本来はautoLayoutFromCurrentView()
        // 向けに「現在表示されている組み合わせ」から起点の状態を再構成するための関数で、
        // ユーザーが直接指定したstateそのものは知らない)を再計算し、plannedに含めてしまう。
        // 先頭ページは相方(1つ前のページ)が存在しないためAnchorが1件だけになり、この場合
        // anchorPinの実装は常に.singleを返す(2ページ揃った通常のケースでは「見開き左/右」を
        // 返すため、この不具合は表面化しなかった)。この.singleが後から
        // layoutStore.setPageLayoutStates(planned)で書き込まれ、直前にwriteAnchorPinが
        // 書いた正しいspreadLeftを上書きしてしまっていた。writeAnchorPinをplannedの適用
        // より後に呼ぶことで、ユーザーが直接指定したstateが常に最終的な書き込みとして
        // 勝つようにする(2ページ揃った通常のケースでは、planned側のanchorPinと
        // anchorPinStatesが同じ値を書くため、どちらが勝っても結果は変わらない)。
        var merged = planned
        for (pinnedPageKey, pinnedState) in anchorPinStates(pageAnchor, explicitState: state) {
            merged[pinnedPageKey] = pinnedState
        }
        layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: rawPages.map(\.sortKey))
        layoutStore.setPageLayoutStates(for: book, merged)
        reloadLayoutData(focusPageKey: targetPageKey)
        postLayoutFocusChange(pageKey: targetPageKey)
    }

    /// 3.2節: 指定したページのレイアウト情報を削除する(「レイアウトなし」に戻す)。
    /// 伝播範囲の選択(3.3節)は行わない(このページ自体を未設定に戻すだけの操作のため)。
    func clearPageLayout(atIndex index: Int) {
        guard !skipsPersistence, book.pages.indices.contains(index) else { return }
        let targetPageKey = book.pages[index].sortKey
        layoutStore.setPageLayoutState(for: book, pageKey: targetPageKey, state: nil)
        reloadLayoutData(focusPageKey: targetPageKey)
        postLayoutFocusChange(pageKey: targetPageKey)
    }

    /// 現在表示中のページ(単一表示なら1ページ、見開き表示なら2ページ)に、既にDB由来の
    /// レイアウト情報が設定されているかどうか。Layoutメニュー/コンテキストメニューで
    /// 「レイアウト情報を削除する」項目を表示するかどうかの判定に使う(3.2節: 「既に設定が
    /// ある場合のみ表示」)。
    func hasPageLayoutOverride(atIndex index: Int) -> Bool {
        guard book.pages.indices.contains(index) else { return false }
        return pageLayoutStates[book.pages[index].sortKey] != nil
    }

    // MARK: - 画像の回転(PageRotationOverride、2026-11-23)

    /// 保存データの向きに、記録を残さない本でメモリの上だけ変えた向きを重ねたもの(pageRotations のコメント)。
    private func currentRotations() -> [String: Int] {
        var rotations = layoutStore.pageRotations(forBookID: book.id)
        guard skipsPersistence else { return rotations }
        for (key, rotation) in inMemoryRotations {
            rotations[key] = rotation
        }
        return rotations
    }

    /// いま画像を回せるか。中身が差し替わった疑いを確かめている間(`pendingLayoutReplacementStatus`)は回さない ―― その間は保存データの
    /// レイアウトを画面に当てない約束で(reloadLayoutData の冒頭)、回しても画面は変わらないのに行だけが書かれ、「設定を破棄」でその行も
    /// 消える(2026-11-23 のレビュー)。メニューの項目はこれで淡色にする。
    var canRotatePages: Bool { pendingLayoutReplacementStatus == nil && !hasReleasedResources }

    /// このページに、アプリが記録した向きがあるか(「元の向きに戻す」を押せるか)。
    func hasPageRotationOverride(atIndex index: Int) -> Bool {
        guard book.pages.indices.contains(index) else { return false }
        return pageRotations[book.pages[index].sortKey] != nil
    }

    /// このページのアプリの記録の向き(サムネイルの描き直しの目印。無ければ nil)。
    func pageRotation(atIndex index: Int) -> Int? {
        guard book.pages.indices.contains(index) else { return nil }
        return pageRotations[book.pages[index].sortKey]
    }

    /// 「画像を回転」(右クリックメニュー・メニューバー)。今見えている向きから回して、その向きを記録する。
    ///
    /// 記録するのは**元の画素から見た向き**(ファイルの向きの指定を置き換える ―― PageRotationOverride の型コメント)。回した結果が
    /// たまたまファイルの向きと同じでも記録は残す(後でファイル側の向きが変わっても、利用者が決めた向きのまま)。「元の向きに戻す」
    /// だけが記録を消す。記録を残さない本(skipsPersistence)ではメモリの上だけで回す(ユーザー要望)。
    ///
    /// 断るとき(差し替えの確認中・古いメニューの写しで記録の無いページの「元の向きに戻す」・待つ間にページが入れ替わった)は
    /// ビープを鳴らす(押せる見た目の項目が黙って何もしない、をなくす ―― CLAUDE.md)。
    func rotatePage(atIndex index: Int, _ command: PageRotationCommand) async {
        guard canRotatePages, book.pages.indices.contains(index) else { return UserFeedback.beep() }
        let page = book.pages[index]
        let newRotation: Int?
        if let delta = command.delta {
            // 今の向きはファイルの向きを知らないと決まらない(記録の無いページ)。待つ間にページが入れ替わったら何もしない。
            let current = await pageLoader.effectiveRotation(at: index)
            guard canRotatePages, book.pages.indices.contains(index), book.pages[index].sortKey == page.sortKey
            else { return UserFeedback.beep() }
            newRotation = PageRotation.normalized(current + delta)
        } else {
            guard pageRotations[page.sortKey] != nil else { return UserFeedback.beep() }
            newRotation = nil
        }
        if skipsPersistence {
            inMemoryRotations[page.sortKey] = .some(newRotation)
            // 保存データへは書かないので知らせは来ない。自分で読み直す。
            reloadLayoutData(focusPageKey: page.sortKey)
        } else {
            layoutStore.setPageRotation(for: book, pageKey: page.sortKey, rotation: newRotation)
            reloadLayoutData(focusPageKey: page.sortKey)
            postLayoutFocusChange(pageKey: page.sortKey)
        }
    }

    /// 3.1節: 「現在の表示を基準に自動でレイアウトする」。今表示している組み合わせを起点として、
    /// 本全体のレイアウトを自動で再計算・上書きする。
    ///
    /// 以前はEPUB/PDF由来の権威的なレイアウト指定を持つ本でこの操作自体を禁じていたが、
    /// ユーザー要望によりファイル側の指定はDBの初期値として取り込むだけの扱いになったため、
    /// どの形式の本でも実行できる(LayoutStore.importSourceLayoutIfNeeded参照)。
    func autoLayoutFromCurrentView() async {
        guard !skipsPersistence, !book.pages.isEmpty else { return }
        let anchorKeys = currentAnchorPageKeys
        guard !anchorKeys.isEmpty else { return }
        let pageAnchor = LayoutAutoCalculator.Anchor(pageKeys: anchorKeys)
        let orderedKeys = book.pages.map(\.sortKey)
        let wideness = await wideImageAspectRatios(for: orderedKeys)
        let planned = LayoutAutoCalculator.recalculate(
            orderedPageKeys: orderedKeys, anchor: pageAnchor, scope: .wholeBook,
            isWideImage: { wideness[$0] ?? false }, isRightToLeft: readingDirection == .rightToLeft
        )
        layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: rawPages.map(\.sortKey))
        layoutStore.setPageLayoutStates(for: book, planned)
        reloadLayoutData()
    }

    /// 環境設定「レイアウト」の「レイアウトの保存データを持っていない本を開いたとき」
    /// (ユーザー要望)。本を開いた直後に一度だけ呼ばれる。
    ///
    /// 計算そのものは「現在の表示を基準に自動でレイアウト」(autoLayoutFromCurrentView)と
    /// 同じで、違うのは起点(anchor)だけ ―― あちらが「いま画面に出ている組み合わせ」を起点に
    /// するのに対し、こちらは本の1ページ目を、設定に応じて単ページ/見開きの1枚目として
    /// 起点にする。以降のページの組み方(横長画像は常に単独、端数は末尾へ)は共通。
    ///
    /// **既にレイアウトの保存データがある本には何もしない。** ユーザーが手で付けた設定を
    /// 上書きしないためであり、EPUB/PDFのようにファイル自身がレイアウトを持つ本を
    /// 巻き込まないためでもある(それらは本を初めて開いた時点で
    /// LayoutStore.importSourceLayoutIfNeeded がDBへ取り込むので、ここへ来る頃には
    /// 「レイアウトの保存データを持っている本」になっている)。
    ///
    /// 差し替えの疑いがある間(pendingLayoutReplacementStatus)も何もしない。あの状態は
    /// 「確認ダイアログで解決されるまでDBのレイアウトデータには手を出さない」という約束で
    /// 成り立っており、ここで書き込むとその約束を破ることになる(init内で
    /// importSourceLayoutIfNeeded を見送っているのと同じ理由)。
    private func autoLayoutForBookWithoutLayoutData() async {
        let mode = preferences.missingLayoutAutoLayout
        guard mode != .none, !skipsPersistence, pendingLayoutReplacementStatus == nil,
              pageLayoutStates.isEmpty, !book.pages.isEmpty
        else { return }

        let orderedKeys = book.pages.map(\.sortKey)
        let anchorKeys: [String]
        switch mode {
        case .none:
            return
        case .firstPageSingle:
            anchorKeys = [orderedKeys[0]]
        case .firstPageSpread:
            // 2ページ目が無い(1ページだけの本)なら見開きにしようがないので単ページ扱い。
            anchorKeys = orderedKeys.count >= 2 ? Array(orderedKeys.prefix(2)) : [orderedKeys[0]]
        }

        let wideness = await wideImageAspectRatios(for: orderedKeys)
        // 待っているあいだに本を閉じた/レイアウトを手で編集した可能性があるので、
        // 書き込む直前にもう一度、前提が崩れていないことを確かめる(後始末をしたビューアは書かない ―― importComicInfoIfNeeded の
        // 頭のコメント)。
        guard !hasReleasedResources, pageLayoutStates.isEmpty, pendingLayoutReplacementStatus == nil else { return }

        let planned = LayoutAutoCalculator.recalculate(
            orderedPageKeys: orderedKeys, anchor: .init(pageKeys: anchorKeys), scope: .wholeBook,
            isWideImage: { wideness[$0] ?? false }, isRightToLeft: readingDirection == .rightToLeft
        )
        guard !planned.isEmpty else { return }
        layoutStore.pinPageOrderIfNeeded(for: book, allPageKeys: rawPages.map(\.sortKey))
        layoutStore.setPageLayoutStates(for: book, planned)
        reloadLayoutData()
    }

    /// 書き出し後の後始末(環境設定「レイアウト」の「保存データ: 削除」)で、この本の
    /// 読書位置(BookReadingState)を削除する。
    ///
    /// この本を開いたままでも呼べるように、ViewerViewModel自身に持たせてある。DBの行を
    /// 消すだけでは、この後もページを送るたびに`persistState()`が削除済みの行へ書き込もうと
    /// してしまうため、保留中の保存を捨て、以後の保存を止めるところまでを1つの操作にする
    /// (readingStateDiscardedのコメント参照)。
    func discardReadingState() {
        guard !skipsPersistence, !readingStateDiscarded, let readingStateHandle else { return }
        stopWritingReadingState()
        // 窓口が消して保存し、`.bookReadingStatesDidDelete` を出す(同じ本を開いているほかの窓も以後書かない ―― V2)。
        readingStates.discard(readingStateHandle)
    }

    /// 以後readingStateへ書かない(保留中の保存も捨てる)。行そのものは消さない ―― 他所
    /// (LibraryCleanupViewModel)が既に消した行に対して使う(readingStatesDeleteObserver参照)。
    /// discardReadingStateはこれに削除を足したもの。
    private func stopWritingReadingState() {
        // まとめ待ちの保存は窓口のもの(共有の `ModelContext` 全体を保存するだけで、消した行へは書かない)なので取り消さない。この窓からは以後予約しない。
        hasScheduledSave = false
        readingStateDiscarded = true
    }
}
