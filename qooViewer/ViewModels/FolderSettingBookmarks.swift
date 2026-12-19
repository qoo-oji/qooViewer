import Foundation

/// パスだけで覚えているフォルダの設定(メタデータの除外フォルダ・スマートライブラリの対象フォルダ・コレクションの自動登録フォルダ)を、
/// アプリの外(Finder など)での名前の変更・移動に付いていかせるための控え(2026-09-22、利用者の指示)。アプリで 1 つ(AppStores)。
///
/// 設定そのものの保存形式(qooMeta の settings.json・UserDefaults・SwiftData)は変えず、**パス → ブックマーク**の控えを別に持つ。
/// ブックマークは移動・改名を追うので、解決した先が記録したパスと違えば、その組(古い → 新しい)を返す。受け手(AppStores)は、
/// アプリの中での移動と同じ付け替え(各ストアの `relocate(using:)`)に通す。
///
/// - 控えを作るのは、設定を足した直後とアプリから離れるとき(`sync`)。ファイル選択のパネルで選んだ場所は、その起動の間は読めるので、
///   その間にブックマークを作れる。読めない場所(以前の版で足した、権限の無いフォルダ)は作れず、今までどおりパスだけになる。
/// - 解決は画面の外で、繋がっていないボリュームとネットワークのボリュームのものはしない(秒単位で止まる。VolumeTable だけで判定)。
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
        let missing = wanted.filter { known[$0]?.bookmarkData == nil }
        // ブックマークの作成・解決はボリュームに触るので FileSystem の上で(2026-10-06 の応答性の点検 R7。以前は `Task.detached`)。
        let created = await FileSystem.run(urgency: .soon) { (access: borrowing FileAccess) -> [String: Data] in
            let mounts = FileSystem.volumes()
            var created: [String: Data] = [:]
            for path in missing where Self.isReachable(path, mounts: mounts) {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                // 記録の共通の手順で作る(`BookRowAnchors.probe`)。
                if let data = BookRowAnchors.probe(url, access: access).bookmarkData { created[path] = data }
            }
            return created
        }
        // 待っている間に付け替わった設定(`relocate`。アプリへ戻った直後の追従など)には、古いパスで作ったブックマークを付けない
        // (付け替えた記録が手がかりを持って移っている)。札は今の設定のパスへ付ける。
        let current = paths()
        var entries: [String: BookRowAnchors?] = Dictionary(uniqueKeysWithValues: current.map { ($0, nil) })
        for (path, data) in created where current.contains(path) { entries[path] = BookRowAnchors(bookmarkData: data) }
        records.register(entries, owner: .folderSetting, recording: .kept)
    }

    /// 控えのうち、アプリの外で動いたもの(古いパス → 新しいパス)。
    func movedFolders() async -> [FileSystemChange.Relocation] {
        let snapshot = records.anchorsNow(for: Array(paths())).compactMapValues(\.bookmarkData)
        return await FileSystem.run(urgency: .soon) { access in
            let volumes = ItemStatus.Volumes.current()
            return snapshot.keys.sorted().compactMap { path -> FileSystemChange.Relocation? in
                guard Self.isReachable(path, mounts: volumes.mounts), let data = snapshot[path] else { return nil }
                // 場所の割り出しは窓口 C(`ItemStatus.judge`)。ゴミ箱の中へ移ったものは「動いた」にしない。
                guard case .present(let url) = ItemStatus.judge(.init(recordedPath: nil, bookmark: data), volumes: volumes, access: access),
                      PlaceKey(url) != PlaceKey(path: path)
                else { return nil }
                return .init(from: URL(fileURLWithPath: path, isDirectory: true),
                             to: URL(fileURLWithPath: PlaceKey.trimmingTrailingSlashes(url.path), isDirectory: true))
            }
        }
    }

    /// 付け替えたパスへ控えの鍵を移す(アプリの中での移動・アプリの外での移動の両方)。ブックマークは同じもの(移動を追う)。
    /// **設定を付け替える前に呼ぶ**(今の設定 ―― 古いパス ―― から引く)。
    func relocate(using change: FileSystemChange) {
        guard !change.relocations.isEmpty else { return }
        var moves: [String: String] = [:]
        for path in paths() {
            if let moved = change.relocatedPath(for: path).map(PlaceKey.trimmingTrailingSlashes), moved != path { moves[path] = moved }
        }
        guard !moves.isEmpty else { return }
        records.rekey(moves)
    }

    nonisolated private static func isReachable(_ path: String, mounts: VolumeTable) -> Bool {
        let url = FileSystem.fileURL(path: path, isFolder: true)  // 設定はフォルダ(ボリュームを見るだけ)
        return !mounts.isOnDisconnectedVolume(url) && !mounts.traits(of: url).mayStall
    }
}
