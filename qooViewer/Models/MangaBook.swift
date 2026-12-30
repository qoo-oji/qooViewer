import Foundation
import StackNestViewerKit

/// 本のソースファイル自身が持つ、本全体に関わる表示上のヒント。
/// EPUB(package documentのspine)、およびPDF(Document Catalogの`/ViewerPreferences/Direction`・
/// `/PageLayout`)の両方から読み取る(詳細はEpubStructureResolver.resolve/
/// PDFStructureResolver.resolveLayoutHint参照)。
///
/// 値が存在する項目は、その本を**初めて開いたときに1回だけ**DB(BookLayoutSettings /
/// PageLayoutOverride)へ取り込まれ、以降はDB側が優先される
/// (LayoutStore.importSourceLayoutIfNeeded(for:)参照)。ユーザーは読み方向・見開き・ページ単位の
/// レイアウトを、EPUB/PDFでも他の形式と同じように自由に変更できる。
/// 以前はここの値を常に最優先で適用し、対応する切り替え操作自体を無効化(グレーアウト)して
/// いたが、ユーザー要望によりその扱いは廃止した。
/// フォルダ・cbz/cbr/cb7ではMangaBook.sourceLayoutHint自体がnilになる。EPUBは常に非nil
/// (中の2項目自体は未指定ならnilになりうる。「EPUBである」という判定にsourceLayoutHint != nilを
/// 使っている箇所があるため、BookLoader.loadは値の有無に関わらず必ずこの構造体を作る)。
/// PDFは、カタログにどちらの項目も見つからなければ構造体自体がnilになる(EPUBと異なり、
/// PDFであること自体はsourceLayoutHintの有無で判定しない。ViewerViewModelの自動インポート
/// 判定はisEpubFile/isPDFFileで直接ファイル形式を見る)。
struct SourceLayoutHint: Equatable {
    /// EPUB: spine要素の`page-progression-direction`属性。PDF: Document Catalogの
    /// `/ViewerPreferences/Direction`(`L2R`/`R2L`)。どちらも未指定/未対応の値ならnil
    /// (その場合は強制せず、これまで通りユーザー設定/既定値に従う)。
    var pageProgressionDirection: ReadingDirection?
    /// EPUB: package documentの`rendition:spread`メタデータ。`none`は.single、`both`は.spread
    /// に対応する。`landscape`/`portrait`/`auto`/未指定は、macOSのウインドウ表示には向きの概念が
    /// 無いため強制しない(nil)。
    /// PDF: Document Catalogの`/PageLayout`。`TwoPageLeft`/`TwoPageRight`のときのみ.spreadとして
    /// 扱う(詳細はPDFStructureResolver.forcedDisplayModeのコメント参照。`SinglePage`等を
    /// .singleとして強制しないのは、多くのPDF生成ツールがこの項目自体を意図せず省略しており、
    /// EPUBのrendition:spread=noneほどの信頼度が無いため)。
    var forcedDisplayMode: DisplayMode?
}

