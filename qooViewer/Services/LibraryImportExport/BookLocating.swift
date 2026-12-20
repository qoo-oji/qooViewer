import Foundation
import SwiftData

/// 保存データの書き出し・読み込みで、本の場所を手がかりから探す。
extension LibraryImportExportService {
    // bookIDからこの本のURLを解決する(以前の `resolveURL`)。
    //
    // ユーザー要望: iノード番号による管理に変更したい。ファイルノード識別子(fileNodeIdentifier)が
    // 分かっている場合は、まずそれを手がかりに(レイアウト/ブックマークいずれかの)
    // ローカルのセキュリティスコープ付きブックマークから現在の実際のURLを解決できないか試す。
    // この方法なら、エクスポート後にファイルがリネーム・移動されていても正しく解決できる
    // (JSONのbookID(パス)は参考情報として残すが、この解決処理では優先して使わない)。
    // 手がかりが無い/見つからない場合のみ、従来通りbookID(パス)に基づく解決(ブックマーク由来・
    // レイアウト由来のどちらかのセキュリティスコープ付きブックマーク、それも無ければ生パス)にフォールバックする。
    //
    // ■ 解決はメインの外でまとめて(2026-10-11 の規約監査)
    // 以前は `resolveURL` がメインで同期に、1 冊ごとにブックマークを解いて存在を確かめていた(書き出し・取り込みの全カテゴリで、
    // 本の数だけ)。応答しない共有の上の本が 1 冊あるだけで、その 1 冊で約 30 秒メインが止まった。いまはコレクションの取り込み
    // (2026-09-13)と同じ形 ―― メインでは手がかり(ブックマークのバイト列)を集めるだけ(`bookLocatorHints`)、解決と存在確認・
    // 識別子の取得は `FileSystem` の上で(`locate` / `locateAll`)。手がかりの優先順は以前と同じ(識別子が一致する
    // レイアウト → ブックマーク、次に bookID のブックマーク → レイアウト、最後に記録したパス。2026-10-24 までは識別子が一致する
    // お気に入りが先頭だった)。違いは、確かめる前にセキュリティスコープを開くこと(許可の無い場所の本も見つかる。
    // StoredBookLocator と同じ)。

    /// 本1冊ぶんの、場所を探す手がかり。メインアクターの外へ持ち出せる値だけで作る(`bookLocatorHints`)。
    nonisolated struct BookLocatorHints: Sendable {
        let bookID: String
        /// 試す順に並べたセキュリティスコープ付きブックマーク。
        let bookmarks: [Data]
        /// どのブックマークでも見つからなければ、記録したパス(bookID)そのものを試すか。
        var fallsBackToRecordedPath = true
    }

    /// 手がかりで見つけた本の場所。
    nonisolated struct LocatedBook: Sendable {
        let url: URL
        /// 見つけた場所の今の識別子(`locate(_:identifies:)` に true を渡したときだけ)。
        let identifier: FileNodeIdentifier?
    }

    /// 手がかりから本の場所を探す。**ブロッキングする**(ボリュームへの問い合わせ)ので、`FileSystem` の上で呼ぶ。
    ///
    /// - Parameter identifies: 見つけた場所の識別子も求めるか(スコープを開いている間に求める)。
    nonisolated static func locate(_ hints: BookLocatorHints, identifies: Bool, access: borrowing FileAccess) -> LocatedBook? {
        firstLocated(hints, volumes: .current(), access: access) { url, access in
            LocatedBook(url: url, identifier: identifies ? FileNodeIdentifier.current(for: url, access: access) : nil)
        }
    }

    /// 手がかりを順に試し、見つけた場所から `make` が作れた最初のもの(作れなければ次の手がかりへ)。`make` はスコープを開いている間に呼ぶ。
    /// `locate` と `makePendingItems` が使う(2026-12-19 まで、同じ順番を 2 か所に書いていた)。
    nonisolated static func firstLocated<T>(
        _ hints: BookLocatorHints, volumes: ItemStatus.Volumes, access: borrowing FileAccess,
        make: (URL, borrowing FileAccess) -> T?
    ) -> T? {
        for data in hints.bookmarks {
            // 場所の割り出しは窓口 C(`ItemStatus.judge`)。ゴミ箱の中の本も追う(保存データの JSON はバックアップ ―― `trackedURL`)。
            guard let url = ItemStatus.judge(
                .init(recordedPath: nil, bookmark: data), volumes: volumes, access: access).trackedURL else { continue }
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            if let made = make(url, access) { return made }
        }
        guard hints.fallsBackToRecordedPath else { return nil }
        let recorded = access.fileURL(path: hints.bookID)
        guard access.exists(recorded, followingLinks: true) else { return nil }
        return make(recorded, access)
    }

