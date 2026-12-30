import Foundation

/// 記録している本(保存データ・コレクション・履歴・スマートライブラリ・並びの「次の本」)が今どこにあるかを、**メインの外で**確かめる。
/// 本を開く前の確かめはすべてここを通る(2026-12-20。.claude/plans/book-opening-plan-2026-12-20.md)。
///
/// ■ なぜ 1 つにまとめたか
/// 以前は入口ごとに手がかりの選び方と解決の仕方が違った。編集ウインドウの左ペインのダブルクリックはメインで同期に解決し(電源の落ちた NAS
/// では約 30 秒メインが止まる)、右ペインはレイアウトの行だけを見たので、ブックマークしか持たない本が「見つかりません」になった
/// (2026-10-04 の監査 O-12・BE-12)。2026-12-20 までは、コレクション・スマートライブラリ・履歴・編集ウインドウ・次の本が、同じ材料の型・期限・
/// 問い合わせをそれぞれに書いていた。
///
/// ■ 形
/// 材料(`ItemStatus.Material`)はメインで値へ写し取り、判定(窓口 C の `ItemStatus.judge`)は `FileSystem.each` の上で(応答しない場所の本だけが `.notResponding`)。手がかりは
/// 項目ごとの記録のブックマーク、無ければ記録したパスそのもの。開ける場所は `ItemStatus.usableURL`(ゴミ箱の中は開けない ―― 以前は
/// 編集ウインドウの「開く」だけがゴミ箱の中の本を開き、保存データがゴミ箱の中のパスへ移った。監査 O-11)、開けない理由は `BookOpenFailure`。
nonisolated enum StoredBookLocator {
    /// 何冊ぶんも(1 回の問い合わせ)。並びは `bookIDs` と同じ。
    @MainActor
    static func materials(forBookIDs bookIDs: [String], records: ItemRecords) async -> [ItemStatus.Material] {
        let anchors = await records.anchors(for: bookIDs)
        return bookIDs.map {
            .init(recordedPath: $0, bookmark: anchors[$0]?.bookmarkData, volumeUUID: anchors[$0]?.fileNodeIdentifier?.volumeUUID)
        }
    }

    /// いまある本のファイルノード識別子。見つからない・応答しないなら nil(新しく作るブックマークに添える)。
    static func fileNodeIdentifier(forBookID bookID: String, records: ItemRecords) async -> FileNodeIdentifier? {
        let materials = await materials(forBookIDs: [bookID], records: records)
        return await FileSystem.read(at: URL(filePath: bookID)) { access -> FileNodeIdentifier? in
            identifier(at: ItemStatus.judge(materials[0], volumes: .current(), access: access).trackedURL, access: access)
        } ?? nil
    }

    /// 保存データの書き出しで、記録している本が今在るか(ゴミ箱の中も追う ―― `trackedURL`)と、**識別子の記録が無い本だけ**今の識別子。
    /// 求めた識別子は記録へも補う(次の書き出しで同じ手間をかけない)。並びは `bookIDs` と同じ。応答しない場所の本は nil。
    @MainActor
    static func identify(_ bookIDs: [String], records: ItemRecords) async -> [(isFound: Bool, identifier: FileNodeIdentifier?)?] {
        let anchors = records.anchorsNow(for: bookIDs)
        let materials = bookIDs.map { bookID in
            let known = anchors[bookID]?.fileNodeIdentifier
            return (.init(recordedPath: bookID, bookmark: anchors[bookID]?.bookmarkData, volumeUUID: known?.volumeUUID), known == nil)
                as (material: ItemStatus.Material, needsIdentifier: Bool)
        }
        let volumes = ItemStatus.Volumes.current()
        let found = await FileSystem.each(materials, at: { $0.material.recordedPath ?? "" }) { item, access in
            let url = ItemStatus.judge(item.material, volumes: volumes, access: access).trackedURL
            return (isFound: url != nil, identifier: item.needsIdentifier ? identifier(at: url, access: access) : nil)
        }
        for (bookID, answer) in zip(bookIDs, found) {
            if let identifier = answer?.identifier { records.backfill(bookID, identifier: identifier, recording: .kept) }  // 記録のある本を補うだけ
        }
        return found
    }

    private static func identifier(at url: URL?, access: borrowing FileAccess) -> FileNodeIdentifier? {
        guard let url else { return nil }
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        return FileNodeIdentifier.current(for: url, access: access)
    }

    /// 記録の手がかりから 1 冊を確かめる。
    /// - Parameter asksItsApp: ファイルでない本(渡された本)なら、渡したアプリに渡し直しを頼み、届いたものの場所を答える(2026-12-30)。
    ///   利用者が開く操作だけが true にする ―― そのアプリを起動することがあり、最長 50 秒ほど待つ。
    /// - Parameter opensPrivately: その頼みで、シークレットウインドウで開くか(`StackNestSessions.reopen`)。
    @MainActor
    static func status(
        forBookID bookID: String, records: ItemRecords, purpose: BookmarkPurpose, urgency: Urgency = .userIsWaiting, asksItsApp: Bool = false,
        opensPrivately: Bool = false
    ) async -> ItemStatus {
        let status = await check(await materials(forBookIDs: [bookID], records: records), purpose: purpose, urgency: urgency)[0]
        guard asksItsApp, case .opensFromItsApp = status, let ticket = await records.anchors(for: bookID)?.reopenTicket else { return status }
        return await StackNestSessions.shared.reopen(ticket, opensPrivately: opensPrivately)
    }

    /// 1 冊ごとの答え(並びは `materials` と同じ)。応答しなかった本は `.notResponding`(待つ長さは `FileSystem.stallLimit`)。
    ///
    /// - Parameter purpose: 利用者が開く操作なら `.userOpen`(繋がっていない共有へ繋ぎに行く)。見つからなかったときの理由は裏の解決
    ///   (繋ぎに行かない)で割り出し直す ―― 繋ぎに行って失敗したブックマークは「使えない」と答えることがあり、理由が分からなくなる。
    /// - Parameter prerequisite: 確かめる前に待つもの(フォルダの許可の裏の解決 ―― 起動直後はネットワークボリュームの許可がまだ解決中で、
    ///   読めずに「許可が無い」と出てしまう)。これが応答しなければ、どの本も応答しない扱い。
    static func check(
        _ materials: [ItemStatus.Material], purpose: BookmarkPurpose, urgency: Urgency = .userIsWaiting,
        after prerequisite: (@Sendable () async -> Void)? = nil
    ) async -> [ItemStatus] {
        if let prerequisite, (try? await FileSystem.withDeadline { await prerequisite() }) == nil {
            return materials.map { _ in .notResponding }
        }
        // マウントの一覧とボリュームの UUID は 1 回だけ読む。
        let volumes = ItemStatus.Volumes.current()
        return await FileSystem.each(materials, at: { $0.recordedPath ?? "" }, urgency: urgency) { material, access in
            let status = ItemStatus.judge(material, volumes: volumes, purpose: purpose, access: access)
            guard purpose == .userOpen, status.usableURL == nil else { return status }
            return ItemStatus.judge(material, volumes: .current(), access: access)
        }.map { $0 ?? .notResponding }
    }
}