/// この本が「どこから来たか」。アプリ側の記録(DB・ディスクキャッシュ・履歴)を残してよい本か
/// どうかを決める、永続化まわりの前提そのもの。
///
/// ■ .fileSystem 側の前提
/// このアプリのDB(SwiftData)は、BookReadingState / BookLayoutSettings / PageLayoutOverride /
/// Bookmark / BookMetadata / CollectionItem のすべてが`MangaBook.id`(=フォルダ/ファイルのフルパス)を
/// キーにしている。さらにAppState.openは本を開くたびに、そのパスのiノード番号を手がかりに
/// 「移動・リネームされた本」を追従させる(reconcileBookIDIfMoved)。
/// つまり**idが実在パスであることは、単なる慣習ではなくDB全体の不変条件**になっている。
///
/// ■ .imageFiles を「その場限りの本」にしている理由
/// 1. **複数枚のとき、その「1冊」に対応する実在パスが存在しない。** 不変条件を破ったまま従来の
///    経路へ流すと、iノードが一致してしまった**既存のレイアウト/ブックマークのbookIDが、
///    その場限りのIDへ恒久的に書き換えられる**(LayoutStoreはPageLayoutOverride.compositeKeyまで
///    書き換えるため復旧不能)。「画像Aを単体で開いてブックマーク → 後でA+Bをドロップ」だけで
///    再現する。またBookReadingStateが際限なく増え、ReadingStates.pruneが**実在する本の読書位置を
///    消す**。
/// 2. **1枚のときは実在パスをidに使えるが、それでも記録しない**(ユーザー要望)。画像を直接開く
///    のは「ちょっと見る」操作であり、枚数によって記録される/されないが変わるほうが分かりにくい。
///    1枚でも複数枚でも「渡した画像がそのまま本になり、閉じれば何も残らない」で統一する。
///
/// 扱いはシークレットウインドウで開いた本とまったく同じ。何を書かないかの全体像は
/// AppState.isPrivateWindowのコメントを正典とし、ここはその一方の入口。
/// 新しい永続化経路を足すときは、必ず両方を確認すること。
///
/// ■ .imageFiles のidに課す制約(守らないと実害が出る)
/// 1枚のときは実在パスをそのまま使う(ウインドウタイトルの拡張子表示や「Finderで表示」が
/// 自然に動くため)。**複数枚のときだけ**、対応する実在パスが無いので次の制約がかかる:
/// - **毎回ランダム**にする(安定した内容ハッシュ等にしてはいけない)。BookPageListCacheのキーは
///   SHA256(bookID)だけで指紋を含まず、ThumbnailDiskCacheの指紋もbookIDと**先頭画像**の
///   更新日時/サイズしか見ない(2枚目以降を見ない)。安定IDにすると「先頭画像は同じ・残りが違う
///   選択」でページ一覧とサムネイルが混線する。ランダムにすればこの衝突が構造的に起こらない
/// - **空文字列にしない**。多数の箇所が`URL(fileURLWithPath: bookID)`を無防備に呼んでおり、
///   空文字列はNSInvalidArgumentExceptionでハードクラッシュする
/// - **ドットを含めない**。FormatBadgeViewとplainTextTitleが`pathExtension`をそのまま読むため、
///   ドットがあると無意味な拡張子バッジが出る
///
/// nonisolated: MangaBookはBookLoader(Task.detached)が組み立ててMainActorへ渡るため
/// (PageSource/PageRefと同じ理由。ArchiveReading.swift冒頭のコメント参照)。
nonisolated enum BookOrigin: Hashable {
    /// 画像フォルダ、zip/rar/7z アーカイブ、PDF、EPUB。
    /// idはディスク上に実在するパスで、DBの全機能がそのまま使える。
    case fileSystem
    /// ユーザーが直接渡した画像ファイル(1枚でも、Finderで複数選択された複数枚でも)。
    /// アプリ側の記録は一切残さない(上のコメント参照)。
    ///
    /// 1枚のときも「同じフォルダの他の画像」へは展開しない。渡されたものがそのまま本になる、
    /// という一貫したルールにしてある(サンドボックス上、画像1枚のドロップで得られる権限は
    /// その1枚だけで、フォルダへ展開すると毎回アクセス許可パネルを挟むことになるため。
    /// フォルダ全体を開きたい場合はフォルダ自体をドロップする導線が既にある)。
    case imageFiles
}

/// 本のページ順が何で決まったか(MangaBook.pageOrderSource参照)。
nonisolated enum PageOrderSource: Hashable, Sendable {
    /// ファイル名を並べて決まった順(フォルダ・書庫・画像ファイル)。
    case fileName
    /// ファイル自身が持つページ順(PDFのページ番号、EPUBのspine)。並べ替えの対象外。
    case document

    /// 開いていない本の順(名前から決める)。
    static func assumed(forBookID bookID: String) -> PageOrderSource { isDocumentFileName(bookID) ? .document : .fileName }
}

