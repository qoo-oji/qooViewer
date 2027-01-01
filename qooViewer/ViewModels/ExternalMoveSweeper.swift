import Foundation
import SwiftData

/// アプリの外(Finder など)で名前を変えた・移した本の保存データを、起動後に新しいパスへ付け替える(2026-09-22、利用者の指示)。
///
/// 付け替えないと、その本を開くまで(読書位置とメタデータは開いても)古いパスのまま残り、次のことが起きていた:
/// 読書位置が消えて 1 ページ目から始まる、直したメタデータとロックが新しい名前の本に付いてこない(解析した本はすべて登録する
/// ので、新しいパスに読みだけの行が先にできる)、ライブラリのキャプション・タイトル・並べ替え・検索が古いまま、ブックマーク・
/// レイアウトの編集や掃除のウインドウに古い名前で並ぶ、自動で追加するフォルダの走査が毎回その本を足そうとする。
///
/// - 手がかりは各ストアの行が持つセキュリティスコープ付きブックマーク(`BookExistenceProbe.locateAtRecordedPath` の `movedTo`)。
///   ブックマークを持たない記録(読書位置だけの本)は追えない。
/// - コレクションの本は、ライブラリ機能が ON ならコレクションの実在確認(`CollectionStore.foundMoves`)が同じことを
///   するので、ここでは見ない(全冊のブックマークを 2 度解決しない)。
/// - 外してあるボリュームの本は付け替えない(今の場所が見つからない。裏の解決は繋ぎに行かない)。名前を変えたボリュームの本は、ほかの
///   移動と同じく付け替える(2027-01-01、利用者の決定。以前はボリュームの名前を見て先に外し、開くまで古い場所のまま残った)。
/// - ゴミ箱の中へ移った本は付け替えない(`locateAtRecordedPath` が「無い」にする)。
/// - 付け替えはアプリの中での移動・改名と同じ `BookRecordRelocator`。
@MainActor
enum ExternalMoveSweeper {
    /// 別の場所に見つかった本(古いパス → 新しいパス)。付け替えは呼び出し側。
    static func movedBooks(
        collectionStore: CollectionStore, bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore, metadataStore: BookMetadataStore, folderAccess: FolderAccessStore,
        records: Records, skipsCollectionBooks: Bool
    ) async -> [FileSystemChange.Relocation] {
        var known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, records: records))
        if skipsCollectionBooks { known.subtract(collectionStore.allRegisteredBookIDs()) }
        let probes = await BookExistenceProbe.make(bookIDs: known.sorted(), records: metadataStore.records, folderAccess: folderAccess)
            .filter { !$0.material.bookmarks.isEmpty }
        guard !probes.isEmpty else { return [] }
        // 動いていない本の中は読まない(`movedDestination` のコメント。答えは `locateAtRecordedPath().movedTo` と同じ)。
        return await BookExistenceProbe.check(probes) { $0.movedDestination($1, access: $2) }.compactMap { bookID, movedTo in
            movedTo.map { .init(from: URL(filePath: bookID), to: URL(filePath: $0)) }
        }
    }

    /// ビューアで開いている本(とその中・その上のフォルダ)に当たる付け替えを外す(2026-09-22 の監査)。
    ///
    /// ビューアは「開いている間は `bookID` が変わらない」前提で、レイアウト・ブックマークを `bookID` で読み直し・書き込む。
    /// アプリの中の操作は開いている本を動かすこと自体を断る(`FileItems.changeRefusal`)が、アプリの外での
    /// 移動は止められないので、付け替えのほうを見送る。開いたまま付け替えると、読んでいる途中でレイアウトとブックマークが外れ、
    /// その後の書き込みが古いパスに行を作って保存データが 2 か所に割れた。見送った本は、閉じた後の実在確認・次の起動・次に
    /// 開いたときの追従(`reconcileBookIDIfMoved`)で付け替わる。
    nonisolated static func excludingOpenBooks(
        _ relocations: [FileSystemChange.Relocation], openBookIDs: Set<String>
    ) -> [FileSystemChange.Relocation] {
        guard !openBookIDs.isEmpty else { return relocations }
        // パスを揃えるだけ(メインから呼ばれる。`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する ―― 2026-10-11 の規約監査)。
        let openPaths = openBookIDs.map { URL(filePath: $0).path }
        return relocations.filter { relocation in
            FileBrowserOperations.openBookConflict(among: [relocation.from, relocation.to], openBookPaths: openPaths) == nil
        }
    }
}
