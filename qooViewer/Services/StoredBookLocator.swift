import Foundation
import StackNestViewerKit

/// 記録している本(保存データ・コレクション・履歴・スマートライブラリ・並びの「次の本」)が今どこにあるかを、**メインの外で**確かめる。
/// 本を開く前の確かめはすべてここを通る(2026-12-20。.claude/plans/book-opening-plan-2026-12-20.md)。
///
/// ■ なぜ 1 つにまとめたか
/// 以前は入口ごとに手がかりの選び方と解決の仕方が違った。編集ウインドウの左ペインのダブルクリックはメインで同期に解決し(電源の落ちた NAS
/// では約 30 秒メインが止まる)、右ペインはレイアウトの行だけを見たので、ブックマークしか持たない本が「見つかりません」になった
/// (2026-10-04 の監査 O-12・BE-12)。2026-12-20 までは、コレクション・スマートライブラリ・履歴・編集ウインドウ・次の本が、同じ材料の型・期限・
/// 問い合わせをそれぞれに書いていた。
///
/// ■ 形(2027-01-01 に 1 つへまとめた。.claude/plans/book-check-plan-2027-01-01.md)
/// 材料を集める(`materials`)→ 確かめる(1 冊の確かめ方は `answer`)。両方を続けて行う口が `check(_:records:)`。**どの機能もこれだけを使う** ―― それまでは履歴・
/// コレクション・保存データの読み込みと書き出し・「記録したパスに今あるか」・インスペクタが、材料の型と判定の呼び方をそれぞれに持ち、
/// 1 か所の直しがほかへ届かなかった。本ごとに続けて読むもの(日付・識別子・登録の材料)は `reading` に渡す。
/// 開ける場所は `ItemStatus.usableURL`(ゴミ箱の中は開けない ―― 以前は編集ウインドウの「開く」だけがゴミ箱の中の本を開き、保存データが
/// ゴミ箱の中のパスへ移った。監査 O-11)、開けない理由は `BookOpenFailure`。
nonisolated enum StoredBookLocator {
    /// 1 冊ぶんの材料。値だけ(メインで写し取ってから `FileSystem` へ渡す)。
    struct Material: Sendable, Equatable {
        /// 記録したパス(機能の鍵)。
        var bookID: String
        /// 試す順に並べたセキュリティスコープ付きブックマーク。記録から作った材料では多くて 1 つ。
        var bookmarks: [Data] = []
        /// 記録しているファイルノード識別子。その UUID のボリュームが繋がっていなければ、記録したパスには触らない。
        var identifier: FileNodeIdentifier?
        /// 渡された本を渡し直してもらう券(StackNest)。
        var reopenTicket: StackNestReopenTicket?
    }

    /// 1 冊ぶんの答え。`value` は `reading` が返したもの。
    struct Answer<Value: Sendable>: Sendable {
        let status: ItemStatus
        var value: Value?
    }

    /// 何冊ぶんも(1 回の問い合わせ)。並びは `bookIDs` と同じ。
    ///
    /// - Parameter sharing: 保存データ(JSON)が持つ識別子(並びは `bookIDs` と同じ)。同じ識別子の記録のブックマークを先の候補にする ――
    ///   書き出した後に本が動いていても見つかる。記録でなく保存データから作る材料なので、記録したボリュームは照らさない
    ///   (同じ名前の別のディスクへ移した蔵書にも戻せるように)。**行を消す前に**集める。
    @MainActor
    static func materials(
        forBookIDs bookIDs: [String], sharing identifiers: [FileNodeIdentifier?] = [], records: ItemRecords
    ) async -> [Material] {
        let anchors = records.anchors(for: bookIDs)
        guard !identifiers.isEmpty else {
            return bookIDs.map {
                let known = anchors[$0]
                return Material(bookID: $0, bookmarks: [known?.bookmarkData].compactMap(\.self), identifier: known?.fileNodeIdentifier,
                                reopenTicket: known?.reopenTicket)
            }
        }
        var materials: [Material] = []
        materials.reserveCapacity(bookIDs.count)
        // 識別子は 1 件ずつ引くので、区切ってメインを譲る。
        await Array(zip(bookIDs, identifiers)).forEachBatch(of: 200) { batch in
            materials += batch.map { bookID, identifier in
                let candidates = (identifier.map(records.bookmarks(sharing:)) ?? []) + [anchors[bookID]?.bookmarkData].compactMap(\.self)
                return Material(bookID: bookID, bookmarks: candidates.uniqued(by: \.self))
            }
        }
        return materials
    }

    /// 1 冊を確かめる。**ブロッキングする**(`FileSystem` の上で)。
    ///
    /// ブックマークの候補を順に試し、在って(`trackedURL`)`reading` が値を返した所で止まる。記録したパスは、最後の候補と合わせて見る ――
    /// 先の候補が使えないだけで記録したパスを採ると、後の候補が指す本ではなく、そこに今ある別の本を答えうる。
    ///
    /// - Parameter purpose: 利用者が開く操作なら `.userOpen`(繋がっていない共有へ繋ぎに行く)。見つからなかったときの理由は裏の解決
    ///   (繋ぎに行かない)で割り出し直す ―― 繋ぎに行って失敗したブックマークは「使えない」と答えることがあり、理由が分からなくなる。
    /// - Parameter reading: 続けて読むもの。在る場所(ゴミ箱の中を含む)のスコープを開けている間に呼ぶ。無い本でも呼ぶので、`status` を見て分ける。
    static func answer<Value: Sendable>(
        _ material: Material, purpose: BookmarkPurpose = .background, volumes: ItemStatus.Volumes, access: borrowing FileAccess,
        reading: (Material, ItemStatus, borrowing FileAccess) -> Value?
    ) -> Answer<Value> {
        let candidates: [Data?] = material.bookmarks.isEmpty ? [nil] : material.bookmarks
        var answer = Answer<Value>(status: .absent)
        for (index, bookmark) in candidates.enumerated() {
            let status = ItemStatus.judge(
                .init(recordedPath: index == candidates.count - 1 ? material.bookID : nil, bookmark: bookmark,
                      volumeUUID: material.identifier?.volumeUUID),
                volumes: volumes, purpose: purpose, access: access)
            let scope = status.trackedURL.map(FileSystem.beginAccess)
            defer { scope?.end() }
            answer = Answer(status: status, value: reading(material, status, access))
            if status.trackedURL != nil, answer.value != nil { break }
        }
        guard purpose == .userOpen, answer.status.usableURL == nil else { return answer }
        return Self.answer(material, volumes: .current(), access: access, reading: reading)
    }

    /// 本のパスから、手がかりを集めて確かめる(並びは `bookIDs` と同じ。`sharing` は `materials`、ほかは下の `check` のもの)。**ふつうはこれを呼ぶ。**
    /// 集めるのと確かめるのを分けて呼ぶのは、行を消す前に集めて後で確かめる所と、集めた材料をほかにも使う所だけ。
    @MainActor
    static func check<Value: Sendable>(
        _ bookIDs: [String], sharing identifiers: [FileNodeIdentifier?] = [], records: ItemRecords,
        purpose: BookmarkPurpose = .background, urgency: Urgency = .userIsWaiting,
        grants: FolderAccessStore? = nil, asksItsApp: Bool = false, opensPrivately: Bool = false,
        reading: @escaping @Sendable (Material, ItemStatus, borrowing FileAccess) -> Value? = isTracked
    ) async -> [Answer<Value>] {
        await check(
            await materials(forBookIDs: bookIDs, sharing: identifiers, records: records), purpose: purpose, urgency: urgency,
            grants: grants, asksItsApp: asksItsApp, opensPrivately: opensPrivately, reading: reading)
    }

    /// `reading` を渡さないとき(続けて読むものが無い): 在る場所が分かった候補で止まる。
    static func isTracked(_: Material, status: ItemStatus, _: borrowing FileAccess) -> Void? { status.trackedURL.map { _ in () } }

    /// 何冊でも、メインの外で確かめる(並びは `materials` と同じ)。応答しなかった本は `.notResponding`(待つ長さは `FileSystem.stallLimit`)。
    ///
    /// - Parameter grants: 利用者が頼んだ操作で渡す。ブックマークの無い本はフォルダの許可で見るので、その本を覆う許可の裏の解決を待ってから
    ///   確かめる(起動直後に「許可が無い」と言わない)。待っても済まなければ、その本だけが応答しない扱い。
    /// - Parameter asksItsApp: ファイルでない本(渡された本)なら、渡したアプリに渡し直しを頼み、届いたものの場所を答える(2026-12-30)。
    ///   利用者が開く操作だけが true にする ―― そのアプリを起動することがあり、最長 50 秒ほど待つ。
    /// - Parameter opensPrivately: その頼みで、シークレットウインドウで開くか(`StackNestSessions.reopen`)。
    @MainActor
    static func check<Value: Sendable>(
        _ materials: [Material], purpose: BookmarkPurpose = .background, urgency: Urgency = .userIsWaiting,
        grants: FolderAccessStore? = nil, asksItsApp: Bool = false, opensPrivately: Bool = false,
        reading: @escaping @Sendable (Material, ItemStatus, borrowing FileAccess) -> Value? = isTracked
    ) async -> [Answer<Value>] {
        var unsettled: Set<String> = []
        if let grants {
            let unmarked = materials.filter { $0.bookmarks.isEmpty && PlaceKey.pointsToFile($0.bookID) }.map(\.bookID)
            _ = try? await FileSystem.withDeadline { @MainActor in
                for path in unmarked { await grants.waitForPendingResolutions(covering: URL(filePath: path)) }
            }
            unsettled = Set(unmarked.filter { grants.isResolving(covering: URL(filePath: $0)) })
        }
        // マウントの一覧とボリュームの UUID は 1 回だけ読む。
        let volumes = ItemStatus.Volumes.current()
        var answers = await FileSystem.each(materials, at: \.bookID, urgency: urgency) { [unsettled] material, access -> Answer<Value> in
            guard !unsettled.contains(material.bookID) else { return Answer(status: .notResponding) }
            return answer(material, purpose: purpose, volumes: volumes, access: access, reading: reading)
        }.map { $0 ?? Answer(status: .notResponding) }
        guard asksItsApp else { return answers }
        for (index, material) in materials.enumerated() {
            guard case .opensFromItsApp = answers[index].status, let ticket = material.reopenTicket else { continue }
            answers[index] = Answer(status: await StackNestSessions.shared.reopen(ticket, opensPrivately: opensPrivately))
        }
        return answers
    }
}
