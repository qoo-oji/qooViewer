import Foundation
import SwiftData

/// 保存データのコレクション(書き出しと読み込み)。
extension LibraryImportExportService {
    /// JSONの中のコレクションの位置(何番目のライブラリの何番目のコレクションか)。
    struct CollectionPosition: Hashable {
        let library: Int
        let collection: Int
    }

    /// 手がかりから、コレクションへ登録する材料を作る。見つからない本は `.some(nil)`、応答しない場所の本は nil。
    ///
    /// **`FileSystem` の上で走る**(applyのコメント参照)。以前は `@concurrent` で協調スレッドプールの上を走り、応答しない共有の
    /// 本があるとプールのスレッドを塞いだ(同じ形の `CollectionStore.makePendingItems` は先に FileSystem へ移してあった。2026-10-11 の
    /// 規約監査で揃えた)。
    ///
    /// **ブックマークを解決したURLは、アクセスを開始してから触る**(監査で指摘 2026-09-13)。
    /// 以前は開始しないまま存在確認とブックマークの生成をしていたので、許可済みフォルダの外に
    /// ある本は、実在して有効なブックマークもあるのに「見つからない」として飛ばされえた。
    /// 見つからなかったブックマークは次の候補へ進む(以前は最初の1件目が解決できた
    /// 時点で打ち切り、それが消えた場所を指していても次を試さなかった)。
    static func makePendingItems(
        for hints: [BookLocatorHints]
    ) async -> [CollectionStore.PendingItem??] {
        let follower = BookIDFollower()
        let volumes = ItemStatus.Volumes.current()
        let made = await FileSystem.each(hints, at: \.bookID) { hint, access in
            var item: CollectionStore.PendingItem?
            firstLocated(hint, volumes: volumes, access: access) { url, access in
                item = CollectionStore.makePendingItem(for: url, access: access)
                return item != nil
            }
            return item
        }
        // 待つ間に移った本は、移った先で作り直す。
        let paths = zip(hints, made).map { ($1 ?? nil)?.url.path ?? $0.bookID }
        let current = paths.map { follower.current(of: $0) }
        guard current == paths else {
            return await makePendingItems(for: zip(hints, current).map { BookLocatorHints(bookID: $1, bookmarks: $0.bookmarks) })
        }
        return made
    }

    /// JSONに書かれていた自動登録フォルダを設定する(ExportedCollection.autoFolderPath参照)。
    /// 登録してよいかは、ほかのパスだけのフォルダの設定と同じ `BackupFolderPaths.shouldImport` で決める(apply の (2) で
    /// 決め、入れるものだけを実体のパスにして `autoFolders` に入れてある): 繋がっているローカルの
    /// ボリュームでフォルダが無いものだけを落とし、繋がっていないボリューム・ネットワークのボリュームの上は確かめずに登録する。
    /// 以前は `fileExists` をメインでコレクションごとに呼んでいて、応答しない共有では 1 つあたり 30 秒〜無期限止まった
    /// (2026-10-25 のハング・クラッシュの監査 #10)。
    static func applyAutoFolder(
        _ exported: ExportedCollection, to collection: CollectionRow,
        stores: Stores, autoFolders: [String: CollectionStore.AutoFolder], allowsSync: Bool
    ) {
        // 入れるフォルダだけが、実体のパスにして `autoFolders` に入っている(apply の (2))。
        guard let path = exported.autoFolderPath, let folder = autoFolders[path] else { return }
        stores.collections.setAutoFolder(folder, for: collection)
        // 同期するかも、**新しく作ったコレクションに**フォルダを入れたときだけ一緒に入れる(BookCollection.autoFolderSyncs。
        // 書かれていなければ足すだけ)。繋がっているローカルのボリュームに無いフォルダは、上の shouldImport が落としている。
        if allowsSync, exported.autoFolderSyncs == true { stores.collections.setAutoFolderSyncs(true, for: collection) }
    }
}
