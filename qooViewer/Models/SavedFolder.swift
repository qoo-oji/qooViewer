import Foundation

/// パスだけで覚えるフォルダ 1 つ(よく使う項目・スマートライブラリの対象フォルダ。JSON の形は `id` と `path`)。
///
/// 足す・調べる・読み込む・付け替える手順は、この並び(`[SavedFolder]`)の口だけにある。シークレットフォルダもパスの並びを
/// この形にして同じ口を通す(2026-12-27。以前は 3 つのストアが同じ手順を別々に持ち、読み込みの比べ方だけが違っていた)。
/// **同じ場所かは `PlaceKey` で決め、置く綴りは `PlaceKey.spelling`**。
nonisolated struct SavedFolder: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// 末尾の`/`を持たないパス。
    let path: String

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

nonisolated extension [SavedFolder] {
    func folder(at path: String) -> SavedFolder? {
        let key = PlaceKey(path: path)
        return first { PlaceKey(path: $0.path) == key }
    }

    /// 足す。同じ場所が既にあれば、それを返すだけ。
    @discardableResult
    mutating func add(_ path: String) -> SavedFolder {
        if let existing = folder(at: path) { return existing }
        let folder = SavedFolder(path: PlaceKey.spelling(of: path))
        append(folder)
        return folder
    }

    /// 保存データの JSON のパスを取り込む。`replacing` なら手元の一覧を捨ててから。
    /// **上書きでも、手元にあった同じ場所の項目はそのまま使う**(2026-10-04 の監査 ST-12)。以前は毎回 id を振り直したので、
    /// 環境設定「起動時のフォルダ: よく使う項目」(項目の id を持つ)が、同じ Mac で上書きしただけでも外れた。
    /// - Parameter importable: 取り込んでよいパス(`PlaceKey.spelling` の形で `BackupFolderPaths.importable` が先に確かめたもの)。
    ///   nil なら確かめずに全部入れる。
    /// - Returns: 登録した数。
    mutating func importBackup(paths: [String], replacing: Bool, importable: Set<String>?) -> Int {
        let previous = self
        if replacing { removeAll() }
        let before = count
        for path in paths.map({ PlaceKey.spelling(of: $0) })
        where !path.isEmpty && importable?.contains(path) ?? true && folder(at: path) == nil {
            append(previous.folder(at: path) ?? SavedFolder(path: path))
        }
        return count - before
    }

    /// 動いたフォルダ(とその配下)を新しいパスへ付け替えた一覧。移った先がすでに一覧にあれば、重なったほうを外す(先にあるものを残す)。
    /// 1 つも動いていなければ nil。
    func relocated(using change: FileSystemChange) -> [SavedFolder]? {
        guard !change.relocations.isEmpty else { return nil }
        var seen = Set<PlaceKey>()
        var changed = false
        let relocated = compactMap { folder -> SavedFolder? in
            let new = change.relocatedPath(for: folder.path).map(PlaceKey.trimmingTrailingSlashes) ?? folder.path
            if new != folder.path { changed = true }
            guard seen.insert(PlaceKey(path: new)).inserted else { return nil }
            return SavedFolder(id: folder.id, path: new)
        }
        return changed ? relocated : nil
    }
}
