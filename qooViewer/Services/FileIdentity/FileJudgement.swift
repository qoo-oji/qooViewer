import Foundation

/// **判定**(仕様 docs/plans/file-identity-spec-2026-12-06.md §3)。記録した物が、いまどうなっているか。
///
/// | 順 | 見ること | 状況 |
/// |---|---|---|
/// | 1 | 記録したパスに在るか(実体のパスを得て比べる。綴りだけ違えば付け替える) | 在る |
/// | 2 | ブックマークが解けるか(繋ぎに行かない・画面を出さない) | ゴミ箱の外 → 動いた / ゴミ箱の中 → ゴミ箱の中 |
/// | 3 | 記録のボリュームが繋がっているか | 繋がっていない → 未接続 / 繋がっている → 見つからない |
/// | ― | 許可が無くて 1 を確かめられず、2 も解けない | 確かめられない |
///
/// ■ パスが先(review §4-2)
/// APFS で、ブックマークを作った物を移して元のパスに別の物を置くと、ブックマーク自身も元のパスの新しい物へ解ける。「まずパスを見て、
/// 無いときだけブックマークで探す」はブックマークの解決と同じ答えで、1,000 個の lstat は数 ms(スコープ付きの解決は 1 個 約 0.4 ms ――
/// サンドボックスの中の実測 §4-8)。
///
/// ■ 追えないボリューム(exFAT・FAT32・NAS)
/// 2 が当たるのは「ボリュームが別の場所に付いた」ときだけで、名前を変えた・移した物は 3 で「見つからない」になる(§4-1)。機能の側では
/// 分けない(同じ手順の結果)。
///
/// ■ エラーの番号に頼らない
/// 削除した物のスコープ付きの解決は、2026-09-10 の実測では 259、2026-12-06(macOS 27.2)では 4 だった(§4-8)。見つからない・未接続は
/// 3 段目でボリュームを見て分ける。
///
/// `nonisolated`・ブロッキング(`FileIO` の上で呼ぶ)。
nonisolated enum FileJudgement {
    enum Status: Sendable, Equatable {
        /// 1。記録したパスに在る。
        case present
        /// 1 で、実体のパスが記録と綴りだけ違った(リンク越し・大小文字)。値は実体のパス。
        case respelled(String)
        /// 2。ブックマークが別の場所へ解けた。取り直したブックマークを添える(取り直せなければ nil)。
        case moved(to: String, bookmark: Data?)
        /// 2。ブックマークがゴミ箱の中へ解けた。
        case inTrash
        /// 3。記録のボリュームが付いていない。
        case offline
        /// 3。ボリュームは付いているのに見つからない。
        case missing
        /// 許可が無くて 1 を確かめられず、2 も解けない。応答しない共有で期限を過ぎたときも(仕様 §9)。
        case unverifiable

        /// 保存データだけの本の画面で「見つからない」と出すか(仕様 §4: ゴミ箱の中も「見つからない」。未接続・確かめられないは「分からない」、
        /// 動いた物は付け替えで付いていくので出さない)。メタデータの編集・保存データの掃除のウインドウが同じ答えを使う。
        var isNotFoundForSavedData: Bool {
            self == .missing || self == .inTrash
        }

        /// 「場所を指定…」を出すか(仕様 §4: **見つからない物だけ**。ゴミ箱の中は戻せば判定が付いていく・未接続は繋げば戻る・確かめられない
        /// は許可すれば分かるので出さない)。どの画面もこの答えに揃える(2026-12-06、利用者の決定: 共通化に伴う新しい扱いの標準)。
        var offersLocating: Bool {
            self == .missing
        }
    }

    /// 1 件ぶんの材料。SwiftData のモデルはアクターを跨げないので、メインアクターで写してから渡す。
    struct Probe: Sendable, Equatable {
        var path: String
        var isDirectory: Bool
        var bookmark: Data?
    }

    /// 1 回の判定の束で共有する値(マウント表と、付いているローカルのボリュームの UUID)。束ごとに 1 回だけ作る。
    struct Context: Sendable {
        var mounts: MountTable
        var mountedVolumeUUIDs: Set<String>
        /// ブックマークの解決のオプション。既定は裏の解決(`.withSecurityScope` + 繋ぎに行かない・画面を出さない。BookmarkResolution)。
        var resolutionOptions: URL.BookmarkResolutionOptions = BookmarkResolution.options(for: .background)
        /// 取り直すブックマークのオプション。
        var refreshOptions: URL.BookmarkCreationOptions = .withSecurityScope

        static func current() -> Context {
            let mounts = MountTable.current()
            return Context(mounts: mounts, mountedVolumeUUIDs: FileIdentityChecks.mountedVolumeUUIDs(mounts))
        }
    }

    static func judge(_ probe: Probe, context: Context) -> Status {
        FileIdentityChecks.assertOffMain()
        // 1. パスに在るか。lstat はサンドボックスの中でも許可なしで答える(§4-8)。
        var status = stat()
        if lstat(probe.path, &status) == 0 {
            // 記録したパスがゴミ箱の中なら、在っても「ゴミ箱の中」(2026-12-06 のブランチのレビュー)。ファイルブラウザの「置き換える」で
            // ゴミ箱へ送られた物の記録は、ゴミ箱の中のパスへ付け替わる(`FileSystemChange.replacedIntoTrash`)。以前の判定
            // (`BookLocationResolver`)と同じく、ゴミ箱の中は「ある」に数えない(2026-09-19 の監査の H2)。取り消しで戻すと
            // `returnedFromTrash` が記録を元の場所へ戻す。
            if FileIdentityChecks.isInTrash(path: probe.path) { return .inTrash }
            let url = URL(filePath: probe.path, directoryHint: probe.isDirectory ? .isDirectory : .notDirectory)
            if let canonical = FileIdentityChecks.canonicalPath(of: url), canonical != probe.path {
                return FileIdentityChecks.isInTrash(path: canonical) ? .inTrash : .respelled(canonical)
            }
            return .present
        }
        let lstatError = errno
        // 2 を解く前に: 記録したパスのボリュームが付いておらず、ブックマークが覚えているボリューム(UUID)もどこにも付いていなければ、
        // 2 は解けない(ブックマークは別のボリュームへは付いていかない)ので、解かずに 3 の答え(未接続)にする。答えは解いた場合と
        // 同じで、解く手間(取り外している間は 1 個 0〜7 ms ―― review §4-1)だけを省く(2026-12-06、段 3d。判定を全記録へ広げると、
        // 取り外した外付けの上の本の読書位置が何千件もありうる)。UUID を持たないボリューム(SMB の共有)は、別の場所に付き直して
        // いることがあるので省かない。
        if let bookmark = probe.bookmark,
           context.mounts.isOnAnUnmountedVolume(URL(filePath: probe.path)),
           let uuid = FileIdentityChecks.volumeUUID(inBookmark: bookmark),
           !context.mountedVolumeUUIDs.contains(uuid) {
            return .offline
        }
        // 2. ブックマーク。
        if let bookmark = probe.bookmark {
            var isStale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: context.resolutionOptions, relativeTo: nil,
                                       bookmarkDataIsStale: &isStale) {
                let resolvedPath = FileIdentityChecks.canonicalPath(of: resolved) ?? MountTable.normalized(resolved.path)
                if FileIdentityChecks.isInTrash(path: resolvedPath) { return .inTrash }
                // 1 で見えなかったのに同じパスへ解けた(1 と 2 の間に戻ってきた、など)。在るものとして扱う。
                if resolvedPath == probe.path { return .present }
                return .moved(to: resolvedPath, bookmark: refreshedBookmark(of: resolved, options: context.refreshOptions))
            }
        }
        // 1 が許可の無さで答えられず、2 も解けなかった。
        if lstatError == EACCES || lstatError == EPERM { return .unverifiable }
        // 3. ボリューム。
        return FileIdentityChecks.isVolumeConnected(
            bookmark: probe.bookmark, recordedPath: probe.path, mounts: context.mounts,
            mountedVolumeUUIDs: context.mountedVolumeUUIDs
        ) ? .missing : .offline
    }

    /// 解けた URL のスコープを開けて、ブックマークを取り直す(付け替えた記録のため。古い印が立ったブックマークは解けるが、次の移動に
    /// 備えて取り直す ―― §4-2)。スコープを開けている間は、解けた URL から作れる(§4-8)。
    private static func refreshedBookmark(of url: URL, options: URL.BookmarkCreationOptions) -> Data? {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
