import Foundation

/// 登録済みの本1冊が「いまどうなっているか」。コレクションの実体確認(`CollectionStore`)が
/// 本ごとにこれを出し、一覧の淡い表示・「本が見つかりません」の文言・
/// 起動時の掃除(`CollectionStore.missingBookSweep`)の判定に使う。
///
/// ■ なぜ Bool(あるか / 無いか)では足りないのか
/// 以前は「ブックマークが解決できて実体もあるか」の Bool だけを持っていた。淡く描くだけなら
/// それで足りるが、**行を消してよいかの判断には使えない**。見つからない理由には、消しても
/// よいもの(実体が無くなった)と、消してはいけないもの(ボリュームが付いていない、
/// ブックマーク自体が使えなくなった)が混ざっている。
nonisolated enum BookLocation: Equatable, Sendable {
    /// 場所が分かり、実体もある。
    case found(URL)
    /// **ボリュームは付いているのに、どの手がかりでも実体に届かない。** 削除・ゴミ箱へ入れた・
    /// 別のボリュームへ移した、のいずれか(表示では区別しない。だから文言は「見つからない」
    /// であって「削除された」ではない)。掃除の対象になるのはこれだけ。
    case missing
    /// その本があったボリュームがマウントされていない。外付けを外しているだけなので何も言えない。
    case volumeUnavailable
    /// ボリュームは付いているが、場所を確定できない。保存してあるブックマークが使えなくなり
    /// (別のMacへ移行した・Time Machineから戻した等)、記録したパスにも無い場合がこれで、**実体は別の場所に生きて
    /// いるかもしれない**。消してはいけない。
    case unreachable

    /// 一覧を淡く描くかどうかの従来の判定(`.found`以外はすべて淡く描く)。
    var exists: Bool {
        if case .found = self { return true }
        return false
    }

    var url: URL? {
        if case .found(let url) = self { return url }
        return nil
    }
}

/// 保存してあるブックマーク・パス・ボリュームUUIDから`BookLocation`を割り出す。
///
/// `nonisolated`: 実体確認はメインアクターの外(`Task.detached`)で何百件も回すため
/// (`CollectionStore.scheduleExistenceRefresh`)。
nonisolated enum BookLocationResolver {
    /// 1冊ぶんの材料。SwiftDataのモデルはアクターを跨げないので、メインアクターにいるうちに
    /// この値へ写し取ってから渡す(`CollectionStore`が行っている写し取りと同じ理由)。
    struct Probe: Sendable, Equatable {
        let itemID: UUID
        /// 記録のブックマーク。持たない本は nil(記録したパスで見る ―― 空のデータを「使えない」として渡していた 2026-12-13 の見直し前は、
        /// そこに在る本も開けず「場所を確定できない」のままだった)。
        let bookmark: Data?
        /// 登録時に記録したパス(`CollectionItem.bookID`)。
        let recordedPath: String
        /// 登録時に記録したボリュームUUID(持たない古い行ではnil)。
        let volumeUUID: String?
    }

    /// 判定の本体。**迷ったら消せない側に倒す**(`.missing`を返すのは、実体が無いと積極的に言えるときだけ)。
    ///
    /// 場所の割り出しは窓口 C の `ItemStatus.judge`(2026-12-13、C-2)。ここはその答えをコレクションの扱いへ写すだけ:
    /// - ゴミ箱の中まで追ったものは「ある」に数えない(2026-09-19 の監査の H2、ユーザー決定)。捨てた本は「見つからない」として淡く出し、
    ///   ゴミ箱から戻せば(取り消しでも)また見つかる。
    /// - 許可が無くて見えないのは「場所を確定できない」(2026-12-13 の見直し。以前は `fileExists` の false と同じく「見つからない」で、見えないだけの
    ///   本が起動時の掃除に並んだ。ブックマークの無い本を記録したパスで見るようにしたので、許可の外の本の行が消す候補になるのを防ぐ)。
    /// - ブックマークが使えなくても、記録したパスに在れば「ある」(`ItemStatus.usableURL`。2026-12-19 ―― 以前は「場所を確定できない」で、別の
    ///   Mac へ移した・バックアップから戻した後に、そこに在る本が淡色のまま開けなかった)。
    /// - 応答しない・場所を確定できない(ブックマークが使えず、記録したパスにも無い)は、何も判断しない。
    ///   応答しない共有の本は、以前はブックマークの指す先が無いとき「見つからない」になりえた ―― 掃除に並ばないほうへ倒した。
    static func resolve(
        _ probe: Probe, mountedVolumeUUIDs: Set<String>, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
    ) -> BookLocation {
        location(for: status(of: probe, volumes: .init(mounts: mounts, mountedVolumeUUIDs: mountedVolumeUUIDs), access: access))
    }

    /// 窓口 C の判定そのもの。**ブロッキングする**。
    static func status(of probe: Probe, volumes: ItemStatus.Volumes, access: borrowing FileAccess) -> ItemStatus {
        ItemStatus.judge(.init(recordedPath: probe.recordedPath, bookmark: probe.bookmark, volumeUUID: probe.volumeUUID),
                         volumes: volumes, access: access)
    }

    /// 窓口 C の答えを、コレクションの扱いへ写す(上の `resolve` のコメント)。
    static func location(for status: ItemStatus) -> BookLocation {
        if let url = status.usableURL { return .found(url) }
        switch status {
        case .inTrash, .absent: return .missing
        case .volumeNotConnected: return .volumeUnavailable
        case .present, .noPermission, .notResponding, .undetermined: return .unreachable
        }
    }
}
