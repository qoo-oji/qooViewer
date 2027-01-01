import Foundation
import SwiftData

/// 保存データの書き出し・読み込みで、本の場所を手がかりから探す。
extension LibraryImportExportService {
    // ユーザー要望: iノード番号による管理に変更したい。JSON のファイルノード識別子が分かっていれば、まず同じ識別子の記録のブックマークから
    // 今の場所を探す(`StoredBookLocator.check` の `sharing`)。書き出した後にファイルがリネーム・移動されていても正しく見つかる
    // (JSONのbookID(パス)は参考情報として残すが、この解決処理では優先して使わない)。次にこの bookID のブックマーク、最後に記録したパス。
    //
    // 場所は `status.trackedURL`(ゴミ箱の中の本も追う ―― 保存データの JSON はバックアップ)。

    /// 保存データの書き出しで、記録している本が今在るか(ゴミ箱の中も追う)と、**識別子の記録が無い本だけ**今の識別子。
    /// 求めた識別子は記録へも補う(次の書き出しで同じ手間をかけない)。並びは `bookIDs` と同じ。応答しない場所の本は nil。
    static func identify(_ bookIDs: [String], records: ItemRecords) async -> [(isFound: Bool, identifier: FileNodeIdentifier?)?] {
        let answers = await StoredBookLocator.check(bookIDs, records: records) { material, status, access -> FileNodeIdentifier? in
            guard case nil = material.identifier, let url = status.trackedURL else { return nil }
            return FileNodeIdentifier.current(for: url, access: access)
        }
        for (bookID, answer) in zip(bookIDs, answers) {
            if let identifier = answer.value { records.backfill(bookID, identifier: identifier, recording: .kept) }  // 記録のある本を補うだけ
        }
        return answers.map { $0.status == .notResponding ? nil : ($0.status.trackedURL != nil, $0.value) }
    }

    /// 読み込みで、この本へ書くときの「記録する」。シークレットフォルダの本は飛ばして数え、nil を返す。**上書きで消す前に**訊く(書く口は
    /// 捨てるので、消して足せないことになる)。
    static func recording(importingInto bookID: String, summary: inout ImportSummary) -> Recording? {
        let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
        guard recording == .kept else {
            summary.secretFolderSkippedBookIDs.insert(bookID)
            return nil
        }
        return recording
    }

    /// bookIDの本を実際に読み込む(URL解決 + セキュリティスコープの開始/終了 + BookLoader)。
    /// 失敗した場合(URLが解決できない/ファイルが見つからない/読み込みエラー)は、本がnil。返す bookID は読み込んだ本のもの(失敗した
    /// 場合は渡したもの)で、読み込む間に本が移ったら移った先(ページの鍵も移るので、移った先で読み直す)。
    ///
    /// 場所の解決と、読み込んだ本の居場所の事実(識別子・指紋・ブックマーク。`BookSourceFacts`)は `FileSystem` の上で求める。
    /// 返す本の `sourceFacts` が埋まっているので、レイアウトの行を作る書き込み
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
        // 1 冊ずつ続けて呼ばれるので、一度応答しなかった場所の残りの本は待たない。
        guard let url = await StoredBookLocator.check(
            [bookID], sharing: [fileNodeIdentifier], records: stores.layouts.records, urgency: .soon)[0].status.trackedURL
        else { return (follower.current(of: bookID), nil) }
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