/// 開いている1冊の漫画(画像フォルダ、zip/rar/7z アーカイブ、PDF、EPUB、画像ファイル)
struct MangaBook: Identifiable, Hashable {
    /// 一意なID。フォルダ/アーカイブのファイルパスをそのまま使う
    /// (originが.imageSelectionのときだけ例外。BookOriginのコメント参照)
    let id: String
    /// ビューワーに表示するタイトル
    let title: String
    /// 元になったフォルダ、またはアーカイブファイルの場所
    let sourceURL: URL
    /// 自然順(数字を考慮した順序)に並んだページ一覧。
    /// varなのは、ViewerViewModelが除外(非表示)・並べ替えの変更を画像ビューアの表示へ
    /// 即座に反映できるよう、本を開き直さずにこの配列を丸ごと差し替え直すことがあるため
    /// (詳細はViewerViewModel.reloadLayoutDataのコメント参照)。
    var pages: [PageRef]
    /// このページ一覧の並びが何で決まったか。
    ///
    /// `.fileName`(フォルダ・zip/rar/7z・画像ファイル)は名前順で並べたもので、表示直前にも
    /// 名前順で並べ直される(EffectivePageOrder)。`.document`(PDF・EPUB)はファイル自身が
    /// 持つページ順で、名前とは無関係なため**並べ替えてはいけない**。
    ///
    /// 既定値付きなのは、BookLoaderの生成箇所のうち名前順のものを変更せずに済ませるため。
    /// PDF・EPUBの生成箇所だけが明示的に`.document`を渡す。以前はPDF/EPUBのsortKeyが
    /// ゼロ埋めの連番(`%06d`)で、名前順に並べ直しても**偶然**同じ順になるというだけの状態
    /// だった。それに依存しないよう、由来を型として持たせている。
    var pageOrderSource: PageOrderSource = .fileName
    /// 本のソースファイル自身が持つ、本全体の表示ヒント。詳細はSourceLayoutHint参照。
    var sourceLayoutHint: SourceLayoutHint? = nil
    /// この本がどこから来たか。既定値付きなので、従来のBookLoaderの生成箇所は変更不要。
    /// 詳細はBookOrigin参照。
    var origin: BookOrigin = .fileSystem
    /// 中の書庫・PDF・EPUB・子フォルダのどれかを読めず、そのぶんのページが欠けている(`BookLoader` が付ける)。欠けたまま開いてよいが、
    /// 「無いページ」と「読めなかったページ」は違う: 書き出さない・ページ一覧を控えない・中身の差し替えとみなさない(2026-12-29。
    /// 章が一時的に読めない間に開いただけでブックマークが消えていた)。
    var isIncomplete = false

    /// StackNest の本の参照ファイル(`.stacknestbook`)から開いた本なら、その中身(StackNestViewerKit の型。`pageCount` は
    /// 参照ファイルに書かれた値で、ページ数の正は開いたときの manifest ―― `pages` の数)。ページは StackNest の API から読み
    /// (StackNestReferenceReader)、読み進めたページを書き戻す(部品の StackNestProgressReporter)。
    /// **鍵を含むのでメモリの中だけに置く** ―― MangaBook は保存されない(DB・ページ一覧のキャッシュ・保存データの書き出しは
    /// この値を読まない)。並びを組み直す所(ViewerViewModel.init)は必ず引き継ぐこと。
    var stackNestReference: StackNestBookReference? = nil
    /// StackNest が返したページの名前(StackNest の番号順。名前を返さない本は nil で、ページは番号の名前)。名前から番号を引く表の元
    /// (`StackNestSessions.book(opening:reference:)`)。セッションは参照ファイルごとに弱く共有され、開くときに manifest を読んだ
    /// セッションはビューア・編集ウインドウが作る前に手放されうるので、名前は本が運ぶ(2026-12-21。セッションだけに覚えさせて
    /// いた版では、ビューアのページの取り寄せ・書き戻しが番号を引けなかった)。並びを組み直す所(prepareBook)は必ず引き継ぐ。
    var stackNestPageNames: [String]? = nil

    // ■ 渡された本の性質(2026-12-21)。機能は StackNest を名指しせず、分岐の元の理由ごとの性質を見る(要求 Q46)。性質は理由ごとに
    // 分け、まとめない(どれか 1 つの理由だけが変わったときに食い違わないように ―― 渡し直しを頼めるようになった 2026-12-30 は、履歴だけが
    // `entersHistory` に分かれた。要求 Q47)。どれも StackNest から渡された本(`stackNestReference`)とその中身で決まる。

    /// 記録の鍵を持つか(保存データを残せるか)。ファイルの本は鍵がパス。渡された本は、渡したアプリが本の同一性を付けたときだけ
    /// 鍵(`stacknest:<同一性>`)を持つ(BookLoader。同一性の付かない古い StackNest の本は持たない)。
    var hasRecordKey: Bool { stackNestReference == nil || !PlaceKey.pointsToFile(id) }

