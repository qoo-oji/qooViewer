import Foundation
import Synchronization

// MARK: - 許可(ブックマークとセキュリティスコープ)
//
// ファイルシステムの窓口の「許可」の口(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の段 3)。以前の `BookmarkResolution`
// (ブックマークの解決の唯一の入口、2026-09-24)と `SecurityScopedHandoff`(別の窓へ渡す間だけスコープを開く)を吸収し、
// ブックマークの作成・`ItemStatus` が持っていた「失敗の理由の見分け」・スコープの開閉もここへ集めた。
//
// ■ 解決が繋ぎに行かないこと(2026-09-24、利用者の報告。以前の `BookmarkResolution` の型コメント)
// `URL(resolvingBookmarkData:options: .withSecurityScope, …)` は、指す先のボリュームが繋がっていないと**繋ぎに行く**。
// NAS の電源が落ちていると、約 30 秒後に macOS の「サーバ“…”への接続で問題が起きました」が出る(どのアプリのせいかは
// 書かれない)。2026-09-24 の統合ログで、qooViewer がブックマークを十数件続けて解決した直後に ScopedBookmarkAgent が
// `smb://…` のマウントを求め、30 秒後に NetAuthAgent が起動したのを確かめた。きっかけは外付けの取り外しの知らせによる
// 確かめ直しで、メタデータの編集ウインドウ(移動の検出)など、裏で本の在りかを確かめる所はどこでも起こしうる。
// ディスクイメージも同じで、取り出したイメージの上の本を解決すると**勝手に付け直す**(実測 2026-09-24。
// `ItemStatus` の「ボリュームが繋がっていない」の段のコメントにある 2026-09-10 の実測と同じ現象)。
// そこで裏で自動に行う解決(在りかの確かめ・移動の検出・カバーの抽出・書き出し・取り込み・起動時の復元…)は
// `.withoutMounting` + `.withoutUI` を付ける(`BookmarkPurpose.background`、既定)。繋がっていないボリュームの上の本は
// すぐに(約 10ms)「そのファイルは無い」で失敗する ―― **実体が無いときと同じ答え**なので、「無い」と言い切る所は
// ボリュームが付いているかを別に確かめること(`ItemStatus.judge` の 2)。
// 利用者が本・フォルダを**開く操作**だけは従来どおり繋ぎに行く(`.userOpen`)―― 眠っていた共有を開くときに
// 自動で繋がるのは便利で、失敗してダイアログが出ても、利用者が自分で開こうとした本のことだと分かる。

/// ブックマークを何に使うか(`FileAccess.bookmark(for:use:)`)。どのオプションで作るかは窓口が決める。
nonisolated enum BookmarkUse: Sendable {
    /// 後の起動でも同じ許可で開き直すための記録(セキュリティスコープ付き)。
    case reopenLater
    /// エイリアスのファイルに書く中身(Finder のエイリアス)。
    case aliasFileContents
}

/// ブックマークを何のために解くか(`FileAccess.resolveBookmark(_:purpose:)`)。どのオプションの組になるかは窓口が決める。
nonisolated enum BookmarkPurpose: Sendable {
    /// 裏で自動に行う解決。ボリュームを繋がない・画面を出さない。
    case background
    /// 利用者が本・フォルダを開く操作。繋がっていなければ繋ぎに行く(失敗すれば macOS がダイアログを出す)。
    case userOpen
    /// 許可を取らずに、指す場所(または失敗の理由)だけを知る。繋がない・画面を出さない。
    case diagnosis
}

/// ブックマークを解けなかった理由(意味だけ。NSError の domain と code は窓口の中で写す)。
nonisolated enum BookmarkProblem: Error, Sendable {
    /// 指す項目は無い(繋がっていないボリュームの上でも同じ答えになる ―― 上の型コメント)。
    case noSuchFile
    /// データが壊れている・読めない。
    case unreadable
    /// ほかの失敗(データは生きているが許可付きでは開けなかった、など。項目の有無は言えない)。
    case other
}

/// 解いたブックマーク。`url` のスコープはまだ開いていない(`FileSystem.beginAccess`)。
nonisolated struct ResolvedBookmark: Sendable {
    let url: URL
    /// 作り直したほうがよい(同じボリュームの中のリネーム・移動でも立つ。ゴミ箱へ移した項目も立って解ける)。
    let isStale: Bool
}

