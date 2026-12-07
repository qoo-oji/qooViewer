import Foundation

/// フォルダ選択パネル(NSOpenPanel、canChooseDirectories = true)が最後に開いたフォルダと、書き出しの固定の保存先を、
/// 用途の鍵ごとに UserDefaults へ記憶する小さな仕組み。
///
/// AppPreferencesは既存のUserDefaultsキー(単純なBool/Double/enum rawValueのみ)のパターンに
/// 合わせているため、この用途はあえて専用の仕組みとして分離している(その判断自体は従来通り)。
///
/// 経緯: 以前は用途ごと(JSON入出力・EPUB出力先・PDF出力先)に、UserDefaultsキーだけが違う
/// 同じ実装のenumを3つコピーして持っていた(LibraryIOFolderMemory / EpubExportFolderMemory /
/// PDFExportFolderMemory)。用途ごとにキーを分けたい、という要件はキーを引数に取るだけで
/// 満たせるため、実装は1つにまとめて、用途ごとの違いはstaticなインスタンスとして表す。
///
/// ■ 持つのはパスだけ(2026-12-06、同定の共通化の段 7)
/// 用途の鍵ごとに**パス**(と、フォルダを選ぶパネルを閉じた時点で見ていた場所)だけを持つ。以前は用途ごとにセキュリティスコープ付き
/// ブックマークを持っていた(同じフォルダのブックマークが、別表・許可・書き出し先にばらばらにあった ―― inventory)。
/// - パネルの最初の場所にしか使わない用途(JSON 入出力・形式ごとの最後の書き出し先)は、パスだけで足りる(パネルは別のプロセスで
///   動くので、開始位置に権限は要らない)。
/// - 書き込む先として使う固定の保存先(`fixedExportFolder`)は、覚えるときにフォルダを同定の記録へ登録し(`rememberFolder`)、使うときは
///   記録のブックマークから場所を求める(`lastFolder(records:)`。共通の判定 ―― 動いていれば付いていく、未接続・見つからないは nil で
///   パネルへ落ちる)。
/// - アプリの外・中での移動は、共通の付け替えの知らせで用途の鍵のパスを書き換える(`relocateAll`。以前は表示用のパスが古いままだった)。
struct LastUsedFolderMemory {
    /// 段 7 より前の版がブックマークを書いていた鍵。今は**読むだけ**(移行 ―― `legacyFixedExportFolderBookmarks` / `removeLegacyBookmarks`)。
    /// 派生する鍵(パス・パネルの場所)の元の名前でもある。
    private let defaultsKey: String
    /// 保存先。**テストのための口**で、既定はこれまでどおり`.standard`(AppPreferences.
    /// init(defaults:)・KeyBindingStore.init(defaults:)と同じ作法)。テストは実物のアプリと
    /// 同じコンテナで走るため、利用者の記憶しているフォルダを書き換えてはいけない。
    private let defaults: UserDefaults

    /// 記憶しているフォルダのパスを保存するキー(lastFolderPath()参照)。
    private var pathDefaultsKey: String { defaultsKey + ".path" }
    /// フォルダを選ぶパネルを閉じた時点で見ていた場所のパス(`folderPanelStartDirectory(current:)`)。
    private var panelDirectoryDefaultsKey: String { defaultsKey + ".panelDirectory" }

    init(defaultsKey: String, defaults: UserDefaults = .standard) {
        self.defaultsKey = defaultsKey
        self.defaults = defaults
    }