    /// 履歴に載せるか。ファイルの本と、渡したアプリへ渡し直しを頼む券の付いた本(2026-12-30。履歴の行は利用者が選んだときだけ開くので、
    /// 頼むのは利用者の操作からだけ、という部品の約束に収まる)。
    var entersHistory: Bool { canBeReopened || stackNestReference?.reopenTicket != nil }

    /// 渡したアプリに頼らずに開き直せるか(前回の本・直前の本・コレクション)。渡された本は渡すたびに参照ファイルが作り直され鍵が
    /// 切れるので、書いても開き直しに役立たない(AppState の LastOpenedBook のコメント)。
    var canBeReopened: Bool { stackNestReference == nil }

    /// ページを 1 枚ずつ通信で取り寄せるか(下調べ・先読み・通過コマ・本の中身ブラウザ・失敗したページの要求を、1 ページごとの往復に
    /// 合わせる ―― ViewerViewModel・BookContentsBrowserState のコメント)。
    nonisolated var fetchesPagesOnDemand: Bool { stackNestReference != nil }

    /// ページの絵をディスク(サムネイルのキャッシュ)に残さないか。渡したアプリのライブラリは施錠でき、施錠した本の絵を qooViewer の
    /// キャッシュに残さない(PageLoader の init のコメント)。
    nonisolated var leavesPageImagesOffDisk: Bool { stackNestReference != nil }

    /// 本そのものが 1 つのファイルなら、その名前(形式を拡張子で決める所が使う)。フォルダの本は nil ―― `.pdf`・`.zip` という名の
    /// フォルダもある。
    nonisolated var sourceFileName: String? { sourceFacts?.isDirectory == true ? nil : sourceURL.lastPathComponent }

    /// ページの名前(拡張子)が画像の形式を表すか(ページ画像の書き出し ―― ViewerExport)。渡された本のページの名前は番号の仮の名前か、
    /// 渡したアプリが返した本の中の名前で、返ってくるバイト列が元のファイルのままかは確かめていないので、形式は中身から決める。
    var pageNamesShowFormat: Bool { stackNestReference == nil }

    /// 本を渡したアプリの名前(タイトルの印・知らせの文・「情報を見る」の場所)。ファイルの本は nil。
    nonisolated var handedOverBy: String? { stackNestReference == nil ? nil : StackNestText.senderName }

    /// 渡したアプリが指定した開く位置(参照ファイルの startPage)のページの鍵(`PageRef.sortKey`。形式の文書「What we ask of viewers」)。ファイルの本は nil。
    /// 番号は渡したアプリのページ番号で、**読み込んだままの本**(除外・並べ替えの前。並びは渡したアプリの順 ―― BookLoader)の位置で
    /// 数える。範囲外なら最後のページ。そのページを利用者が除外していると、並びを組み直した本に鍵が無いのでビューアの init は通常の
    /// 判定へ落ちる(環境設定が「尋ねる」なら再開の確認が出る。まれなので受け入れる)。
    var startPageKey: String? {
        guard let reference = stackNestReference, !pages.isEmpty else { return nil }
        return pages[StackNestBookReference.clampedStartPage(reference.startPage, pageCount: pages.count)].sortKey
    }

    /// qooViewer から辿れる「本の置き場所」(親フォルダ)があるか。StackNest の本には無い(2026-10-18、利用者の決定「本が置かれて
    /// いるフォルダという大前提が崩れる。前の表示を残さず、理由を示して隠す」): 参照ファイルは StackNest が本を渡すために自分の
    /// Application Support の中へ書いた受け渡し用のファイルで、そのフォルダは本の置き場所ではない(並ぶのはほかの本の参照ファイル。
    /// 本の実体は StackNest の書庫の中か、別の Mac にある)。前の本・次の本、同じフォルダのファイルを開く、Finder・ファイル
    /// ブラウザで表示、フォルダへのアクセスの許可は、この本では淡色にし、キーなどで届いたら理由を知らせる
    /// (`AppState.noteNoBrowsableLocation`)。サイドパネルのフォルダブラウザは一覧の代わりに理由を出す。
    var hasBrowsableLocation: Bool { stackNestReference == nil }

