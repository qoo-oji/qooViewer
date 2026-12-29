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

    /// 手がかりを順に試し、見つけた場所を `use` が使えた所で止まる(false なら次の手がかりへ)。`use` はスコープを開いている間に呼ぶ。
    /// `locate` と `makePendingItems` が使う(2026-12-19 まで、同じ順番を 2 か所に書いていた)。
    nonisolated static func firstLocated(
        _ hints: BookLocatorHints, volumes: ItemStatus.Volumes, access: borrowing FileAccess,
        use: (URL, borrowing FileAccess) -> Bool
    ) {
        for data in hints.bookmarks {
            // 場所の割り出しは窓口 C(`ItemStatus.judge`)。ゴミ箱の中の本も追う(保存データの JSON はバックアップ ―― `trackedURL`)。
            guard let url = ItemStatus.judge(
                .init(recordedPath: nil, bookmark: data), volumes: volumes, access: access).trackedURL else { continue }
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            if use(url, access) { return }
        }
        // 記録したパスへ戻るのは鍵がファイルを指す本だけ(StackNest から渡された本の鍵を作業フォルダの下の偽のパスとして見ない)。
        guard hints.fallsBackToRecordedPath, PlaceKey.pointsToFile(hints.bookID) else { return }
        let recorded = access.fileURL(path: hints.bookID)
        if access.exists(recorded, followingLinks: true) { _ = use(recorded, access) }
    }

    /// 手がかりから本の場所を、何冊ぶんもまとめて探す(並びは `hints` のまま)。見つからない・応答しない本は nil。
    ///
    /// - Parameter identifies: 見つけた場所の識別子も求めるか(スコープを開いている間に求める)。
    static func locateAll(_ hints: [BookLocatorHints], identifies: Bool, urgency: Urgency = .userIsWaiting) async -> [LocatedBook?] {
        await FileSystem.each(hints, at: \.bookID, urgency: urgency) { (hints: BookLocatorHints, access: borrowing FileAccess) -> LocatedBook? in
            var found: LocatedBook?
            firstLocated(hints, volumes: .current(), access: access) { url, access in
                found = LocatedBook(url: url, identifier: identifies ? FileNodeIdentifier.current(for: url, access: access) : nil)
                return true
            }
            return found
        }.map { $0 ?? nil }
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

    /// 取り込む全件の手がかりを集める(行を書き換えない段の頭で。区切ってメインを譲る)。
    static func gatherHints(
        _ books: [(bookID: String, identifier: FileNodeIdentifier?)], records: ItemRecords
    ) async -> [BookLocatorHints] {
        // 記録は鍵と iノードで引ける(`ItemRecord` の索引)ので、以前の行の索引(`FileNodeIndexes`。2026-10-05 の効率の監査 A5)は要らない。
        var hints: [BookLocatorHints] = []
        hints.reserveCapacity(books.count)
        await books.forEachBatch(of: 200) { batch in
            hints += batch.map { bookLocatorHints(bookID: $0.bookID, fileNodeIdentifier: $0.identifier, records: records) }
        }
        return hints
    }

    /// bookIDの本を実際に読み込む(URL解決 + セキュリティスコープの開始/終了 + BookLoader)。
    /// 失敗した場合(URLが解決できない/ファイルが見つからない/読み込みエラー)は、本がnil。返す bookID は読み込んだ本のもの(失敗した
    /// 場合は渡したもの)で、読み込む間に本が移ったら移った先(ページの鍵も移るので、移った先で読み直す)。
    ///
    /// 場所の解決と、読み込んだ本の居場所の事実(識別子・指紋・ブックマーク。`BookSourceFacts`)は `FileSystem` の上で求める
    /// (`resolveURL` から置き換えた節のコメント)。返す本の `sourceFacts` が埋まっているので、レイアウトの行を作る書き込み
    /// (`LayoutStore.applyImportedLayout`)もメインでファイルに触らない。
    ///
    /// - Parameter makesBookmark: 行に添えるブックマークも作るか(レイアウトの取り込み ―― 行を作る ―― だけ。識別子しか使わない
    ///   ブックマークの書き出し・取り込みでは作らない)。
    static func loadBook(
        bookID: String, fileNodeIdentifier: FileNodeIdentifier?,
        stores: Stores,
        cachesPageList: Bool, makesBookmark: Bool
    ) async -> (bookID: String, book: MangaBook?) {
        let follower = BookIDFollower()
        let hints = bookLocatorHints(bookID: bookID, fileNodeIdentifier: fileNodeIdentifier, records: stores.layouts.records)
        // 1 冊ずつ続けて呼ばれるので、一度応答しなかった場所の残りの本は待たない。
        guard let url = (await locateAll([hints], identifies: false, urgency: .soon))[0]?.url else { return (follower.current(of: bookID), nil) }
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        // 応答しなくなった本(1 冊のために書き出し・読み込みが終わらない)と、一部を読めなかった本(読めなかったページのブックマークが
        // 落ちる)は、読み込めない本として扱う。
        let loaded = try? await FileSystem.withDeadline { try await BookLoader.load(from: url, cachesPageList: cachesPageList) }
        guard var book = loaded, !book.isIncomplete else {
            return (follower.current(of: bookID), nil)
        }
        let sourceURL = book.sourceURL
        book.sourceFacts = await FileSystem.read(at: sourceURL, urgency: .soon) { BookSourceFacts.probe(sourceURL, makesBookmark: makesBookmark, access: $0) }
        let current = follower.current(of: book.id)
        guard current == book.id else {
            return await loadBook(bookID: current, fileNodeIdentifier: fileNodeIdentifier, stores: stores,
                                  cachesPageList: cachesPageList, makesBookmark: makesBookmark)
        }
        return (book.id, book)
    }
}
