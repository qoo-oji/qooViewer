import Foundation

/// パスだけで覚えているフォルダの設定(シークレットフォルダ・スマートライブラリの対象フォルダ・よく使う項目・コレクションの自動登録フォルダ)を、
/// アプリの外(Finder など)での名前の変更・移動に付いていかせるための控え(2026-09-22、利用者の指示)。アプリで 1 つ(AppStores)。
///
/// 設定そのものの保存形式(qooMeta の settings.json・UserDefaults・SwiftData)は変えず、**パス → ブックマーク**の控えを別に持つ。
/// ブックマークは移動・改名を追うので、解決した先が記録したパスと違えば、その組(古い → 新しい)を返す。受け手(AppStores)は、
/// アプリの中での移動と同じ付け替え(各ストアの `relocate(using:)`)に通す。
///
/// - 控えを作るのは、設定を足した直後とアプリから離れるとき(`sync`)。ファイル選択のパネルで選んだ場所は、その起動の間は読めるので、
///   その間にブックマークを作れる。読めない場所(以前の版で足した、権限の無いフォルダ)は作れず、今までどおりパスだけになる。
/// - 解決は画面の外で、繋がっていないボリュームのものはしない(VolumeTable だけで判定)。
///   ゴミ箱の中へ移ったものは「動いた」にしない(ItemStatus.isInTrash)。
///
/// ■ 置き場所(2026-12-13、窓口 C の C-1)
/// ブックマークは項目ごとの記録(`ItemRecords`、札 `.folderSetting`)に置く。以前は UserDefaults(`defaultsKey`)にパス → ブックマークの
/// 辞書を持っていた ―― 同じフォルダが本でもあれば、手がかりが 2 か所に割れていた。辞書は最初の起動で記録へ移して消す。どのパスが
/// フォルダの設定かは設定そのもの(`paths`。AppStores.folderSettingPaths)が答え、この型は鍵の一覧を持たない。使われなくなった記録の
/// 片付けは、ほかの札と同じく起動時の 1 か所(`AppStores.prepareItemRecords` の `keep`)だけ。
@MainActor
final class FolderSettingBookmarks {
    /// 以前の置き場所(移行の元だけ)。
    static let defaultsKey = "qooViewer.folderSettingBookmarks"

    private let records: ItemRecords
    /// いまのフォルダの設定のパス。
    private let paths: @MainActor () -> Set<String>
    /// 付け替えたので、控えを作り直すパス → 今のブックマークを作ったときのパス。ブックマークはまず作ったときのパスで解けるので、古いままだと、元の場所に同じ名前のフォルダが
    /// 作られたときにそちらを指し、付け替えた設定が元の場所へ戻る(2026-12-27)。作り直すまでは、作ったときのパスを
    /// 指しても「動いた」にしない。
    private var relocated: [String: String] = [:]

    init(records: ItemRecords, defaults: SavedSettings, paths: @escaping @MainActor () -> Set<String>) {
        self.records = records
        self.paths = paths
        if let legacy = (defaults.value(forKey: Self.defaultsKey) as [String: Data]?) {
            // 記録がもうブックマークを持つ鍵(同じフォルダが本でもあり、開いたときに作ったもの)には書かない(札だけ付ける ―― ほかの移行と
            // 同じ決まり。2026-12-13 のレビューの L4)。
            let known = records.anchorsNow(for: Array(legacy.keys))
            var entries: [String: BookRowAnchors?] = [:]
            for (path, data) in legacy {
                let anchors: BookRowAnchors? = known[path]?.bookmarkData == nil ? BookRowAnchors(bookmarkData: data) : nil
                entries[path] = .some(anchors)
            }
            records.register(entries, owner: .folderSetting, recording: .kept)
            defaults.remove(forKey: Self.defaultsKey)
        }
    }

    /// そのフォルダの設定のブックマーク(同期フォルダの判定 ―― CollectionStore.syncFolderStatus ―― が使う)。
    func bookmark(for path: String) -> Data? {
        records.anchorsNow(for: [path])[path]?.bookmarkData
    }