    /// 「本の書き出し」ができる本か(ビューアの右クリック)。画像を直接開いたその場限りの本は、sourceURL が 1 枚目の画像でしか
    /// ないので書き出せない(ViewerView の注記)。ページを 1 枚ずつ取り寄せる本(StackNest から渡された本)は、書き出しが全ページを
    /// 取り直し、鍵の付いた要求を書き出しの待ち行列から出すことになるので書き出さない。
    var canBeExported: Bool { !isTransient && !fetchesPagesOnDemand }
    /// この本を閉じた後にアプリ側の記録が一切残ってはいけないかどうか。
    /// シークレットウインドウ(AppState.isPrivateWindow)と並ぶ、もう一方の「書かない」条件。
    /// 実際のガードは、この値とisPrivateWindowをORした
    /// ViewerViewModel.skipsPersistence / BookOpening.open内のローカル変数が担う。
    var isTransient: Bool { origin == .imageFiles }

    /// 入れ子の書庫を一時フォルダへ書き出したものを開いた本か(サイドパネルの中身ブラウザの「新しい本として開く」。
    /// `BookContentsBrowserState.resolveImageClick`)。パスはこの起動の間しか無いので、保存データ・履歴・前回の本・メタデータに
    /// 残してはいけない(2026-09-22 の監査: 以前は普通の本として記録し、UUID の名前のメタデータの行や開けない履歴が残った)。
    /// 判定は窓口(`FileSystem.isTemporaryItem`。本が出来上がる前の開く要求の URL にも同じものを使う)。
    var isTemporaryCopy: Bool { FileSystem.isTemporaryItem(sourceURL) }

    /// シークレットフォルダ(`SecretFolderStore`)の中の本か。**開いた時点の値**で、`BookOpening.open` が読み込んだ直後に入れる
    /// (表示している間に一覧が変わっても揺れない ―― 次に開いたときから効く。利用者の決定 2026-10-03)。
    /// 真の本は保存データに何も残さず(`leavesNoRecord`)、表示している間はその窓をシークレットウインドウの見た目にする
    /// (`AppState.showsAsPrivate`)。
    var isInSecretFolder: Bool = false

    /// 本の実体について、保存データの行を作る・照らし合わせるときに要る事実(識別子・指紋・ブックマーク)。読み込んだ側が
    /// メインの外で求めて入れる(`BookSourceFacts`。`BookOpening.open`・レイアウトの編集ウインドウ・保存データの取り込み)。
    /// nil の本(テストが直接組んだ本)では、書き込み側がその場で求める。`==` / `hash` には入らない(下)。
    var sourceFacts: BookSourceFacts? = nil

    /// 保存データに何も残さない本(その場限りの本と、一時フォルダに書き出した入れ子の書庫と、シークレットフォルダの中の本と、
    /// 記録の鍵を持たない渡された本 ―― 同一性の付かない StackNest の本)。
    /// シークレットウインドウとORして使う(`isTransient` は「画像を直接開いた本」の意味でメニューの可否にも使うので、そちらは広げない)。
    /// シークレットウインドウと違い、窓そのものの性質(履歴の表示・サイドパネル・ほかの本への操作)は変えない ―― 止めるのは
    /// **この本への書き込みだけ**(シークレットフォルダについての利用者の決定 2026-10-03)。
    ///
    /// StackNest の本(2026-10-18、利用者の決定「シークレットフォルダの本と同じ扱い」): 参照ファイルは開くたびに同じパスへ書き直され、
    /// 中身が前回と同じ本かを qooViewer から確かめる手段が無かった。2026-12-21 から、StackNest が manifest に本の同一性を付ける本は
    /// それを記録の鍵にして残す(`hasRecordKey`。前回の本などは `canBeReopened` が、履歴は `entersHistory` が別に決める)。同一性の付かない本は今までどおり
    /// 何も残さず、読む位置は StackNest が渡す開始ページに任せる。読書位置を StackNest へ書き戻すのは保存データではないので続ける
    /// (シークレットウインドウでは止める ―― `ViewerViewModel.init(writesBackToStackNest:)`)。
    var leavesNoRecord: Bool { isTransient || isTemporaryCopy || isInSecretFolder || !hasRecordKey }

    /// `sourceURL`がこの本そのものを指しているかどうか。
    ///
    /// 複数枚の画像をまとめた本だけfalseになる。あの本のsourceURLは「先頭1ページの画像」で
    /// あって本そのものではないため、これを本の同一性の判定に使うと、後から**同じ画像1枚**を
    /// Finderで開いたときに複数枚を表示中のウインドウが「同じ本」として前面に出てきてしまう
    /// (LaunchCoordinator.openAppState(forBookAt:)参照)。
    /// 画像1枚の本は、たとえDBへ書かない本であってもsourceURLが本そのものなのでtrue。
    var isIdentifiedBySourceURL: Bool { !(origin == .imageFiles && pages.count > 1) }