    /// 記憶している書き込み先のフォルダ(固定の保存先)。同定の記録のブックマークから、共通の判定で場所を求める(段 7)。
    ///
    /// **メインの外で、期限つき**(2026-10-11 の規約監査。保存先が応答しない共有の上でもメインを止めない)。繋がっていない共有へは
    /// 繋ぎに行かない(`.background`)。期限は `resolveLimit`(過ぎたら nil ―― 呼び出し側はパネルへ落とし、その場で選び直せる)。
    /// 動いたフォルダは付いていく、未接続・見つからない・ゴミ箱の中は nil。パネルの最初の場所を決めるだけなら、`panelStartFolder()`。
    func lastFolder(records: FileRecordStore?) async -> URL? {
        guard let path = lastFolderPath() else { return nil }
        let material = StoredBookLocator.material(forRecordedPath: path, records: records)
        let located = try? await FileIO.withDeadline(Self.resolveLimit) {
            await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) }
        }
        if case .found(let url)? = located { return url }
        return nil
    }

    /// `lastFolder(records:)` の期限。
    static let resolveLimit: Duration = .seconds(5)

    /// 記憶しているフォルダがあるか(解決はしない。ボタンの題など、描くたびに読む所のため)。
    var hasRememberedFolder: Bool { lastFolderPath() != nil }

    /// パネル(ファイルを選ぶ・保存する)の最初の場所。**解決しない** ―― 記憶したパスから作るだけ(パネルは別のプロセスで動くので
    /// 開始位置に権限は要らない。`folderPanelStartDirectory(current:)` と同じ考え方)。
    func panelStartFolder() -> URL? {
        lastFolderPath().map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// パネルの最初の場所として覚える(パスだけ。段 7 からブックマークは作らない ―― この用途では使わない)。
    /// - Parameter panelDirectory: フォルダを選ぶパネルなら、閉じた時点で見ていた場所(`NSOpenPanel.directoryURL`)。
    ///   次に開くときの位置になる(`folderPanelStartDirectory(current:)`)。
    func remember(_ folderURL: URL, panelDirectory: URL? = nil) async {
        store(path: MountTable.normalized(folderURL.path), panelDirectory: panelDirectory)
    }

    /// 書き込む先として覚える(固定の保存先)。フォルダを同定の記録へ登録し(`FileRecordStore.prepareFolderSettings` ―― フォルダの
    /// 設定を書く入口と同じ確かめ。リンク・エイリアスそのもの・ゴミ箱の中は覚えない)、実体のパスを持つ。確かめは FileIO の上。
    /// - Returns: 覚えたか(断ったら false。呼ぶ側が知らせる)。
    @discardableResult
    func rememberFolder(_ folderURL: URL, panelDirectory: URL? = nil, records: FileRecordStore?) async -> Bool {
        let prepared = await FileRecordStore.prepareFolderSettings([folderURL], registeringIn: records)
        guard let path = prepared.accepted.first?.path else { return false }
        store(path: path, panelDirectory: panelDirectory)
        return true
    }

    private func store(path: String, panelDirectory: URL?) {
        defaults.set(path, forKey: pathDefaultsKey)
        // 以前の版のブックマークは残さない(同じフォルダの手がかりを二重に持たない)。
        defaults.removeObject(forKey: defaultsKey)
        // 前の選択のときの場所を、新しい選択と組にして残さない。
        if let panelDirectory {
            defaults.set(panelDirectory.path, forKey: panelDirectoryDefaultsKey)
        } else {
            defaults.removeObject(forKey: panelDirectoryDefaultsKey)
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
        let chosenPath = lastFolderPath()
        if let current, chosenPath.map({ Self.samePath($0, current.path) }) != true {
            return current.deletingLastPathComponent()
        }
        if let panelPath = defaults.string(forKey: panelDirectoryDefaultsKey) {
            return URL(fileURLWithPath: panelPath, isDirectory: true)
        }
        return (current ?? panelStartFolder())?.deletingLastPathComponent()
    }

    /// 同じフォルダを指すパスか。**文字列だけで比べる**(2026-09-27 の監査): 以前の `URL(fileURLWithPath:).standardizedFileURL` は
    /// パスを stat する(末尾の / を決める・先頭の /private を外すかを実在で決める)ので、覚えた保存先が応答しない共有の上だと、
    /// 保存先のパネルを出す前にメインが止まりえた。/private は両側で同じように外す(docs/13、standardizedFileURL の件)。
    static func samePath(_ lhs: String, _ rhs: String) -> Bool {
        comparable(lhs) == comparable(rhs)
    }

    private static func comparable(_ path: String) -> String {
        var standardized = MountTable.normalized(path)
        if standardized.hasPrefix("/private/") { standardized.removeFirst("/private".count) }
        return standardized
    }

    /// 記憶しているフォルダのパス(表示とパネルの最初の場所。共通の付け替えの知らせで今の場所に保たれる ―― `relocateAll`)。
    /// **このパスを使ってフォルダへ書き込まない**(サンドボックス下では権限が無い。書き込むときは `lastFolder(records:)`)。
    func lastFolderPath() -> String? {
        defaults.string(forKey: pathDefaultsKey)
    }

    /// 記憶しているフォルダを忘れる(環境設定で「毎回確認」へ戻したときなど)。
    func forget() {
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: pathDefaultsKey)
        defaults.removeObject(forKey: panelDirectoryDefaultsKey)
    }

    /// 「初期設定に戻す」がこの記憶ごと消せるように、使っているキーを公開する
    /// (AppPreferences.keys(for:)参照)。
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

    // MARK: - 固定の保存先(環境設定「レイアウト」)

    /// 環境設定「レイアウト」で「固定の保存先」を選んだときの保存先フォルダ
    /// (ユーザー要望: 以降その形式で書き出すときは毎回このフォルダへ書き出す)。
    ///
    /// 上の3つ(パネルが最後に開いたフォルダ)とは**別のキー**にしてある。あちらは
    /// 「次にパネルを開いたときの初期位置」でしかなく、ユーザーが別のフォルダを選べば
    /// 黙って上書きされる。固定の保存先は明示的に設定したものなので、パネルの操作で
    /// 変わってしまってはいけない。
    static func fixedExportFolder(_ format: BookExportFormat, defaults: UserDefaults = .standard) -> LastUsedFolderMemory {
        LastUsedFolderMemory(defaultsKey: "qooViewer.pref.fixedExportFolderBookmark.\(format.rawValue)", defaults: defaults)
    }
}