    /// 控えを今の設定に合わせる: 控えの無いパスのブックマークを作る(作れなければそのまま)。
    func sync() async {
        let wanted = paths()
        let known = records.anchorsNow(for: Array(wanted))
        let missing = wanted.filter { known[$0]?.bookmarkData == nil || relocated[$0] != nil }
        // ブックマークの作成・解決はボリュームに触るので FileSystem の上で(2026-10-06 の応答性の点検 R7。以前は `Task.detached`)。
        let mounts = FileSystem.volumes()
        let reachable = Array(missing).filter { Self.isReachable($0, mounts: mounts) }
        let created = zip(reachable, await FileSystem.each(reachable, at: { $0 }, urgency: .soon) { path, access in
            // 記録の共通の手順で作る(`BookRowAnchors.probe`)。
            BookRowAnchors.probe(URL(fileURLWithPath: path, isDirectory: true), access: access).bookmarkData
        })
        // 待っている間に付け替わった設定(`relocate`。アプリへ戻った直後の追従など)には、古いパスで作ったブックマークを付けない
        // (付け替えた記録が手がかりを持って移っている)。札は今の設定のパスへ付ける。
        let current = paths()
        var entries: [String: BookRowAnchors?] = Dictionary(uniqueKeysWithValues: current.map { ($0, nil) })
        for (path, data) in created where current.contains(path) {
            guard let data = data ?? nil else { continue }
            entries[path] = BookRowAnchors(bookmarkData: data)
            relocated[path] = nil
        }
        records.register(entries, owner: .folderSetting, recording: .kept)
    }

    /// 控えのうち、アプリの外で動いたもの(古いパス → 新しいパス)。
    func movedFolders() async -> [FileSystemChange.Relocation] {
        let snapshot = records.anchorsNow(for: Array(paths())).compactMapValues(\.bookmarkData)
        let madeAt = relocated
        let volumes = ItemStatus.Volumes.current()
        let folders = snapshot.keys.sorted().filter { Self.isReachable($0, mounts: volumes.mounts) }
        return await FileSystem.each(folders, at: { $0 }, urgency: .soon) { path, access -> FileSystemChange.Relocation? in
            // 場所の割り出しは窓口 C(`ItemStatus.judge`)。ゴミ箱の中へ移ったものは「動いた」にしない。
            guard case .present(let url) = ItemStatus.judge(.init(recordedPath: nil, bookmark: snapshot[path]), volumes: volumes, access: access),
                  PlaceKey(url) != PlaceKey(path: path), madeAt[path].map({ PlaceKey(path: $0) != PlaceKey(url) }) ?? true,
                  // ブックマークはリンクを解いた場所を答える。登録したパスが今も同じ場所に着くなら、記号リンクを通っているだけで動いていない。
                  // 綴りは直さない(`ItemFacts.realPath` は直すので、大文字小文字だけの名前の変更を見落とす)。共有の上には触らない。
                  PlaceKey(url) != PlaceKey(ItemFacts.resolvingLinks(URL(filePath: path, directoryHint: .isDirectory), access: access) {
                      !NetworkVolumeReading.isOnNetworkVolume($0, mounts: volumes.mounts)
                  }.reached)
            else { return nil }
            return .init(from: URL(fileURLWithPath: path, isDirectory: true),
                         to: URL(fileURLWithPath: PlaceKey.trimmingTrailingSlashes(url.path), isDirectory: true))
        }.compactMap { $0 ?? nil }
    }

    /// 付け替えたパスの控えに印を付け、作り直しを頼む(アプリの中での移動・アプリの外での移動の両方)。記録は呼ぶ側が付け替える
    /// (`AppStores.relocateSettings` ―― ほかの札の記録と 1 度に。`ItemRecords.rekey`)。ブックマークはすぐ後の `sync` で作り直す。
    /// **設定を付け替える前に呼ぶ**(今の設定 ―― 古いパス ―― から引く)。
    func relocate(using change: FileSystemChange) {
        guard !change.relocations.isEmpty else { return }
        var moves: [String: String] = [:]
        lazy var relocator = change.relocator()
        for path in paths() {
            if let moved = relocator.relocatedPath(for: path).map(PlaceKey.trimmingTrailingSlashes), moved != path { moves[path] = moved }
        }
        guard !moves.isEmpty else { return }
        let madeAt = relocated
        for (path, moved) in moves { relocated[moved] = madeAt[path] ?? path }
        Task { await sync() }  // 呼んだ側が設定を付け替え終えてから走る
    }

    nonisolated private static func isReachable(_ path: String, mounts: VolumeTable) -> Bool {
        !mounts.isOnDisconnectedVolume(FileSystem.fileURL(path: path, isFolder: true))  // 設定はフォルダ(ボリュームを見るだけ)
    }
}
