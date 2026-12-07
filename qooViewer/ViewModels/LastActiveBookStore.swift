import Foundation

/// 「起動時に前回開いていた本を自動的に開く」設定のために、直前にアクティブだった
/// ウインドウ/タブが表示していた本のURLを記録しておく仕組み。
///
/// すべてのウインドウ・タブを復元するわけではなく、終了時にアクティブだった1つの本だけを
/// 対象にする。そのため、キーウインドウになった/本を切り替えた、といったタイミングの
/// たびに記録を更新しておき、「最後にアクティブだった状態」が常にここに反映されるようにする
/// (ContentView.swiftのobserveWindowBecameKey/onChange(of: appState.currentBook)参照)。
/// アプリの終了時に何か特別な処理をする必要はない(終了時点で最後に記録された内容が
/// そのまま使われる)。
///
/// ■ 持つのはパスだけ(2026-12-06、同定の共通化の段 7)
/// 以前はセキュリティスコープ付きブックマークを UserDefaults に持っていた。今は本のパスだけを持ち、開く手がかり(ブックマーク)は
/// 同定の記録のもの(本は開いたときに記録へ登録される)。起動時は `StoredBookLocator` が共通の判定で開ける場所を求める(動いていれば
/// 付いていく、ゴミ箱の中・見つからない・未接続なら開かない ―― 今までと同じ答え)。記録はメインで UserDefaults へ書くだけになった
/// (ブックマーク作り・同じ本かの確かめを消した)。
///
/// 3つの関数が受け取る`defaults`は**テストのための口**で、既定はこれまでどおり`.standard`
/// (LastUsedFolderMemory.init(defaults:)と同じ作法)。テストは実物のアプリと同じコンテナで
/// 走るため、利用者の「前回開いていた本」を書き換えてはいけない。
enum LastActiveBookStore {
    private nonisolated static let defaultsKey = "qooViewer.lastActiveBookPath"
    /// 段 7 より前の版が書いていたブックマークの鍵(**読むだけ**。新しい記録・消去のときに消す。それまでの起動では、これを解いて開く)。
    private nonisolated static let legacyBookmarkKey = "qooViewer.lastActiveBookBookmark"

    /// アクティブなウインドウ/タブが表示している本が変わったとき、またはそのウインドウが
    /// キーウインドウになったときに呼ぶ。パスを書くだけ(ファイルには触らない)。
    static func record(url: URL, defaults: UserDefaults = .standard) {
        let path = MountTable.normalized(url.path)
        if defaults.string(forKey: defaultsKey) != path { defaults.set(path, forKey: defaultsKey) }
        defaults.removeObject(forKey: legacyBookmarkKey)
    }

    /// アクティブなウインドウ/タブが「何も本を開いていない状態(ウェルカム画面)」になった
    /// ときに呼ぶ。記録をクリアすることで、次回起動時に誤って本を復元してしまわないようにする
    /// (終了時にウェルカム画面を見ていたなら、次回もウェルカム画面から始まるのが正しい)。
    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: legacyBookmarkKey)
    }

    /// 共通の付け替えの知らせで、記録しているパスを書き換える(AppStores.handleFileSystemChange。LastUsedFolderMemory.relocateAll と
    /// 同じ形)。以前のブックマークは移動を追ったが、パスだけになってから付け替えが無く、Finder で名前を変えた本は、起動時の判定が先に
    /// 記録を付け替えると開き直されなかった(2026-12-07、PR #5 のレビュー)。
    static func relocate(using change: FileSystemChange, defaults: UserDefaults = .standard) {
        guard !change.relocations.isEmpty, let path = defaults.string(forKey: defaultsKey),
              let moved = change.relocatedPath(for: path).map(MountTable.normalized), moved != path else { return }
        defaults.set(moved, forKey: defaultsKey)
    }

    /// 起動時に開き直す候補。起動時の確かめは、これをメインで先に読んでから解決だけをメインの外で行う ―― 確かめている間に
    /// ウインドウがキーになると、本を開いていない状態として記録が消される(`clear`)ため。
    enum Recorded: Sendable, Equatable {
        case path(String)
        /// 段 7 より前の版の記録(ブックマーク)。
        case legacyBookmark(Data)
    }

    static func recorded(defaults: UserDefaults = .standard) -> Recorded? {
        if let path = defaults.string(forKey: defaultsKey) { return .path(path) }
        if let data = defaults.data(forKey: legacyBookmarkKey) { return .legacyBookmark(data) }
        return nil
    }

    /// 段 7 より前の記録(ブックマーク)を解く。繋がっていない共有へは繋ぎに行かない。ゴミ箱の中・無い物は nil。
    /// **ブロッキングする**ので FileIO の上で。
    nonisolated static func resolve(bookmarkData data: Data) -> URL? {
        guard let url = BookmarkResolution.resolve(data), !FileIdentityChecks.isInTrash(url) else { return nil }
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer { if didStartAccessing { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}
