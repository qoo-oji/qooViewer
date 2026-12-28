import Foundation

/// フォルダ選択パネル(NSOpenPanel、canChooseDirectories = true)が最後に開いたフォルダを、UserDefaultsへ記憶する小さな仕組み。
///
/// **記憶するのはパス**(パネルの最初の場所にしか使わない ―― パネルは別のプロセスで動くので権限は要らない)。権限の要る使い方をする
/// 固定の保存先(`fixedExportFolder`)だけがセキュリティスコープ付きブックマークを持ち、その置き場所は項目の記録(窓口 C の
/// `ItemRecords`、札 `.exportFolder`)(2026-12-13。以前はどの用途もブックマークを UserDefaults に書いていたが、読むのは固定の保存先
/// だけだった ―― 同じフォルダの手がかりを機能ごとに持たない。.claude/plans/identity-complete-plan-2026-12-13.md)。
///
/// AppPreferencesは既存のUserDefaultsキー(単純なBool/Double/enum rawValueのみ)のパターンに
/// 合わせているため、ブックマーク(Data)を保存するこの用途はあえて専用の仕組みとして分離して
/// いる(その判断自体は従来通り)。
///
/// 経緯: 以前は用途ごと(JSON入出力・EPUB出力先・PDF出力先)に、UserDefaultsキーだけが違う
/// 同じ実装のenumを3つコピーして持っていた(LibraryIOFolderMemory / EpubExportFolderMemory /
/// PDFExportFolderMemory)。用途ごとにキーを分けたい、という要件はキーを引数に取るだけで
/// 満たせるため、実装は1つにまとめて、用途ごとの違いはstaticなインスタンスとして表す。
struct LastUsedFolderMemory {
    /// 2026-12-13 までブックマークを書いていたキー(ほかのキーの名の元。ブックマークは移行の元として読むだけ ―― `adoptLegacyBookmark`)。
    private let defaultsKey: String
    /// 保存先。**テストのための口**で、既定はこれまでどおり`.standard`(AppPreferences.
    /// init(defaults:)・KeyBindingStore.init(defaults:)と同じ作法)。テストは実物のアプリと
    /// 同じコンテナで走るため、利用者の記憶しているフォルダを書き換えてはいけない。
    private let defaults: SavedSettings

    /// 表示用のパスを保存するキー(lastFolderPath()参照)。ブックマークのキーから派生させて
    /// おくことで、用途を1つ足すたびに2つのキーを考えずに済む。
    private var pathDefaultsKey: String { defaultsKey + ".path" }
    /// フォルダを選ぶパネルを閉じた時点で見ていた場所のパス(`folderPanelStartDirectory(current:)`)。
    private var panelDirectoryDefaultsKey: String { defaultsKey + ".panelDirectory" }

    init(defaultsKey: String, defaults: SavedSettings = .app) {
        self.defaultsKey = defaultsKey
        self.defaults = defaults
    }

    /// 記憶しているフォルダ(ブックマークから解決したもの。書き出し先など、権限の要る使い方をするとき)。
    ///
    /// **解決はメインの外で**(2026-10-11 の規約監査。以前は同期で、書き出しウインドウの「書き出す」ボタンの題を決めるために
    /// 描くたびにメインで解いていた ―― 保存先が応答しない共有の上だと窓の描画ごと止まった)。繋がっていない共有へは繋ぎに行かない
    /// (窓口の `resolveBookmark`)。パネルの最初の場所を決めるだけなら、解かずに `panelStartFolder()` を使う。
    ///
    /// 応答しなければ nil(呼び出し側はパネルへ落とし、その場で選び直せる)。
    ///
    /// - Parameter records: ブックマークの置き場所(`remember(_:panelDirectory:records:)` で覚えたもの)。
    func lastFolder(records: ItemRecords) async -> URL? {
        guard let path = lastFolderPath(), let data = await records.anchors(for: path)?.bookmarkData else { return nil }
        // 場所の割り出しは窓口 C(`ItemStatus.judge`)。在るとき(ゴミ箱の外)だけ使い、ほかはパネルへ落とす。
        return await FileSystem.read(at: URL(filePath: path)) { access in
            ItemStatus.usableURL(ofBookmark: data, access: access)
        } ?? nil
    }

    /// 記憶しているフォルダがあるか(解決はしない。ボタンの題など、描くたびに読む所のため)。固定の保存先のパスは、ブックマークを
    /// 作れたときだけ書く(`remember(_:panelDirectory:records:)`)ので、パスがあればブックマークもある。
    var hasRememberedFolder: Bool { lastFolderPath() != nil }

