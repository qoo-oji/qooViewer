import Foundation

/// 保存データ(ブックマーク・レイアウト・メタデータ・コレクション)にしか居場所の手がかりが無い本の場所を、**メインの外で**解決する
/// (2026-10-04 の監査 O-12・BE-12)。編集ウインドウ(ブックマーク・レイアウト / メタデータ)の「開く」とページのダブルクリック、
/// 編集ウインドウの右ペインの読み込みが使う。
///
/// ■ なぜ 1 つにまとめたか
/// 以前は入口ごとに手がかりの選び方と解決の仕方が違った。ブックマーク・レイアウトの編集ウインドウの左ペインのダブルクリックは
/// ブックマーク → レイアウトの順に `.userOpen` で**メインで同期に**解決し(電源の落ちた NAS では約 30 秒メインが止まる)、
/// 右ペインの読み込み・ページのダブルクリックはレイアウトの行だけを見たので、ブックマークしか持たない本(許可の無い場所の本を直接
/// 開いてブックマークだけ付けた)は「見つかりません」になった(左ペインでは開けるのに)。メタデータの編集の「開く」は既定の
/// `.background` で解決し、繋がっていないボリュームの本を素のパスで新しい窓に渡してエラーにした。
///
/// ■ 形
/// `CollectionItemOpenProbe`(コレクションの本を開く前の確かめ)と同じ: 材料(`Material`)はメインで値へ写し取り、解決は `FileSystem` の上で
/// 期限つき。手がかりは項目ごとの記録(窓口 C)のブックマーク(以前はブックマーク → レイアウト → メタデータ → コレクションの行の
/// 写しを順に試した ―― 同じ本の同じ手がかり)、無ければ記録したパスそのもの。
/// ゴミ箱の中まで追った場所は見つからない扱い(`ItemStatus.outsideTrash`。監査 O-11)。
nonisolated enum StoredBookLocator {
    /// 解決の材料。SwiftData のモデルはアクターを跨げないので、メインにいるうちに値へ写し取る。
    struct Material: Sendable {
        let bookID: String
        /// 試すブックマーク(記録のもの)。
        let bookmark: Data?
        /// 記録したボリューム(記録のファイルノード識別子の UUID)。そのボリュームが繋がっていなければ、記録したパスに触らない
        /// (2026-12-13 のレビューの M3 ―― 以前は渡しておらず、繋がっていない外付けの本のパスを毎回 stat していた)。
        var volumeUUID: String? = nil
    }

    enum Outcome: Sendable {
        case found(URL)
        case notFound
        /// 期限までに返ってこなかった(`CollectionItemOpenProbe` の型コメント「期限」)。
        case timedOut
    }

    /// 期限は `CollectionItemOpenProbe` と同じ(利用者が自分で開いた本。眠っていた共有へ繋ぎに行く時間は待つ)。
    static var limit: Duration { CollectionItemOpenProbe.limit }

    @MainActor
    static func material(forBookID bookID: String, records: ItemRecords) async -> Material {
        let anchors = await records.anchors(for: bookID)
        return Material(bookID: bookID, bookmark: anchors?.bookmarkData, volumeUUID: anchors?.fileNodeIdentifier?.volumeUUID)
    }

    /// 何冊ぶんも(1 回の問い合わせ)。
    @MainActor
    static func materials(forBookIDs bookIDs: [String], records: ItemRecords) async -> [Material] {
        let anchors = await records.anchors(for: bookIDs)
        return bookIDs.map {
            Material(bookID: $0, bookmark: anchors[$0]?.bookmarkData, volumeUUID: anchors[$0]?.fileNodeIdentifier?.volumeUUID)
        }
    }

    /// 解決の本体。**ブロッキングする**(ボリュームへの問い合わせ)ので、メインから呼ばない。
    ///
    /// 場所の割り出しは窓口 C(`ItemStatus.judge`。解いた URL はスコープを開いてから見る ―― 2026-10-04 のレビューの R7-2、許可の無い場所の
    /// 本を直接開いてブックマークだけ付けた本)。ブックマークで届かなければ、記録したパスに在るもの(ゴミ箱の外)を開く(以前どおり)。
    /// 何冊も続けて解くときは、`volumes` を 1 つ作って渡す(マウント表とボリュームの UUID を 1 冊ごとに読み直さない)。
    static func resolveNow(
        _ material: Material, purpose: BookmarkPurpose, volumes: ItemStatus.Volumes = .current(), access: borrowing FileAccess
    ) -> URL? {
        let status = ItemStatus.judge(
            .init(recordedPath: material.bookID, bookmark: material.bookmark, volumeUUID: material.volumeUUID),
            volumes: volumes, purpose: purpose, access: access)
        switch status {
        case .present(let url): return url
        case .undetermined(let atRecordedPath): return ItemStatus.outsideTrash(atRecordedPath)
        case .inTrash, .absent, .volumeNotConnected, .notResponding, .noPermission: return nil
        }
    }

    /// 何冊もまとめて、1 回の `FileSystem` で解決する(メタデータの編集ウインドウの「コレクションに登録」。2026-10-11 の規約監査 ――
    /// 以前は選んだ冊数ぶんメインで同期に解いていた)。冊数に比例して長くなるので期限は付けない。呼び出し側が取り消したら、
    /// 残りは解かずに nil を返す。
    static func resolveAll(_ materials: [Material], purpose: BookmarkPurpose) async -> [URL?] {
        guard !materials.isEmpty else { return [] }
        return await FileSystem.run { access in
            let volumes = ItemStatus.Volumes.current()
            return materials.map {
                Cancellation.isRequestedInCurrentScope ? nil : resolveNow($0, purpose: purpose, volumes: volumes, access: access)
            }
        }
    }

    /// `FileSystem` の上で、期限つきで解決する。
    static func resolve(_ material: Material, purpose: BookmarkPurpose = .userOpen) async -> Outcome {
        do {
            let url = try await FileSystem.withDeadline(limit) {
                await FileSystem.run { access in resolveNow(material, purpose: purpose, access: access) }
            }
            return url.map(Outcome.found) ?? .notFound
        } catch {
            return .timedOut
        }
    }
}
