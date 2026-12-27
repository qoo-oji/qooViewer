import AppKit
import Foundation

/// 「Finderで開く」の共通実装(ユーザー要望: サイドパネル・ページ一覧の右クリックからも
/// 使えるようにしたい)。
///
/// この操作はもともとAppState.revealCurrentBookInFinder()とSidePanelBrowserState.openInFinder()に
/// 分かれて実装されていた。右クリックメニューを各所へ足すにあたって、同じ判断
/// (フォルダなら開く/ファイルなら親フォルダで選択状態にする)を何度も書き直さずに済むよう、
/// ここへ集約している。呼び出し元の2つは、それぞれ自分の事情に合った薄いラッパとして残す。
///
/// nonisolated: 呼び出し元がView・ViewModelの双方にまたがるため、特定のアクターに縛らない
/// (中でNSWorkspaceに触れるが、これらのAPI自体はメインスレッド専用ではない)。
nonisolated enum FinderReveal {
    /// フォルダならFinderでそのフォルダを開き、ファイルなら親フォルダを開いてそのファイルを
    /// 選択状態にする。
    ///
    /// ファイルを`NSWorkspace.open(_:)`してしまうと既定のアプリ(このアプリ自身や
    /// アーカイブユーティリティ)が起動してしまい、「場所を確認したい」という目的に合わない。
    /// Xcode・プレビューなど多くのMacアプリの「Finderで表示」と同じ挙動に揃えてある。
    ///
    /// - Parameter isDirectory: フォルダかどうかが呼び出し側で既に分かっている場合に渡す。
    ///
    ///   **サンドボックス下では、アクセス権の無いURLに対して`fileExists(atPath:)`自体が
    ///   失敗する**(実体があっても「無い」と判定され、何も起きない)。履歴などの
    ///   一覧が持っているのはセキュリティスコープの付かない表示用URLなので、そのままでは
    ///   この判定を通れない。一方で、Finderへ「ここを見せて」と頼む
    ///   `activateFileViewerSelecting`/`open`はこのアプリのアクセス権を必要としない。
    ///   種別さえ分かっていれば存在確認は省いてよいので、分かっている呼び出し側は渡すこと。
    ///   (履歴は`RecentFilesStore.Entry.isDirectory`にキャッシュ済み。コレクションの本は
    ///   セキュリティスコープ付きブックマークを解決したURLを渡せば、下の既定の経路で
    ///   正しく判定できる。)
    ///
    ///   渡さなければ、在るかと種別を **`FileSystem` の上で**確かめてから見せる(2026-10-11 の規約監査。呼び出し元はどれもメインの
    ///   ボタンの処理で、以前はここでメインで stat していた ―― 応答しない共有の上の本では押すたびに最長約 30 秒止まった)。
    static func reveal(_ url: URL, isDirectory: Bool? = nil) {
        if let isDirectory {
            performReveal(url, isDirectory: isDirectory)
            return
        }
        Task { @MainActor in
            // 見つからないなら鳴らし、応答しないなら理由を言う(以前は黙って何もしなかった。2026-10-06 の応答性の点検 R3-4)。
            switch await self.isDirectory(at: url) {
            case .success(let isDirectory): performReveal(url, isDirectory: isDirectory)
            case .failure(.timedOut): BookOpenFailure.alertNotResponding([url])
            case .failure: UserFeedback.beep()
            }
        }
    }

    /// フォルダかどうか(「Finder で表示」「ファイルブラウザで表示」が共有する)。無い・応答しないなら、その理由。
    static func isDirectory(at url: URL) async -> Result<Bool, BookOpenFailure> {
        let found = await FileSystem.read(at: url) { access -> Bool? in
            // スコープ付きで解決されたURLなら、ここで開いてから確認する必要がある。
            // スコープの付いていないURLではfalseが返るだけで無害(開閉は回数さえ
            // 釣り合っていればよい。ItemStatus.judge と同じ考え方)。
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            return (try? access.info(url, followingLinks: true, [.kind]).get()).map { $0.kind == .folder }
        }
        guard let found else { return .failure(.timedOut) }
        return found.map { .success($0) } ?? .failure(.missing)
    }

    /// 本をいくつかまとめて見せる(スマートライブラリ・メタデータの編集の複数選択。2026-12-18 にまとめた ―― メタデータの編集はフォルダの本
    /// 1 冊でも親で選んでいて、ほかの画面と見え方が違った)。1 つなら `reveal(_:isDirectory:)`(フォルダは開く)、2 つ以上は親で選ぶ。
    /// - Parameter isDirectory: 1 つのときの種別(`reveal(_:isDirectory:)` の同名の引数)。
    static func reveal(_ urls: [URL], isDirectory: Bool? = nil) {
        guard urls.count != 1 else { return reveal(urls[0], isDirectory: isDirectory) }
        guard !urls.isEmpty else { return }
        carryOut(plan(for: urls, isDirectory: nil))
    }

    /// 見せ方(テストの口)。
    enum Plan: Equatable {
        /// Finder でこのフォルダを開く。
        case open(URL)
        /// 親フォルダを開いてこれらを選ぶ。
        case select([URL])
    }

    /// 見せ方の決まり: 1 つのフォルダなら開き、1 つのファイルなら親で選ぶ(`NSWorkspace.open` でファイルを開くと既定のアプリが起動する ――
    /// 目的は場所の確認)。2 つ以上は種別に関わらず親で選ぶ。
    /// - Parameter isDirectory: 1 つのときの種別(2 つ以上なら見ない)。
    static func plan(for urls: [URL], isDirectory: Bool?) -> Plan {
        if urls.count == 1, isDirectory == true { return .open(urls[0]) }
        return .select(urls)
    }

    private static func performReveal(_ url: URL, isDirectory: Bool) {
        carryOut(plan(for: [url], isDirectory: isDirectory))
    }

    private static func carryOut(_ plan: Plan) {
        switch plan {
        case .open(let url): NSWorkspace.shared.openWithoutWaiting(url)
        case .select(let urls): NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    /// Finder の「情報を見る」ウインドウを開く(2026-09-18。ファイルブラウザの右クリックから、2026-09-22 にスマート
    /// ライブラリの右クリックからも使うのでここへ移した)。
    ///
    /// 情報ウインドウは Finder の一部で、開く公開 API は無い。Finder が公開しているサービス
    /// 「Finder/Show Info」(Finder の Info.plist の NSServices。サービスメニューの「Finder で情報を見る」と同じ経路)へ、
    /// URL を載せたペーストボードを渡して頼む。Apple Events ではないので、Finder を操作する許可のダイアログも
    /// エンタイトルメントの例外も要らない。**サンドボックスの中からでも開き、読む権限の無いファイルでも開く**
    /// (ファイルを読むのは Finder。qooViewer と同じエンタイトルメントの検証アプリで実測)。
    /// ペーストボードは一般のものを汚さないよう専用の名前のものを使い回す。
    @MainActor
    static func showInfo(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.qooProject.qooViewer.showInfo"))
        pasteboard.clearContents()
        guard pasteboard.writeObjects(urls.map { $0 as NSURL }),
              NSPerformService("Finder/Show Info", pasteboard) else {
            // Finder が応じなかったとき(実測では起きていない)。黙っていると押しても何も起きないように見えるので鳴らす。
            UserFeedback.beep()
            return
        }
    }
}

/// 1ページ(`PageRef`)を右クリックしたときに、Finder上で何を指し、書き出しの導線が要るのか。
///
/// ユーザー要望の要点は次の2つ。
///   ・アーカイブの中の画像を右クリックしたときの「Finderで開く」は、**アーカイブ自体**を指す
///     (中の画像はFinderからは見えないため)
///   ・その代わり、中の画像には「画像をエクスポート」を出す
/// サイドパネルの本の中身ブラウザ・ページモードと、ページ一覧パネルの3箇所で判断を揃える
/// ため、ここ1箇所に集約している。
nonisolated enum PageFileAccess {
    /// このページを「Finderで開く」ときに指す実体。
    ///
    /// - Parameter bookSourceURL: 本そのものの場所。入れ子になったアーカイブのページで
    ///   フォールバック先として使う(下記)。分からない場合はnilでよく、そのときは
    ///   一時ファイルであってもそのまま指す(何も示さないよりはまし、という程度の意味)。
    ///
    /// ■ 入れ子のアーカイブについて
    /// `ArchiveLocator.rootURL`は常に「ユーザーが選んだ実在のファイル」なので、入れ子の
    /// 何段目のページであっても、素直に本そのもの(またはフォルダの中の章の書庫)を指す。
    ///
    /// それでも一時ディレクトリの判定を残してあるのは、サイドパネルの本の中身ブラウザから
    /// 「新しい本として開く」で開いた本があるため ―― あの経路だけは、入れ子の書庫を独立した
    /// 一時ファイルへ書き出したうえで、そのURLを本のsourceURLにする
    /// (BookContentsBrowserState.resolveImageClick参照)。その一時ファイルをFinderで示しても
    /// ユーザーには何の意味も無いので、代わりに本そのものを指す。
    static func revealTargetURL(for page: PageRef, bookSourceURL: URL?) -> URL {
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
        if isInTemporaryDirectory(candidate), let bookSourceURL { return bookSourceURL }
        return candidate
    }

    /// このページの画像が、Finderからは直接取り出せない場所にあるかどうか
    /// (= 右クリックメニューに「画像をエクスポート」を出すべきか)。
    ///
    /// アーカイブ(zip/cbz・rar/cbr・7z/cb7、およびEPUBの中身)に加えて、PDFのページも
    /// trueにしてある。要望の文面はアーカイブだけを挙げていたが、PDFのページもFinderには
    /// 1枚の画像として存在せず、「Finderで開く」がPDFファイル自体を指す点まで含めて
    /// アーカイブとまったく同じ状況にあるため。フォルダの本の画像だけがfalseで、
    /// そちらはFinderで実物を選択できるので書き出しの導線は要らない。
    static func isInsideContainer(_ page: PageRef) -> Bool {
        !page.source.isFile
    }

    /// パスの文字列だけで決める(2026-10-25 のハング・クラッシュの監査 A8-7)。以前は `standardizedFileURL` で揃えていて、これは
    /// 先頭の `/private` を外すかどうかを決めるためにファイルに触る(docs/13)ので、ネットワーク上のページの「Finder で表示」で
    /// メインが待たされえた。`/private` は両方の側で揃えて比べる(共通部品の `PlaceKey`。2026-12-13)。
    private static func isInTemporaryDirectory(_ url: URL) -> Bool {
        PlaceKey(url).isAtOrUnder(PlaceKey(FileManager.default.temporaryDirectory))
    }
}

extension NSWorkspace {
    /// 利用者のファイル・フォルダを既定のアプリ(フォルダなら Finder)で開く。**呼んだスレッドで待たない**
    /// (2026-10-25 のハング・クラッシュの監査 A7-2)。
    ///
    /// 同期の `open(_:)` は、開く先を決めるために LaunchServices がファイルを調べ終わるまで呼んだスレッド(メイン)で待つので、
    /// 応答しない共有の上のファイルを開くと、SMB で約 30 秒・hard マウントの NFS では無期限にメインが止まった(複数選べばその数だけ
    /// 続けて)。completionHandler 付きの版は Apple の文書で「非同期に開く・どのスレッドから呼んでもよい」とされている。
    /// 結果は待たない(同期の版の答えも使っていなかった)ので、ハンドラは渡さない ―― 渡すとメインの外で呼ばれ、
    /// 既定の MainActor に推論された閉包が実行時の隔離の確かめで落ちうる。
    nonisolated func openWithoutWaiting(_ url: URL) {
        open(url, configuration: OpenConfiguration(), completionHandler: nil)
    }
}