    static func == (lhs: MangaBook, rhs: MangaBook) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// ウインドウのビューア(ViewerViewModel)を作り直す単位としての本の同一性。ContentView がビューアの受け渡しを
    /// やり直すきっかけ(onChange の鍵)・ViewerView の `.id`・ViewerHandoff の「同じ本」の判定がこれを使う。
    ///
    /// ふつうはパス(`id`)だけで決まる(`==` と同じ)。StackNest の参照ファイルの本は、同じパスでも接続先か鍵
    /// (`StackNestReferenceIdentity`)が替わったら別の本として扱う: StackNest は開き直すたびに同じパスへ新しい鍵で参照ファイルを
    /// 書き直す。開くページ(`startPage`)・題名だけが違う書き直しでは作り直さない(2026-10-18 のレビュー: 以前は参照の全項目で
    /// 比べていて、開く位置だけ違うファイルでも読み込み直していた)。パスだけで比べていたときは、
    /// 施錠が変わった後に部品の案内どおり「StackNest から開き直し」ても、本を表示していたウインドウのビューアが古いセッション
    /// (恒久的な失敗の記録・止まった書き戻しの役・知らせを 1 度に絞る控え)のまま残り、ページは黒いまま案内も出なかった。
    /// ページの並べ替え・除外で中身だけ変わった本は参照を引き継ぐ(ViewerViewModel.init)ので、同じ本のまま。
    /// シークレットフォルダかが変わった開き直しも別の本(ビューモデルの `skipsPersistence` は作るときに決まる)。
    var viewerIdentity: ViewerIdentity {
        ViewerIdentity(
            id: id, isInSecretFolder: isInSecretFolder, stackNestReference: stackNestReference.map(StackNestReferenceIdentity.init))
    }

    /// `viewerIdentity` の値。参照の同一性(鍵を含む)はメモリの中で比べるだけで、どこにも書かない。
    nonisolated struct ViewerIdentity: Hashable, Sendable {
        let id: String
        let isInSecretFolder: Bool
        let stackNestReference: StackNestReferenceIdentity?
    }
}

extension MangaBook {
    /// 画面(ウインドウ/タブのタイトル、ツールバーのファイル名表示)に出すこの本の名前。
    ///
    /// 1冊=1ファイル/フォルダの本、および画像1枚の本は`title`そのまま。複数枚の画像をまとめた
    /// 本だけは、`title`が**先頭1枚のファイル名**でしかなく画像1枚を開いた本と見分けがつかない
    /// ため、枚数を添える。
    ///
    /// ローカライズをBookLoader側ではなくここで行い、呼び出し側からLocaleを受け取るのは、
    /// BookLoaderがnonisolatedでAppPreferencesを持たず、あちらで`String(localized:)`すると
    /// **アプリ内の表示言語設定(AppPreferences.displayLanguage)ではなくOSのロケール**が
    /// 使われてしまうため(同じ制約がBookLoaderError.errorDescriptionのコメントに記録されている)。
    /// 表示層は`preferences.effectiveLocale`を持っているので、そこから渡してもらう
    /// (翻訳の選択まで表示言語に従わせるには`Locale.text(_:)`が要る。`Locale.text`のコメント参照)。
    ///
    /// 複数形の変化を持つ文字列にしていないのは、この分岐へ来る時点でページ数が必ず2以上のため。
    /// String Catalog側で単数形の亜種を用意する必要が無い。
    func displayName(locale: Locale) -> String {
        guard origin == .imageFiles, pages.count > 1 else { return title }
        return locale.text("\(title) (\(pages.count) images)")
    }
}

extension MangaBook {
    /// この本を開いている間、名前を変える・移す・消すと困るパス(2026-09-19 の監査の H4。FileBrowserOperations.openBookConflict)。
    /// 本そのもの(フォルダ・書庫・PDF・EPUB)。画像ファイルを直接開いた本(`.imageFiles`)は、ページの画像ファイルそれぞれ。
    var pathsInUse: [String] {
        guard origin == .imageFiles else { return [sourceURL.path] }
        return pages.compactMap { page in
            if case .file(let url) = page.source { return url.path }
            return nil
        }
    }
}