    /// パネル(ファイルを選ぶ・保存する)の最初の場所。**解決しない** ―― 記憶したときのパスから作るだけ(パネルは別のプロセスで動くので
    /// 開始位置に権限は要らない。`folderPanelStartDirectory(current:)` と同じ考え方)。後から動かしたフォルダなら、パネルが
    /// 既定の場所から始まるだけ。
    func panelStartFolder() -> URL? {
        lastFolderPath().map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// - Parameter panelDirectory: フォルダを選ぶパネルなら、閉じた時点で見ていた場所(`NSOpenPanel.directoryURL`)。
    ///   次に開くときの位置になる(`folderPanelStartDirectory(current:)`)。
    ///
    /// パネルの最初の場所のためのもので、ブックマークは作らない(固定の保存先は `remember(_:panelDirectory:records:)`)。
    func remember(_ folderURL: URL, panelDirectory: URL? = nil) {
        rememberPaths(folderURL, panelDirectory: panelDirectory)
    }

    /// 固定の保存先を覚える: ブックマークを作り(メインの外で ―― 2026-10-11 の規約監査。選んだフォルダが応答しない共有の上でもメインを
    /// 止めない)、項目の記録へ置いてからパスを書く。作れなければ何も変えない(以前どおり)。
    func remember(_ folderURL: URL, panelDirectory: URL? = nil, records: ItemRecords) async {
        // 手がかりは記録の共通の手順で作る(`BookRowAnchors.probeRequiringBookmark`)。
        guard let answer = await FileSystem.read(at: folderURL, { try? BookRowAnchors.probeRequiringBookmark(folderURL, access: $0) }),
              let anchors = answer else { return }
        // 選んだばかりのブックマークがいちばん新しいので、記録のものを置き換える(`ItemRecords.register`)。
        records.register(folderURL.path, anchors: anchors, owner: .exportFolder, recording: .kept)  // 本の痕跡ではない(書き出しの保存先)
        rememberPaths(folderURL, panelDirectory: panelDirectory)
    }

    private func rememberPaths(_ folderURL: URL, panelDirectory: URL?) {
        defaults.remove(forKey: defaultsKey)
        // 表示用のパス(lastFolderPath()のコメント参照)。
        defaults.set(folderURL.path, forKey: pathDefaultsKey)
        // 前の選択のときの場所を、新しい選択と組にして残さない。
        if let panelDirectory {
            defaults.set(panelDirectory.path, forKey: panelDirectoryDefaultsKey)
        } else {
            defaults.remove(forKey: panelDirectoryDefaultsKey)
        }
    }

    /// フォルダを選ぶパネル(`remember(_:panelDirectory:)` で覚えた用途)をどこから始めるか。
    ///
    /// 以前は覚えたフォルダそのものから始めていたので、FolderA の中で FolderB を選ぶと、次のパネルが FolderB の**中に入った状態**で
    /// 開いた(2026-09-17、ユーザー指摘)。よく使う項目の「＋」(FileBrowserActions.addFavoriteLocation)に揃えて、
    /// **前回パネルを閉じた時点で見ていた場所**から始める。FolderB の中まで入って何も選ばずに決めたなら FolderB の中から。
    ///
    /// - Parameter current: 呼び出し側がいま選ばれているとして持っているフォルダ(書き出しシートの保存先など)。前回このパネルで
    ///   選んだものと違えば(固定の保存先・別の経路で決まったもの)、その場所は前回のパネルと関係が無いので、その親から始める。
    /// - Returns: 覚えた場所が無い(この仕組みより前に選んだ)なら、覚えたフォルダの親。何も無ければ nil。
    ///
    /// 見ていた場所は**パスで**持つ: パネルは別のプロセスで動くので、開始位置に権限は要らない。親フォルダには権限が無いので、
    /// セキュリティスコープ付きのブックマークは作れない。
    func folderPanelStartDirectory(current: URL? = nil) -> URL? {
        let place = panelStartFolder().map {
            PanelPlace(chosen: $0, seen: (defaults.value(forKey: panelDirectoryDefaultsKey) as String?)
                .map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
        guard let current else { return place?.seen }
        return place?.startDirectory(for: current) ?? current.deletingLastPathComponent()
    }

    /// 記憶しているフォルダのパス(**表示専用**)。
    ///
    /// ブックマークの解決(`lastFolder()`)は、対象が未接続の外付け/ネットワークボリュームを
    /// 指しているとボリュームの探索を試みて秒単位でブロックしうる。環境設定の画面に
    /// 「いまどのフォルダが設定されているか」を出すだけのために、その解決を走らせたくない
    /// (RecentFilesStore.Entry.pathと同じ考え方)。
    ///
    /// ここで返るのは`remember(_:)`した時点のパスなので、フォルダが後から移動・改名されていると
    /// 実際の場所とずれる。**このパスを使ってフォルダを開いてはいけない**(サンドボックス下では
    /// アクセス権も無い)。実際に書き出すときは必ず`lastFolder(records:)`でブックマークを解決すること。
    func lastFolderPath() -> String? {
        (defaults.value(forKey: pathDefaultsKey) as String?)
    }

    /// 動いたフォルダに、覚えたパスを付いていかせる(2026-12-28)。固定の保存先のブックマークは項目の記録がパスの鍵で持つので、記録だけが
    /// 新しいパスへ移る(同じフォルダがよく使う項目などでもある)と引けなくなり、固定の保存先が黙って効かなくなった。記録は呼ぶ側
    /// (`AppStores.relocateSettings`)が付け替える。
    /// - Returns: 覚えたフォルダが動いたか。
    @discardableResult
    func relocate(using relocator: FileSystemChange.Relocator) -> Bool {
        defaults.relocatePath(forKey: panelDirectoryDefaultsKey, using: relocator)
        return defaults.relocatePath(forKey: pathDefaultsKey, using: relocator)
    }

    /// 以前 UserDefaults に書いていたブックマークを片付ける(起動の準備 ―― `AppStores.prepareItemRecords` ―― で、本の表からの移行の後に)。
    /// `records` を渡す(固定の保存先)なら、記録がまだブックマークを持たないときだけ記録へ移す。渡さない(パネルの場所だけの用途)
    /// なら、読む所の無かったブックマークを消すだけ。値の写しだけでファイルに触れない。
    func adoptLegacyBookmark(into records: ItemRecords?) {
        guard let data = (defaults.value(forKey: defaultsKey) as Data?) else { return }
        if let records, let path = lastFolderPath(), records.anchorsNow(for: [path])[path]?.bookmarkData == nil {
            records.register(path, anchors: BookRowAnchors(bookmarkData: data), owner: .exportFolder, recording: .kept)
        }
        defaults.remove(forKey: defaultsKey)
    }

    /// 「初期設定に戻す」がこの記憶ごと消せるように、使っているキーを公開する
    /// (AppPreferences.resetToDefaults参照)。
    var defaultsKeys: [String] { [defaultsKey, pathDefaultsKey, panelDirectoryDefaultsKey] }
}

extension LastUsedFolderMemory {
    /// エクスポート/インポート(JSON)のファイル選択パネル用。
    static let libraryIO = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastLibraryIOFolderBookmark")
    /// EPUB出力先フォルダパネル用(7.3節)。
    static let epubExport = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastEpubExportFolderBookmark")
    /// PDF出力先フォルダパネル用。
    static let pdfExport = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastPdfExportFolderBookmark")
    /// CBZ出力先フォルダパネル用。
    static let cbzExport = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastCbzExportFolderBookmark")
    /// パネルの場所だけの用途(固定の保存先でないもの全部)。
    static let panelFolders = [libraryIO, epubExport, pdfExport, cbzExport]

    // MARK: - 固定の保存先(環境設定「レイアウト」)

    /// 環境設定「レイアウト」で「固定の保存先」を選んだときの保存先フォルダ
    /// (ユーザー要望: 以降その形式で書き出すときは毎回このフォルダへ書き出す)。
    ///
    /// 上の3つ(パネルが最後に開いたフォルダ)とは**別のキー**にしてある。あちらは
    /// 「次にパネルを開いたときの初期位置」でしかなく、ユーザーが別のフォルダを選べば
    /// 黙って上書きされる。固定の保存先は明示的に設定したものなので、パネルの操作で
    /// 変わってしまってはいけない。
    static func fixedExportFolder(_ format: BookExportFormat, defaults: SavedSettings = .app) -> LastUsedFolderMemory {
        LastUsedFolderMemory(defaultsKey: "qooViewer.pref.fixedExportFolderBookmark.\(format.rawValue)", defaults: defaults)
    }
}

/// フォルダを選ぶパネルで前に選んだフォルダと、閉じた時点で見ていた場所。次のパネルを、選んだフォルダの**中に入った状態**ではなく
/// 前に見ていた所から始めるため(2026-09-17、ユーザー指摘)。
struct PanelPlace {
    let chosen: URL
    let seen: URL

    /// - Parameter seen: `NSOpenPanel.directoryURL`。分からなければ、選んだフォルダの親。
    init(chosen: URL, seen: URL?) {
        self.chosen = chosen
        self.seen = seen ?? chosen.deletingLastPathComponent()
    }

    /// いまのフォルダ `current` が前に選んだままなら、見ていた場所。別のものになっていれば nil(前のパネルとは関係が無い)。
    ///
    /// **文字列だけで比べる**(`PlaceKey`。2026-09-27 の監査): パスを stat すると、覚えたフォルダが応答しない共有の上のとき、
    /// パネルを出す前にメインが止まりうる。
    func startDirectory(for current: URL) -> URL? {
        PlaceKey(chosen) == PlaceKey(current) ? seen : nil
    }
}
