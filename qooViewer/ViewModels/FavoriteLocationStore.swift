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
    static let defaultsKey = "qooViewer.fileBrowser.favoriteLocations"

    @Published private(set) var items: [SavedFolder]

    /// 保存先。テストは専用の suite を渡す(AppPreferences.defaultsと同じ理由)。
    private let defaults: SavedSettings

    init(defaults: SavedSettings = .app) {
        self.defaults = defaults
        items = defaults.decoded([SavedFolder].self, forKey: Self.defaultsKey, keepsUnreadable: true) ?? []
    }

    /// 登録する。同じパスが既にあれば何もしない。
    /// - Returns: 登録された(または既にあった)項目。
    @discardableResult
    func add(_ folder: URL) -> SavedFolder {
        // 変わらないのに知らせない(`items` を直に書き換えると、変わらなくても `@Published` が知らせる)。
        var updated = items
        let item = updated.add(folder.path(percentEncoded: false))
        if updated != items { items = updated; save() }
        return item
    }

    /// バックアップ(保存データの JSON)から取り込む(2026-09-23)。パスだけを受け取り、**繋がっているローカルのボリュームで
    /// フォルダが無いものだけ**落とす(`BackupFolderPaths.shouldImport`。繋がっていないボリュームの上のものは確かめずに登録する ――
    /// 2026-09-23 の 3 回目の監査の中 5)。`replacingExisting` なら手元の一覧を捨ててから。
    /// - Returns: 登録した数。
    @discardableResult
    func importBackup(paths: [String], replacingExisting: Bool, importable: Set<String>) -> Int {
        var updated = items
        let added = updated.importBackup(paths: paths, replacing: replacingExisting, importable: importable)
        if updated != items { items = updated; save() }
        return added
    }

    /// id の文字列(環境設定 `fileBrowserStartupFavoriteID`)の項目。
    func item(idString: String) -> SavedFolder? {
        items.first { $0.id.uuidString == idString }
    }

    /// 取り込みの後で、環境設定「起動時のフォルダ: よく使う項目」の相手を合わせ直す(ST-12)。設定の id が今の一覧のどれでもなく、
    /// 書き出した側で選んでいた項目のパス(`ExportedFileBrowser.startupFavoritePath`)が一覧にあれば、その項目の id を入れる。
    /// これより前の JSON(パスを持たない)では何もしない(推測で別の項目を選ばない)。
    func reconcileStartupFavorite(preferences: AppPreferences, exportedPath: String?) {
        guard item(idString: preferences.fileBrowserStartupFavoriteID) == nil, let exportedPath,
              let match = items.folder(at: exportedPath) else { return }
        preferences.fileBrowserStartupFavoriteID = match.id.uuidString
    }

    /// そのフォルダが登録済みか(`add`と同じ規則でパスをそろえて比べる)。
    func contains(_ folder: URL) -> Bool {
        items.folder(at: folder.path(percentEncoded: false)) != nil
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

    /// 名前が変わった・移ったフォルダ(とその配下)の登録を、新しいパスへ付け替える(2026-09-19 の監査の M4。
    /// `FileSystemChange` の型コメント)。以前は行が古い名前のまま残り、押すと祖先へ退避した。移った先がすでに登録済みなら、
    /// 重なったほうを外す。ゴミ箱へ送ったフォルダの登録は残す(取り消しで戻る。行を押せば今までどおり祖先へ退避する)。
    /// - Returns: 付け替えたか。
    @discardableResult
    func relocate(using change: FileSystemChange) -> Bool {
        guard let relocated = items.relocated(using: change) else { return false }
        items = relocated
        save()
        return true
    }

    func item(withID id: UUID) -> SavedFolder? {
        items.first { $0.id == id }
    }

    private func save() {
        defaults.encode(items, forKey: Self.defaultsKey)
    }
}