nonisolated extension FileAccess {
    /// `url` のブックマークを作る。
    func bookmark(for url: URL, use: BookmarkUse) throws -> Data {
        let options: URL.BookmarkCreationOptions = switch use {
        case .reopenLater: .withSecurityScope
        case .aliasFileContents: .suitableForBookmarkFile
        }
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// ブックマークを解く(`purpose` のコメント)。失敗は意味の 3 通りで投げる。
    func resolveBookmark(_ data: Data, purpose: BookmarkPurpose) throws(BookmarkProblem) -> ResolvedBookmark {
        defer { Cancellation.noteProgress() }
        // 型付きの throws の中の `catch let error as NSError` はコンパイラが落ちる(Xcode 27 の SILGen の assertion)ので、Result で受ける。
        let outcome = Result { () throws -> ResolvedBookmark in
            var isStale = false
            let url = try URL(resolvingBookmarkData: data, options: Self.options(for: purpose), relativeTo: nil,
                              bookmarkDataIsStale: &isStale)
            return ResolvedBookmark(url: url, isStale: isStale)
        }
        switch outcome {
        case .success(let resolved): return resolved
        case .failure(let failure):
            // 失敗の NSError を意味へ写す(以前の `ItemStatus.saysNoSuchFile`)。
            //
            // ■ なぜ解き直すのか(実測 2026-09-10。アプリ本体の中=サンドボックス下で測った)
            // エラーコードは**ブックマークの種類ではなく解決時のオプションで決まる**。
            //
            // ```
            //                         .withSecurityScope      オプション無し
            // 実体を消したブックマーク   259 (フォーマット違い)   4 (ファイルが存在しません)
            // 壊れたデータ              259                    259
            // 生きているファイル         成功                    成功
            // ```
            //
            // つまり`.withSecurityScope`を付けた解決は、**実体が消えただけでも「壊れたデータ」と同じ259で失敗する**ので、それだけでは
            // 区別できない。オプション無しで解き直すと 4 と 259 に分かれる。権限は付かないが、ここで欲しいのは失敗の理由だけなので構わない。
            // 解き直して**成功した**場合は「データは生きている(場所は分かる)が、スコープ付きでは開けなかった」状態。実体の有無は言えないので、
            // `.other`(消せない側)に倒す。繋がっていないボリュームでは、実体が無いときと同じ `NSFileNoSuchFileError`(4)になる(実測 2026-09-24)。
            let error = failure as NSError
            guard error.domain == NSCocoaErrorDomain else { throw .other }
            if error.code == NSFileNoSuchFileError { throw .noSuchFile }
            guard error.code == NSFileReadCorruptFileError else { throw .other }
            if purpose == .diagnosis { throw .unreadable }
            // ここも繋ぎに行かない(上の型コメント)。
            let retried = Result { () throws in
                var isStale = false
                _ = try URL(resolvingBookmarkData: data, options: Self.options(for: .diagnosis), relativeTo: nil,
                            bookmarkDataIsStale: &isStale)
            }
            guard case .failure(let reason as NSError) = retried else { throw .other }
            throw reason.domain == NSCocoaErrorDomain && reason.code == NSFileNoSuchFileError ? .noSuchFile : .unreadable
        }
    }

    /// 目的ごとのオプションの組(窓口の中だけで使う。テストが取り決めを確かめるので `private` にしない)。
    static func options(for purpose: BookmarkPurpose) -> URL.BookmarkResolutionOptions {
        switch purpose {
        case .background: [.withSecurityScope, .withoutUI, .withoutMounting]
        case .userOpen: [.withSecurityScope]
        case .diagnosis: [.withoutUI, .withoutMounting]
        }
    }
}

nonisolated extension FileSystem {
    /// ブックマークを解かずに、記録されたパスだけを読む(データを読むだけで、ファイルにもボリュームにも触らない)。
    static func bookmarkRecordedPath(_ data: Data) -> String? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
    }

    /// `url` のセキュリティスコープを開く(取っ手を要らない ―― サンドボックスの許可の出し入れで、ファイルを読まない。計画の表 7)。
    /// 返る値を解放するか `end()` で閉じる。開けなかった(スコープ付きでない素の file URL など)ときは何も閉じない。
    static func beginAccess(_ url: URL) -> AccessScope {
        AccessScope([url])
    }

    /// 複数の URL をまとめて開く(Finder で複数選択された画像を 1 冊として渡す・ドラッグする本の束など)。開けたものだけを持つ。
    static func beginAccess(_ urls: [URL]) -> AccessScope {
        AccessScope(urls)
    }

    /// 窓口の読み手(`openForReading`)を受け取れず、場所(URL)でしか開けない枠組みへ渡す URL(計画の表 3 の frameworkURL)。
    ///
    /// 使ってよいのは PDFKit の `PDFDocument`(PDF の目次と Info)・AVFoundation の `AVURLAsset`・QuickLook のサムネイル・
    /// NSWorkspace のファイルのアイコンだけ(計画の表 1 の 8。書庫のパッケージ・CoreGraphics・ImageIO は読み手を受け取れるので使わない)。
    /// 返すのは元の URL のままで、写しは作らない。値が生きている間、許可のスコープを握る(スコープ付きでない素の URL なら何もしない)。
    /// ファイルに触らないので取っ手は要らない ―― 枠組みが読むのは、渡した先(FileSystem の上・枠組み自身のスレッド)。
    static func frameworkURL(for url: URL) -> FrameworkFileURL {
        FrameworkFileURL(url: url, scope: AccessScope([url]))
    }
}

/// 枠組みへ渡す URL(`FileSystem.frameworkURL`)。枠組みが読み終えるまで持っておく。
nonisolated final class FrameworkFileURL: Sendable {
    let url: URL
    private let scope: AccessScope

    fileprivate init(url: URL, scope: AccessScope) {
        self.url = url
        self.scope = scope
    }

    /// 許可のスコープを握っているか(スコープ付きの URL だけ。テストが確かめる)。
    var holdsAccess: Bool { scope.isOpen }
}

