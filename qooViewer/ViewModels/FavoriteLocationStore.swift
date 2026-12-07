import Combine
import Foundation

/// ファイルブラウザの左の「よく使う項目」(改善要望7 段階3、2026-09-13)。アプリ全体で1つ
/// (AppStores)。
///
/// ■ 持つのはパスだけ
/// フォルダを読む権限は`FolderAccessStore`に一本化してある(「＋」は`NSOpenPanel` →
/// `FolderAccessStore.add` → ここへ登録、の順)。コレクションの自動登録フォルダと同じ判断で、
/// 同じフォルダの権限を2箇所が別々に開け閉めしないため(検討メモ §3.4)。アクセス権を後から
/// 取り消されても、行は残って「アクセスを許可…」の案内に落ちるだけ。
///
/// ■ シークレットウインドウでは登録させない
/// 保存を伴うため(決定事項 Q8)。登録を塞ぐのは画面の側(「＋」を淡色にする)。
///
/// `AppStores.allObjectWillChangePublishers`には**足さない** ―― メニューバーに現れないため
/// (CollectionStoreと同じ理由)。
@MainActor
final class FavoriteLocationStore: ObservableObject {
    struct Item: Codable, Identifiable, Hashable, Sendable {
        let id: UUID
        /// 末尾の`/`を持たないパス。
        let path: String

        var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    }

    static let defaultsKey = "qooViewer.fileBrowser.favoriteLocations"

    @Published private(set) var items: [Item]