// MARK: - 共通の付け替えと移行(段 7)

extension LastUsedFolderMemory {
    /// アプリが使う用途すべて(同じ保存先の上で)。
    static func all(defaults: UserDefaults) -> [LastUsedFolderMemory] {
        var keys = [libraryIO, epubExport, pdfExport, cbzExport].map(\.defaultsKey)
        keys += BookExportFormat.allCases.map { fixedExportFolder($0).defaultsKey }
        return keys.map { LastUsedFolderMemory(defaultsKey: $0, defaults: defaults) }
    }

    /// `relocateAll` が記憶しているパスを書き換えたときに届く(object = 書き換えた保存先の `UserDefaults`)。記憶は `@Published` では
    /// ないので、開いたままの環境設定の書き出し先の行(`BookExportFormatSettingsView`・`LayoutSettingsView` の形式の一覧)がこれで描き直す ―― 以前はフォルダを動かしても、
    /// 画面を描き直すまで古いパスのままだった(記録は付け替わっている。2026-12-07 の実機確認)。
    static let didRelocate = Notification.Name("qooViewer.lastUsedFolderMemoryDidRelocate")

    /// 共通の付け替えの知らせで、用途の鍵のパス(とパネルの場所)を書き換える(AppStores.handleFileSystemChange)。
    static func relocateAll(using change: FileSystemChange, defaults: UserDefaults) {
        guard !change.relocations.isEmpty else { return }
        var changed = false
        for memory in all(defaults: defaults) {
            for key in [memory.pathDefaultsKey, memory.panelDirectoryDefaultsKey] {
                guard let path = defaults.string(forKey: key),
                      let moved = change.relocatedPath(for: path), moved != MountTable.normalized(path) else { continue }
                defaults.set(moved, forKey: key)
                changed = true
            }
        }
        if changed { NotificationCenter.default.post(name: didRelocate, object: defaults) }
    }

    /// 固定の保存先のパス(起動時に同定の記録へ登録する ―― AppStores.folderSettingPaths)。
    static func fixedExportFolderPaths(defaults: UserDefaults) -> [String] {
        BookExportFormat.allCases.compactMap { LastUsedFolderMemory.fixedExportFolder($0, defaults: defaults).lastFolderPath() }
    }

    /// 段 7 より前の版が固定の保存先に持っていたブックマーク(パス → ブックマーク)。起動時の登録が、作り直せないとき(許可の外)に使う。
    static func legacyFixedExportFolderBookmarks(defaults: UserDefaults) -> [String: Data] {
        var result: [String: Data] = [:]
        for format in BookExportFormat.allCases {
            let memory = LastUsedFolderMemory.fixedExportFolder(format, defaults: defaults)
            if let path = memory.lastFolderPath(), let data = defaults.data(forKey: memory.defaultsKey) {
                result[MountTable.normalized(path)] = data
            }
        }
        return result
    }

    /// 段 7 より前の版のブックマークを消す(起動時の登録の後 ―― AppStores.adoptLegacyAppBookmarks)。
    static func removeLegacyBookmarks(defaults: UserDefaults) {
        for memory in all(defaults: defaults) { defaults.removeObject(forKey: memory.defaultsKey) }
    }
}