/// 開いたセキュリティスコープ(`FileSystem.beginAccess`)。**解放されるか `end()` で閉じる**。
///
/// `startAccessingSecurityScopedResource()` は参照カウント式で、開いた回数だけ閉じる必要がある。Apple のドキュメントは、対になる
/// `stopAccessingSecurityScopedResource()` を呼ばないことについて「カーネルリソースを漏らす。使い果たすと、アプリはファイルシステム上の
/// 場所を自身のサンドボックスへ追加する能力そのものを失う」と明記している。以前は開いたきりの所が何度も見つかったので、閉じるのを
/// 値の寿命に結んだ。**同じ関数の中で使い終えるときは `defer { scope.end() }` と書く**(使われない局所の値は、最適化で関数の終わりより
/// 前に解放されうる)。
nonisolated final class AccessScope: Sendable {
    /// 開けた URL(閉じたら空)。閉じるのは**開いたのと同じ URL オブジェクト**へ。
    private let opened: Mutex<[URL]>

    fileprivate init(_ urls: [URL]) {
        opened = Mutex(urls.filter { $0.startAccessingSecurityScopedResource() })
    }

    deinit { end() }

    /// 開けた URL があるか(閉じた後は false)。
    var isOpen: Bool { opened.withLock { !$0.isEmpty } }

    /// 開けた URL(閉じた後は空)。
    var urls: [URL] { opened.withLock { $0 } }

    /// 閉じる(2 回目からは何もしない)。
    func end() {
        let urls = opened.withLock { urls in
            defer { urls = [] }
            return urls
        }
        urls.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    /// 別のウインドウ/タブへ渡してから、そちらが自分でスコープを開くまでの間だけ開いておく(以前の `SecurityScopedHandoff`)。
    ///
    /// 履歴・コレクション・ブックマーク一覧から本を開く経路では、`openWindow(id:value:)` で新しいウインドウ/タブに渡すと、
    /// そのウインドウの `BookOpening.open(url:)`(自前でスコープを開く)が走るのは**次以降のランループ**になる。その間開いておく。
    /// 受け取り側が実際に開いた瞬間を知る手立てがない(SwiftUI がウインドウを作り、その中の ContentView/AppState が動き出すまでに
    /// 何段階か挟まる)ので、渡し終わった合図ではなく**十分に長い一定時間**で閉じる。参照カウント式なので、受け取り側が開いた後に
    /// こちらが閉じてもアクセスは途切れず、受け取り側が現れなかった場合(ウインドウの生成に失敗した等)も含めて必ず収支が合う。
    /// 複数の URL は 1 本の Task で閉じる(URL ごとに Task を作ると、数百枚の選択で数百本が猶予の間生き残る)。
    ///
    /// - Parameter delay: 猶予。テストは `.zero` を渡して返る Task を待つ(時間で待たない ―― docs/13 の段階 2)。
    /// - Returns: 閉じる Task。開けた URL が 1 つも無ければ nil(Task を作らない)。アプリ側は使わない。
    @discardableResult
    func handOff(releaseAfter delay: Duration = AccessScope.handOffDelay) -> Task<Void, Never>? {
        guard isOpen else { return nil }
        return Task {
            try? await Task.sleep(for: delay)
            self.end()
        }
    }

    /// 受け取り側が自分のアクセスを開くまでの猶予。ウインドウの出現を待つ各所のポーリング(25ms × 20 回 = 0.5 秒)より
    /// ずっと長く取る。
    static let handOffDelay: Duration = .seconds(10)
}

// MARK: - Finder のエイリアス(中身はブックマーク。解くのはこの窓口だけ ―― COD-111)

nonisolated extension FileAccess {
    /// Finder のエイリアス `url` に**記録されたパス**(解かずに読む ―― エイリアスのファイルを読むだけで、先には触らない)。
    /// エイリアスでない・読めなければ nil。
    func aliasRecordedPath(_ url: URL) -> String? {
        guard let data = try? URL.bookmarkData(withContentsOf: url) else { return nil }
        return FileSystem.bookmarkRecordedPath(data)
    }

    /// Finder のエイリアス `url` を解く(同じボリュームの中をファイル ID で追う)。エイリアスのブックマークにスコープは無いので、
    /// 許可は付かない。オプションは今までと同じ 2 通り ―― 利用者が開くとき(`.userOpen`)は画面を出さないだけ(繋がっていない
    /// ボリュームへは繋ぎに行く。Finder と同じ)、裏(`.background`・`.diagnosis`)は繋ぎにも行かない。
    func resolveAlias(_ url: URL, purpose: BookmarkPurpose) throws -> URL {
        let data = try URL.bookmarkData(withContentsOf: url)
        let options: URL.BookmarkResolutionOptions = purpose == .userOpen ? [.withoutUI] : [.withoutUI, .withoutMounting]
        var isStale = false
        return try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &isStale)
    }
}
