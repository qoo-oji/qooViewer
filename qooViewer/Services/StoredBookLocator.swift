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
/// 材料(`ItemStatus.Material`)はメインで値へ写し取り、判定(窓口 C の `ItemStatus.judge`)は `FileSystem` の上で期限つき。手がかりは
/// 項目ごとの記録のブックマーク、無ければ記録したパスそのもの。開ける場所は `ItemStatus.usableURL`(ゴミ箱の中は開けない ―― 以前は
/// 編集ウインドウの「開く」だけがゴミ箱の中の本を開き、保存データがゴミ箱の中のパスへ移った。監査 O-11)、開けない理由は `BookOpenFailure`。
nonisolated enum StoredBookLocator {
    /// 期限。利用者が自分で開いた本なので、「次の本へ」の 5 秒(`BookOpening.sequenceProbeLimit`)よりずっと長く待つ ―― 眠っていた共有へ
    /// 繋ぎに行くのは数秒〜十数秒かかり、繋がらなければ macOS が 30 秒ほどで自分のダイアログを出して解決が失敗する。期限はそれより先の、
    /// 返ってこない場合(NFS の hard マウントなど)だけの歯止めで、過ぎたら待つのをやめる(I/O 自体は止まらない。FileSystem.withDeadline)。
    static let limit: Duration = .seconds(45)

    /// 1 冊の材料(記録の手がかりを入れたもの)。
    @MainActor
    static func material(forBookID bookID: String, records: ItemRecords) async -> ItemStatus.Material {
        await materials(forBookIDs: [bookID], records: records)[0]
    }

    /// 何冊ぶんも(1 回の問い合わせ)。並びは `bookIDs` と同じ。
    @MainActor
    static func materials(forBookIDs bookIDs: [String], records: ItemRecords) async -> [ItemStatus.Material] {
        let anchors = await records.anchors(for: bookIDs)
        return bookIDs.map {
            .init(recordedPath: $0, bookmark: anchors[$0]?.bookmarkData, volumeUUID: anchors[$0]?.fileNodeIdentifier?.volumeUUID)
        }
    }

    /// いまある本のファイルノード識別子。見つからなければ nil(新しく作るブックマークに添える)。応答しない共有では戻らないことがある。
    static func fileNodeIdentifier(forBookID bookID: String, records: ItemRecords) async -> FileNodeIdentifier? {
        let materials = await materials(forBookIDs: [bookID], records: records)
        return await FileSystem.run { access in
            guard let url = ItemStatus.judge(materials[0], volumes: .current(), access: access).trackedURL else { return nil }
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            return FileNodeIdentifier.current(for: url, access: access)
        }
    }

    /// 1 冊ごとの答え。期限までに返ってこなければ nil。
    ///
    /// - Parameter purpose: 利用者が開く操作なら `.userOpen`(繋がっていない共有へ繋ぎに行く)。見つからなかったときの理由は裏の解決
    ///   (繋ぎに行かない)で割り出し直す ―― 繋ぎに行って失敗したブックマークは「使えない」と答えることがあり、理由が分からなくなる。
    /// - Parameter limit: 期限。nil なら付けない(冊数に比例して長くなるもの)。
    /// - Parameter prerequisite: 確かめる前に待つもの(フォルダの許可の裏の解決 ―― 起動直後はネットワークボリュームの許可がまだ解決中で、
    ///   読めずに「許可が無い」と出てしまう)。これも応答しない共有では戻らないので、同じ期限の中で待つ。
    static func check(
        _ materials: [ItemStatus.Material], purpose: BookmarkPurpose, within limit: Duration? = limit,
        after prerequisite: (@Sendable () async -> Void)? = nil
    ) async -> [ItemStatus]? {
        guard !materials.isEmpty else { return [] }
        let judgeAll: @Sendable () async -> [ItemStatus] = {
            await prerequisite?()
            return await FileSystem.run { access in
                // マウントの一覧とボリュームの UUID は 1 回だけ読む。
                let volumes = ItemStatus.Volumes.current()
                return materials.map { material in
                    // 呼び出し側が取り消したら、残りは確かめない。
                    if Cancellation.isRequestedInCurrentScope { return .undetermined(somethingAtRecordedPath: nil) }
                    let status = ItemStatus.judge(material, volumes: volumes, purpose: purpose, access: access)
                    guard purpose == .userOpen, status.usableURL == nil else { return status }
                    return ItemStatus.judge(material, volumes: .current(), access: access)
                }
            }
        }
        guard let limit else { return await judgeAll() }
        return try? await FileSystem.withDeadline(limit, judgeAll)
    }
}