    /// 保存先。テストは専用の suite を渡す(AppPreferences.defaultsと同じ理由)。
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Item].self, from: data) {
            items = decoded
        } else {
            items = []
        }
    }

    /// 設定を書く入口の確かめと登録に使う記録の表(AppStores がつなぐ)。
    weak var fileRecords: FileRecordStore?

    /// 画面の入口(段 5): 確かめて実体のパスで足す。リンク・エイリアス・ゴミ箱の中は足さずに返す。
    /// - Returns: 足した(または既にあった)項目と、断ったもの。
    func addFolders(_ urls: [URL]) async -> (items: [Item], refused: [FileRegistration.Refusal]) {
        let prepared = await FileRecordStore.prepareFolderSettings(urls, registeringIn: fileRecords)
        return (prepared.accepted.map { add(path: $0.path) }, prepared.refused)
    }

    @discardableResult
    func add(path: String) -> Item {
        let path = MountTable.normalized(path)
        if let existing = items.first(where: { $0.path == path }) { return existing }
        let item = Item(id: UUID(), path: path)
        items.append(item)
        save()
        return item
    }

    /// 登録する。同じパスが既にあれば何もしない(渡された URL のパスのまま ―― テストと確かめ済みでない経路)。
    /// - Returns: 登録された(または既にあった)項目。
    @discardableResult
    func add(_ folder: URL) -> Item {
        let path = Self.path(for: folder)
        if let existing = items.first(where: { $0.path == path }) { return existing }
        let item = Item(id: UUID(), path: path)
        items.append(item)
        save()
        return item
    }

    /// バックアップ(保存データの JSON)から取り込む(2026-09-23)。パスだけを受け取り、**繋がっているローカルのボリュームで
    /// フォルダが無いものだけ**落とす(`BackupFolderPaths.shouldImport`。繋がっていないボリュームの上のものは確かめずに登録する ――
    /// 2026-09-23 の 3 回目の監査の中 5)。`replacingExisting` なら手元の一覧を捨ててから。
    /// - Returns: 登録した数。
    ///
    /// **上書きでも、手元にあった同じパスの項目は id をそのまま使う**(2026-10-04 の監査 ST-12)。以前は毎回 id を振り直したので、
    /// 環境設定「起動時のフォルダ: よく使う項目」(項目の id を持つ)が、同じ Mac で上書きしただけでも外れた。
    @discardableResult
    func importBackup(paths: [String], replacingExisting: Bool, importable: Set<String>? = nil) -> Int {
        let previousIDs = Dictionary(items.map { ($0.path, $0.id) }, uniquingKeysWith: { first, _ in first })
        if replacingExisting { items = [] }
        var added = 0
        var addedPaths: [String] = []
        let mounts = importable == nil ? MountTable.current() : nil
        for path in paths {
            let normalized = Self.path(for: URL(fileURLWithPath: path, isDirectory: true))
            // 読み込みは FileIO の上で決めた答え(`importable`)を渡す(段 5。以前はメインで `fileExists`)。
            guard !items.contains(where: { $0.path == normalized }),
                  importable?.contains(MountTable.normalized(path))
                    ?? BackupFolderPaths.shouldImport(normalized, mounts: mounts ?? .current())
            else { continue }
            items.append(Item(id: previousIDs[normalized] ?? UUID(), path: normalized))
            addedPaths.append(normalized)
            added += 1
        }
        // 取り込んだフォルダも同定の記録に登録する(段 5)。
        if let fileRecords, !addedPaths.isEmpty {
            Task { @MainActor in await fileRecords.registerFolderSettings(addedPaths) }
        }
        save()
        return added
    }

    /// id の文字列(環境設定 `fileBrowserStartupFavoriteID`)の項目。
    func item(idString: String) -> Item? {
        items.first { $0.id.uuidString == idString }
    }

    /// 取り込みの後で、環境設定「起動時のフォルダ: よく使う項目」の相手を合わせ直す(ST-12)。設定の id が今の一覧のどれでもなく、
    /// 書き出した側で選んでいた項目のパス(`ExportedFileBrowser.startupFavoritePath`)が一覧にあれば、その項目の id を入れる。
    /// これより前の JSON(パスを持たない)では何もしない(推測で別の項目を選ばない)。
    func reconcileStartupFavorite(preferences: AppPreferences, exportedPath: String?) {
        guard item(idString: preferences.fileBrowserStartupFavoriteID) == nil, let exportedPath else { return }
        let path = Self.path(for: URL(fileURLWithPath: exportedPath, isDirectory: true))
        guard let match = items.first(where: { $0.path == path }) else { return }
        preferences.fileBrowserStartupFavoriteID = match.id.uuidString
    }

    /// そのフォルダが登録済みか。登録の入口(`addFolders` → `add(path:)`)は実体のパスで足すが、ファイルブラウザからはリンクのよく使う
    /// 項目の下の綴りや `/private` の有無の違う綴りで届くので、**両側を綴りの対応表で比べる形にしてから**比べる
    /// (`PathSpellings.comparable`。ファイルには触らない)。以前は渡された綴りと `standardizedFileURL` だけで比べ、登録済みのフォルダを
    /// リンク越しに見ると「よく使う項目に追加」が押せたまま、押しても何も起きなかった(2026-12-07、PR #5 のレビュー)。大小文字の違う綴りは
    /// 対応表の範囲外(PathSpellings の型コメント)。
    func contains(_ folder: URL) -> Bool {
        let spellings = PathSpellings.appWide
        let target = spellings.comparable(folder.path)
        let standardized = spellings.comparable(Self.path(for: folder))
        return items.contains { item in
            let key = spellings.comparable(item.path)
            return key == target || key == standardized
        }
    }

    private static func path(for folder: URL) -> String {
        MountTable.normalized(folder.standardizedFileURL.path)
    }

    func remove(id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        save()
    }

    /// 並べ替える(ツリーのドラッグ。2026-09-14、ユーザー要望)。`destination` は**動かす前の**並びでの挿入位置
    /// (`NSOutlineView` の行の間のドロップの子の添字そのまま。0 = 先頭、`items.count` = 末尾)。
    /// - Returns: 並びが変わったか。
    @discardableResult
    func move(id: UUID, to destination: Int) -> Bool {
        guard let source = items.firstIndex(where: { $0.id == id }) else { return false }
        let clamped = min(max(destination, 0), items.count)
        // 自分の直前・直後への挿入は動かない。
        guard clamped != source, clamped != source + 1 else { return false }
        var reordered = items
        let item = reordered.remove(at: source)
        reordered.insert(item, at: clamped > source ? clamped - 1 : clamped)
        items = reordered
        save()
        return true
    }

    /// アプリ自身が名前を変えた・移したフォルダ(とその配下)の登録を、新しいパスへ付け替える(2026-09-19 の監査の M4。
    /// `FileSystemChange` の型コメント)。以前は行が古い名前のまま残り、押すと祖先へ退避した。移った先がすでに登録済みなら、
    /// 重なったほうを外す。ゴミ箱へ送ったフォルダの登録は残す(取り消しで戻る。行を押せば今までどおり祖先へ退避する)。
    /// - Returns: 付け替えたか。
    @discardableResult
    func relocate(using change: FileSystemChange) -> Bool {
        guard !change.relocations.isEmpty else { return false }
        var relocated: [Item] = []
        var seen = Set<String>()
        var changed = false
        for item in items {
            let path = change.relocatedPath(for: item.path).map(MountTable.normalized) ?? item.path
            if path != item.path { changed = true }
            guard seen.insert(path).inserted else { continue }
            relocated.append(path == item.path ? item : Item(id: item.id, path: path))
        }
        guard changed else { return false }
        items = relocated
        save()
        return true
    }

    func item(withID id: UUID) -> Item? {
        items.first { $0.id == id }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
