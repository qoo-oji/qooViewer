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
/// `CollectionItemOpenProbe`(コレクションの本を開く前の確かめ)と同じ: 材料(`Material`)はメインで値へ写し取り、解決は `FileIO` の上で
/// 期限つき。手がかりは同定の記録のブックマークだけ(段 9a。以前は記録 → ブックマーク → レイアウト → メタデータ → コレクションの行の値を
/// 順に試した ―― 行の手がかりの列は世代 9 で外した)。無ければ記録したパスそのもの。
/// ゴミ箱の中まで追った場所は見つからない扱い(監査 O-11)。
///
/// ■ 保存データから本の場所を割り出す口はここだけ(2026-12-06、同定の共通化の段 3e)
/// 在る・動いた・ゴミ箱の中・未接続・見つからないの見分けは、共通の判定(`FileJudgement.judge`。パス → ブックマーク → ボリューム)に
/// 任せ、ここは判定が在る・動いたと答えた場所の URL を作るだけ(ブックマークが同じ場所へ解ければ、スコープを開ける解いた URL)。
/// 以前はここと `BookURLResolver`(書き出しの候補)・`LayoutStore.resolvedURL`(ブックマークの追加・保存データの書き出し)が、それぞれ
/// ブックマークを先に解いて `fileExists` を見る自前の確かめを持っていた。開く操作(`.userOpen`)だけは、未接続のボリュームへ繋ぎに行く
/// (判定は繋ぎに行かない)。
nonisolated enum StoredBookLocator {
    /// 解決の材料。SwiftData のモデルはアクターを跨げないので、メインにいるうちに値へ写し取る。
    struct Material: Sendable {
        let bookID: String
        /// 試す順のブックマーク(同定の記録のもの。記録が無い・ブックマークを持たない本は空)。
        let bookmarks: [Data]
        /// フォルダか(同定の記録の値。記録が無ければ nil で、拡張子から推す ―― 本の拡張子が無ければフォルダ)。拡張子だけで推すと、
        /// 外部のカバー画像・画像 1 枚の履歴(`.jpg` など)をフォルダとして確かめ、末尾が `/` の URL を返した(2026-12-07、PR #5 の
        /// レビュー: カバーの画像が読めず、書き出しが黙って既定の表紙になった)。
        var isDirectory: Bool? = nil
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
    static func material(
        forBookID bookID: String, bookmarkStore: BookmarkStore?, layoutStore: LayoutStore?,
        metadataStore: BookMetadataStore? = nil, collectionStore: CollectionStore? = nil
    ) -> Material {
        // 同定の記録のブックマークだけ(2026-12-06、計画の段 3・段 9)。以前の版の行の値は、ストアを開く前に StoreHintMigration が
        // 記録へ写してある。ストアはどれも同じ記録の表を持つので、渡されたどれからでも引ける。
        let records = bookmarkStore?.fileRecords ?? layoutStore?.fileRecords ?? metadataStore?.fileRecords ?? collectionStore?.fileRecords
        let probe = records?.probe(forPath: bookID)
        return Material(bookID: bookID, bookmarks: probe?.bookmark.map { [$0] } ?? [], isDirectory: probe?.isDirectory)
    }

    /// アプリの控え(履歴・最後に開いていた本・書き出し先)のように、パスだけを持つ物の材料。手がかりは同定の記録のブックマークだけ
    /// (2026-12-06、段 7 ―― 控えごとのブックマークは持たない)。記録が無ければパスだけで判定する。
    @MainActor
    static func material(forRecordedPath path: String, records: FileRecordStore?) -> Material {
        let probe = records?.probe(forPath: path)
        return Material(bookID: path, bookmarks: probe?.bookmark.map { [$0] } ?? [], isDirectory: probe?.isDirectory)
    }

    /// 解決の本体。**ブロッキングする**(ボリュームへの問い合わせ)ので、メインから呼ばない。見つからない理由は捨てて URL だけを返す
    /// (理由が要る入口は `locateNow`)。
    ///
    /// - Parameter context: 判定の束の値。何冊もまとめて解くときは 1 回だけ作って渡す(`resolveAll`)。
    static func resolveNow(_ material: Material, purpose: BookmarkResolution.Purpose,
                           context: FileJudgement.Context? = nil) -> URL? {
        if case .found(let url) = locateNow(material, purpose: purpose, context: context) { return url }
        return nil
    }

    /// `locateNow` の答え。見つからないときは理由(共通の判定の言葉)を添える。
    enum Located: Sendable, Equatable {
        case found(URL)
        case inTrash
        /// 記録のボリュームが付いていない(開く操作なら繋ぎに行っても解けなかった)。
        case offline
        case missing
        /// 許可が無くてパスを見られず、ブックマークのスコープの中でも見つからなかった。
        case unverifiable
    }

    /// 理由つきの解決(2026-12-06、段 7 ―― 履歴を開くときの知らせが理由ごとの文を出す。以前は履歴が自前でブックマークを解いて理由を
    /// 決めていた)。**ブロッキングする**ので、メインから呼ばない。
    ///
    /// 手がかりのブックマークを 1 つずつ判定に掛ける: 在る・動いた → その場所 / ゴミ箱の中 → ゴミ箱の中(ほかの手がかりも同じ物を
    /// 指すので試さない)/ 見つからない・未接続・確かめられない → 次の手がかり。未接続は、開く操作なら繋ぎに行って解き直す。
    /// 確かめられない(許可が無くパスを見られない)は、ブックマークのスコープの中で在るかを見る。どの手がかりでも見つからなければ、
    /// 未接続 → 確かめられない → 見つからない の順に、出てきた中でいちばん「無いとは言い切れない」理由を返す。
    static func locateNow(_ material: Material, purpose: BookmarkResolution.Purpose,
                          context: FileJudgement.Context? = nil) -> Located {
        let context = context ?? FileJudgement.Context.current()
        let path = MountTable.normalized(material.bookID)
        let isDirectory = material.isDirectory ?? BookFileName.bookExtension(forBookID: path).isEmpty
        let candidates: [Data?] = material.bookmarks.isEmpty ? [nil] : material.bookmarks.map { $0 }
        var sawOffline = false, sawUnverifiable = false
        for bookmark in candidates {
            let probe = FileJudgement.Probe(path: path, isDirectory: isDirectory, bookmark: bookmark)
            switch FileJudgement.judge(probe, context: context) {
            case .present:
                return .found(scopedURL(at: path, isDirectory: isDirectory, bookmark: bookmark))
            case .respelled(let canonical):
                return .found(scopedURL(at: canonical, isDirectory: isDirectory, bookmark: bookmark))
            case .moved(let destination, _):
                return .found(scopedURL(at: destination, isDirectory: isDirectory, bookmark: bookmark))
            case .inTrash:
                return .inTrash
            case .offline:
                sawOffline = true
                guard purpose == .userOpen, let url = resolvedWithinScope(bookmark, purpose: .userOpen) else { continue }
                return .found(url)
            case .unverifiable:
                sawUnverifiable = true
                guard let url = resolvedWithinScope(bookmark, purpose: purpose) else { continue }
                return .found(url)
            case .missing:
                continue
            }
        }
        if sawOffline { return .offline }
        if sawUnverifiable { return .unverifiable }
        return .missing
    }

    /// 判定が在ると答えた場所の URL。ブックマークがその場所へ解ければ解いた URL(呼ぶ側がスコープを開ける。許可の無い場所の本 ――
    /// 直接開いてブックマークだけ付けた本 ―― は、これでないと読めない)。解けなければパスの URL。起動時の本でないフォルダの掃除
    /// (`BookExistenceProbe`)も使う。**ブロッキングする**。
    static func scopedURL(at path: String, isDirectory: Bool, bookmark: Data?) -> URL {
        if let bookmark, let url = BookmarkResolution.resolve(bookmark),
           (FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)) == path {
            return url
        }
        return URL(filePath: path, directoryHint: isDirectory ? .isDirectory : .notDirectory)
    }

    /// ブックマークを解き、そのスコープの中で在り、ゴミ箱の外なら URL(判定が未接続・確かめられないと答えたときの、開く操作の解き直し)。
    private static func resolvedWithinScope(_ bookmark: Data?, purpose: BookmarkResolution.Purpose) -> URL? {
        guard let bookmark, let url = BookmarkResolution.resolve(bookmark, purpose: purpose),
              existsWithinScope(url) else { return nil }
        return FileIdentityChecks.outsideTrash(url)
    }

    /// 解いた URL のセキュリティスコープを開いてから在るかを見る(2026-10-04 のレビューの R7-2)。以前はスコープを開かずに
    /// `fileExists` を見ていたので、許可の無い場所の本(直接開いてブックマークだけ付けた本)はサンドボックスで「無い」になり、
    /// 編集ウインドウで開けなかった。
    private static func existsWithinScope(_ url: URL) -> Bool {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 何冊もまとめて、1 回の `FileIO` で解決する(メタデータの編集ウインドウの「コレクションに登録」。2026-10-11 の規約監査 ――
    /// 以前は選んだ冊数ぶんメインで同期に解いていた)。冊数に比例して長くなるので期限は付けない。呼び出し側が取り消したら、
    /// 残りは解かずに nil を返す。
    static func resolveAll(_ materials: [Material], purpose: BookmarkResolution.Purpose) async -> [URL?] {
        guard !materials.isEmpty else { return [] }
        return await FileIO.perform {
            let context = FileJudgement.Context.current()
            return materials.map { Cancellation.isRequestedInCurrentScope ? nil : resolveNow($0, purpose: purpose, context: context) }
        }
    }

    /// `FileIO` の上で、期限つきで解決する。
    static func resolve(_ material: Material, purpose: BookmarkResolution.Purpose = .userOpen) async -> Outcome {
        do {
            let url = try await FileIO.withDeadline(limit) {
                await FileIO.perform { resolveNow(material, purpose: purpose) }
            }
            return url.map(Outcome.found) ?? .notFound
        } catch {
            return .timedOut
        }
    }
}
