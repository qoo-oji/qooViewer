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
    /// **ボリュームは付いているのに、どの手がかりでも実体に届かない。** 削除・ゴミ箱を空にした・
    /// 別のボリュームへ移した、のいずれか(この3つは区別できない。だから文言は「見つからない」
    /// であって「削除された」ではない)。掃除の対象になるのはこれだけ。
    case missing
    /// その本があったボリュームがマウントされていない。外付けを外しているだけなので何も言えない。
    case volumeUnavailable
    /// ボリュームは付いているが、場所を確定できない。保存してあるブックマークが使えなくなった
    /// (別のMacへ移行した・Time Machineから戻した等)場合がこれで、**実体は別の場所に生きて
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
        let bookmark: Data
        /// 登録時に記録したパス(`CollectionItem.bookID`)。
        let recordedPath: String
        /// 登録時に記録したボリュームUUID(持たない古い行ではnil)。
        let volumeUUID: String?
    }

    /// いまマウントされているボリュームのUUID。1回の掃き出しで1度だけ数えて使い回す。
    ///
    /// **応答しないネットワークボリュームで止まらないこと**(実測 2026-09-13)。以前は
    /// `FileManager.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey])`
    /// で全ボリュームのUUIDを読んでいた。これはマウントごとに`getattrlist`を呼ぶので、落ちた
    /// SMB/WebDAVの共有が1つあると**そこで返ってこない**(使い捨てのWebDAVをサーバごと止めて
    /// 再現: 実体確認のTask.detachedがSwift Concurrencyのスレッドを1本握ったまま止まり、
    /// その共有に1冊も登録していなくても、全冊の実体確認が終わらなかった)。
    ///
    /// マウントの一覧は`getmntinfo_r_np(MNT_NOWAIT)`で取る ―― カーネルが控えている値を返すだけで、
    /// ファイルシステムへ問い合わせない。UUIDを読みにいくのは**ローカルのボリュームだけ**
    /// (`MNT_LOCAL`)。ネットワークボリュームはそもそもUUIDを持たないことが多く
    /// (FileNodeIdentifierの型コメント)、その上の本はUUIDの無い行としてマウント先のパスで
    /// 判定される(isVolumeAvailable)。
    ///
    /// 読み取りは`MountTable`(改善要望7 段階2でファイル操作と共用にした。`getmntinfo`の共有バッファを
    /// 避ける`_r_np`版になった以外は同じ)。
    static func mountedVolumeUUIDs() -> Set<String> {
        mountedVolumeUUIDs(in: MountTable.current())
    }

    /// `mountedVolumeUUIDs()` の、マウントの一覧を数え終えた後の部分。
    static func mountedVolumeUUIDs(in mounts: MountTable) -> Set<String> {
        Set(mounts.entries.filter(\.isLocal).compactMap { mount in
            (try? URL(fileURLWithPath: mount.mountPoint, isDirectory: true)
                .resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        })
    }

    /// 判定の本体。**迷ったら消せない側に倒す**(`.missing`を返すのは、実体が無いと積極的に言えるときだけ)。
    ///
    /// 場所の割り出しは窓口 C の `ItemStatus.judge`(2026-12-13、C-2)。ここはその答えをコレクションの扱いへ写すだけ:
    /// - ゴミ箱の中まで追ったものは「ある」に数えない(2026-09-19 の監査の H2、ユーザー決定)。捨てた本は「見つからない」として淡く出し、
    ///   ゴミ箱から戻せば(取り消しでも)また見つかる。
    /// - 許可が無くて見えないのは、以前どおり「見つからない」(以前の `fileExists` の false と同じ)。
    /// - 応答しない・場所を確定できない(ブックマークが使えない・指す先が無いのに記録したパスに何かある)は、何も判断しない。
    ///   応答しない共有の本は、以前はブックマークの指す先が無いとき「見つからない」になりえた ―― 掃除に並ばないほうへ倒した。
    static func resolve(_ probe: Probe, mountedVolumeUUIDs: Set<String>, mounts: MountTable = .current()) -> BookLocation {
        location(for: status(of: probe, volumes: .init(mounts: mounts, mountedVolumeUUIDs: mountedVolumeUUIDs)))
    }

    /// 窓口 C の判定そのもの(ゴミ箱の中かも知りたい所 ―― 同期の確かめ ―― が使う)。**ブロッキングする**。
    static func status(of probe: Probe, volumes: ItemStatus.Volumes) -> ItemStatus {
        ItemStatus.judge(.init(recordedPath: probe.recordedPath, bookmark: probe.bookmark, volumeUUID: probe.volumeUUID),
                         volumes: volumes)
    }

    /// 窓口 C の答えを、コレクションの扱いへ写す(上の `resolve` のコメント)。
    static func location(for status: ItemStatus) -> BookLocation {
        switch status {
        case .present(let url): return .found(url)
        case .inTrash, .absent, .noPermission: return .missing
        case .volumeNotConnected: return .volumeUnavailable
        case .notResponding, .undetermined: return .unreachable
        }
    }

    /// ゴミ箱の中のパスか。ホームの `~/.Trash` と、ボリュームごとの `/.Trashes/<uid>/`。**パスの綴りだけで見る**
    /// (`FileManager.getRelationship(_:of: .trashDirectory, …)` は付けたばかりのボリュームで問い合わせに失敗する ―― 実測)。
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// 本を開く入口の解決の結果から、ゴミ箱の中まで追った場所を外す(nil = 見つからない)。保存データの行のブックマークはゴミ箱へ送った本にも
    /// 付いていくので、編集ウインドウ(ブックマーク・レイアウト / メタデータ)の「開く」だけがゴミ箱の中の本を開き、開いたときの付け替えで
    /// 保存データがゴミ箱の中のパスへ移っていた(2026-10-04 の監査 O-11)。棚・履歴・前回の本と同じく「無い」にそろえる。
    static func outsideTrash(_ url: URL?) -> URL? {
        guard let url, !isInTrash(url) else { return nil }
        return url
    }
}