    /// 何冊ぶんもまとめて、1 回の `FileSystem` で探す(並びは `hints` のまま)。
    static func locateAll(_ hints: [BookLocatorHints], identifies: Bool) async -> [LocatedBook?] {
        guard !hints.isEmpty else { return [] }
        return await FileSystem.run(urgency: .soon) { access in hints.map { locate($0, identifies: identifies, access: access) } }
    }

    /// 1 冊ぶんの手がかりを集める(解決はしない。メインで DB を読むだけ)。
    ///
    /// 手がかりは項目ごとの記録(窓口 C): 識別子が一致する記録のブックマーク、次にこの bookID の記録のブックマーク。以前は
    /// レイアウト・ブックマーク・コレクションの行の写しを順に当たっていた(同じ本の同じ手がかりなので、順は記録の新しい順で足りる)。
    static func bookLocatorHints(
        bookID: String, fileNodeIdentifier: FileNodeIdentifier?, records: ItemRecords
    ) -> BookLocatorHints {
        var bookmarks: [Data] = []
        if let fileNodeIdentifier {
            bookmarks += records.bookmarksNow(sharing: fileNodeIdentifier)
        }
        if let data = records.anchorsNow(for: [bookID])[bookID]?.bookmarkData, !bookmarks.contains(data) {
            bookmarks.append(data)
        }
        return BookLocatorHints(bookID: bookID, bookmarks: bookmarks)
    }

    /// 取り込む全件の手がかりを集める(行を書き換えない段の頭で。識別子の索引を作って使い、ときどきメインを譲る ―― 譲った後は
    /// 索引を取り直す。`yieldPeriodically`)。
    static func gatherHints(
        _ books: [(bookID: String, identifier: FileNodeIdentifier?)], records: ItemRecords
    ) async -> [BookLocatorHints] {
        // 記録は鍵と iノードで引ける(`ItemRecord` の索引)ので、以前の行の索引(`FileNodeIndexes`。2026-10-05 の効率の監査 A5)は要らない。
        var hints: [BookLocatorHints] = []
        hints.reserveCapacity(books.count)
        for (index, book) in books.enumerated() {
            _ = await yieldPeriodically(index)
            hints.append(bookLocatorHints(bookID: book.bookID, fileNodeIdentifier: book.identifier, records: records))
        }
        return hints
    }

    /// bookIDの本を実際に読み込む(URL解決 + セキュリティスコープの開始/終了 + BookLoader)。
    /// 失敗した場合(URLが解決できない/ファイルが見つからない/読み込みエラー)はnilを返す。
    ///
    /// 場所の解決と、読み込んだ本の居場所の事実(識別子・指紋・ブックマーク。`BookSourceFacts`)は `FileSystem` の上で求める
    /// (`resolveURL` から置き換えた節のコメント)。返す本の `sourceFacts` が埋まっているので、レイアウトの行を作る書き込み
    /// (`LayoutStore.applyImportedLayout`)もメインでファイルに触らない。
    ///
    /// - Parameter makesBookmark: 行に添えるブックマークも作るか(レイアウトの取り込み ―― 行を作る ―― だけ。識別子しか使わない
    ///   ブックマークの書き出し・取り込みでは作らない)。
    static func loadBook(
        bookID: String, fileNodeIdentifier: FileNodeIdentifier?,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        cachesPageList: Bool, makesBookmark: Bool
    ) async -> MangaBook? {
        // StackNest の参照ファイルの本は、保存データの書き出しでも読み込みでも本を読み込まない(読み込みは StackNest へ問い合わせる。
        // 読み込みでは `apply` が先に外している ―― removingStackNestBooks)。
        guard !isStackNestReferenceFile(bookID) else { return nil }
        let hints = bookLocatorHints(bookID: bookID, fileNodeIdentifier: fileNodeIdentifier, records: layoutStore.records)
        guard let url = await FileSystem.run(urgency: .soon, { access in locate(hints, identifies: false, access: access)?.url }) else { return nil }
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        guard var book = try? await BookLoader.load(from: url, cachesPageList: cachesPageList) else { return nil }
        let sourceURL = book.sourceURL
        book.sourceFacts = await FileSystem.run(urgency: .soon) { access in BookSourceFacts.probe(sourceURL, makesBookmark: makesBookmark, access: access) }
        return book
    }
}
