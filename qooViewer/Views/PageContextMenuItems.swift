import SwiftUI

/// 1ページ(サムネイル1枚)を右クリックしたときに出すメニューの中身。
///
/// ユーザー要望: サイドパネルのページモード・本の中身ブラウザ、およびページ一覧パネルの
/// サムネイルで、「Finderで開く」と「画像をエクスポート」を使えるようにしたい。
/// **3箇所で内容と挙動を必ず揃える**(要望の明示的な指示)ため、項目の並びも有効条件も
/// このビュー1つに集約している。どこかに項目を足すときは、ここへ足せば3箇所に同時に出る。
///
/// 何をFinderで示すのか・書き出しの導線が要るのかの判断も、ここ(`body`)にある。ユーザー要望の要点は次の2つ。
///   ・アーカイブの中の画像を右クリックしたときの「Finderで開く」は、**アーカイブ自体**を指す
///     (中の画像はFinderからは見えないため)
///   ・その代わり、中の画像には「画像をエクスポート」を出す
struct PageContextMenuItems: View {
    let page: PageRef
    /// 本そのものの場所。入れ子のアーカイブのページで、一時ファイルではなく本を指すために使う
    /// (PageContextMenuItems.body参照)。
    let bookSourceURL: URL?
    /// 「画像をエクスポート」が選ばれたときに呼ぶ。nilなら項目自体を出さない
    /// (本を開いていない・書き出しの橋渡しがまだ張られていない場合)。
    var onExport: (() -> Void)?

    /// このページに既にブックマークが付いているか。項目の文言を「追加」「削除」で切り替える
    /// (ユーザーの指示)。ツールバー・メニューバー・ビューアの右クリックと同じトグルの作法で、
    /// **文言そのものが登録状態を伝える** ―― ページ一覧パネルにはブックマークの印が無いため、
    /// ここだけは文言が唯一の手がかりになる。
    var isBookmarked = false

    /// falseなら、ブックマークの項目を出したまま無効にする(シークレットウインドウと、
    /// 画像を直接開いたその場限りの本)。それらのウインドウでは登録・編集の項目を
    /// 「消す」のではなく「グレーアウトする」のが、このアプリ全体の約束
    /// (AppState.isPrivateWindowのコメント参照)。
    var allowsBookmarking = true

    /// falseなら「Finder で表示」「ファイルブラウザで表示」を出したまま無効にする(置き場所の無い本 ―― StackNest の本。
    /// MangaBook.hasBrowsableLocation。示す相手が StackNest の受け渡し用の参照ファイルになるため)。
    var allowsRevealing = true

    /// ブックマークの追加/削除。nilなら項目自体を出さない(橋渡しがまだ張られていない場合。
    /// onExportと同じ扱い)。実装はViewerView.toggleBookmark(atIndex:)で、常にこの1ページ
    /// だけを対象にする(見開きの相方ページには触れない)。
    var onToggleBookmark: (() -> Void)?

    var body: some View {
        // ページそのものへの操作なので、ファイル側の操作(Finder・書き出し)より前に置き、
        // 区切り線で分ける。
        if let onToggleBookmark {
            Button(isBookmarked ? "Remove This Page from Bookmarks" : "Add This Page to Bookmarks") {
                onToggleBookmark()
            }
            .disabled(!allowsBookmarking)
            Divider()
        }
        RevealMenuItems(isEnabled: allowsRevealing) { reveal in
            // このページを「Finderで開く」ときに指す実体。
            //
            //   フォールバック先として使う(下記)。分からない場合はnilでよく、そのときは
            //   一時ファイルであってもそのまま指す(何も示さないよりはまし、という程度の意味)。
            //
            // ■ 入れ子のアーカイブについて
            // `ArchiveLocator.rootURL`は常に「ユーザーが選んだ実在のファイル」なので、入れ子の
            // 何段目のページであっても、素直に本そのもの(またはフォルダの中の章の書庫)を指す。
            //
            // それでも一時ディレクトリの判定を残してあるのは、サイドパネルの本の中身ブラウザから
            // 「新しい本として開く」で開いた本があるため ―― あの経路だけは、入れ子の書庫を独立した
            // 一時ファイルへ書き出したうえで、そのURLを本のsourceURLにする
            // (BookContentsBrowserState.resolveImageClick参照)。その一時ファイルをFinderで示しても
            // ユーザーには何の意味も無いので、代わりに本そのものを指す。
            let candidate: URL
            switch page.source {
            case .file(let url):
                candidate = url
            case .archive(let locator, _):
                candidate = locator.rootURL
            case .pdf(let container, _):
                // 書庫の中のPDFはその書庫ファイルを指す(PDFContainer.revealURL参照)。
                candidate = container.revealURL
            }
            // パスの文字列だけで決める(2026-10-25 のハング・クラッシュの監査 A8-7)。以前は `standardizedFileURL` で揃えていて、これは
            // 先頭の `/private` を外すかどうかを決めるためにファイルに触る(docs/13)ので、ネットワーク上のページの「Finder で表示」で
            // メインが待たされえた。`/private` は両方の側で揃えて比べる(共通部品の `PlaceKey`。2026-12-13)。
            let isTemporary = PlaceKey(candidate).isAtOrUnder(PlaceKey(FileManager.default.temporaryDirectory))
            reveal(isTemporary ? bookSourceURL ?? candidate : candidate, nil)
        }
        // 書庫やPDFの中の画像は、Finderで示せるのが入れ物のファイルだけなので、
        // 代わりに1枚を取り出す導線を置く(逆に、フォルダの本の画像はFinderで実物を
        // 選択できるので、この項目は出さない)。
        // このページの画像が、Finderからは直接取り出せない場所にあるかどうか
        // (= 右クリックメニューに「画像をエクスポート」を出すべきか)。
        //
        // アーカイブ(zip/cbz・rar/cbr・7z/cb7、およびEPUBの中身)に加えて、PDFのページも
        // trueにしてある。要望の文面はアーカイブだけを挙げていたが、PDFのページもFinderには
        // 1枚の画像として存在せず、「Finderで開く」がPDFファイル自体を指す点まで含めて
        // アーカイブとまったく同じ状況にあるため。フォルダの本の画像だけがfalseで、
        // そちらはFinderで実物を選択できるので書き出しの導線は要らない。
        let isInsideContainer = !page.source.isFile
        if isInsideContainer, let onExport {
            Button("Export Image…") {
                onExport()
            }
        }
    }
}

/// 「Finderで表示」と「ファイルブラウザで表示」(改善要望7 段階 8)の項目の組。示す相手はどちらも同じ。
///
/// 環境設定「ファイルブラウザを有効にする」が OFF の間は後者を出さない。場所を確かめる間に OFF になったときは、示す側
/// (`AppState.showInFileBrowser`)が何もしない。
struct RevealMenuItems: View {
    var isEnabled = true
    /// 示す相手を求めて `reveal` を呼ぶ。フォルダかどうかが分かっていれば添える(FinderReveal.reveal(_:isDirectory:) のコメント)。
    let locate: (_ reveal: @escaping @MainActor (URL, _ isDirectory: Bool?) -> Void) -> Void
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser

    var body: some View {
        Button("Show in Finder") { locate { FinderReveal.reveal($0, isDirectory: $1) } }
            .disabled(!isEnabled)
        if revealInFileBrowser.isFeatureEnabled {
            Button("Show in File Browser") { locate { [revealInFileBrowser] in revealInFileBrowser($0, isDirectory: $1) } }
                .disabled(!isEnabled)
        }
    }
}
