import Foundation

/// 記号リンク・Finder のエイリアスの**先**を決める(2026-09-29。docs/15「記号リンクとエイリアスの先」)。
///
/// 使う側は 2 つ:
/// - **裏の仕事**(アイコン・中の絵・クイックルック・一覧の先の控え `FileBrowserState.linkTargets`): `background…`。
///   触ってよい場所(ネットワーク越し・繋がっていないボリューム・TCC の保護下でない。`DirectoryProbe.mayReadUnentered`)だけを、
///   **段ごとに確かめてから** lstat する。断られたら nil。
/// - **利用者の操作**(開く・新規タブ・コレクション・展開・このアプリケーションで開く): `opening…`。Finder と同じくどこへでも行く
///   (エイリアスの解決はマウントもする。ダイアログは出さない)。
///
/// ■ 先の決め方(2026-09-29 実測)
/// `NSWorkspace.icon(forFile:)` や `QLPreviewPanel` にリンクの URL を渡しても先は解かれない(エイリアスは先がフォルダ・アプリのときしか
/// 解かれず、先がファイルなら白紙)。そこでどちらも**先のパスを自分で、先に触らずに**決める ―― 記号リンクは `readlink` の字面を解き
/// (`symbolicLinkTarget`。`standardizingPath` は `..` を実体で解こうとして先に触る)、エイリアスはブックマークデータに記録されたパスを
/// 読む(`URL.resourceValues(forKeys:fromBookmarkData:)`)。記録されたパスに何も無いときだけブックマークを解く(同じボリュームの中を
/// ファイル ID で追う。`BookmarkResolution` は使わない: あれはアプリが保存したセキュリティスコープ付きのブックマーク用で、エイリアス
/// ファイルのブックマークにスコープは無い)。そのパスを**段ごとに** `mayRead` で確かめてから lstat し、途中の記号リンクも追う
/// (`followSymbolicLinks`。字面だけで判断すると `~/nas → /Volumes/NAS` のようなローカルの記号リンクを経由する先を「ローカル」と
/// 読み違え、`icon(forFile:)` が応答しない共有で 30 秒待った ―― レビュー 2026-09-29)。先がさらにエイリアスのファイルなら追う
/// (`maxAliasHops` 段まで。輪は諦める)。
///
/// **FileIO の上で呼ぶ**(リンク自身と、先の各段の lstat。`opening…` は応答しない共有で待ちうる ―― 利用者の操作なので構わないが、
/// メインでは呼ばない)。
nonisolated enum FileBrowserLinkResolver {
    /// 先と、その項目として扱うのに要る属性(先の stat 1 回)。
    /// `Equatable` は控えが変わったかを見るため(FileBrowserState.linkTargetsRevision)。
    struct Target: Sendable, Equatable {
        let url: URL
        /// 先が在るか(無ければ種類も絵も無い。開く側は「見つからない」として鳴らす)。
        let exists: Bool
        let isDirectory: Bool
        let isPackage: Bool
        /// 先がさらにエイリアスのファイルか。`target(of:)` はエイリアスの鎖を追い切れなければ nil を返すので、ここは通常 false
        /// (`entry` の形を一覧の行と揃えるために持つ)。
        let isAliasFile: Bool
        let fileSize: Int64?
        let modificationDate: Date?

        /// 先の項目の行(一覧の `FileBrowserListing.makeEntry` と同じ形。種類の説明は要らないので nil)。
        var entry: FileBrowserEntry {
            FileBrowserEntry(
                url: url, displayName: url.lastPathComponent, isDirectory: isDirectory, isPackage: isPackage,
                isSymbolicLink: false, isVolume: false, fileSize: fileSize, typeDescription: nil, creationDate: nil,
                modificationDate: modificationDate, isHidden: false, isAliasFile: isAliasFile
            )
        }
    }

    static let maxAliasHops = 8

    /// 先を決めた結果。**場所の規則で断った**(`refused`: 後で共有が繋がる・利用者がその場所に入れば決まる)と、**決められない**
    /// (`unresolvable`: 壊れたエイリアス・記号リンクの輪・読めないリンク。項目が変わらなければ何度やっても同じ)を区別する ――
    /// リストのアイコンは前者だけをボリュームの着脱まで覚える(`FileBrowserListSystemIcons.refused`。レビュー 2026-09-29: 区別せずに
    /// 覚えると、先が一時的に無いエイリアスがこの起動の間ずっと種類のアイコンのままになった)。
    enum Outcome: Sendable, Equatable {
        case target(URL)
        case refused
        case unresolvable

        var target: URL? {
            if case .target(let url) = self { return url }
            return nil
        }
    }

    // MARK: - 裏の仕事(触ってよい場所だけ)

    /// 記号リンク・エイリアス `url` の先。触ってよい場所(型コメント)を段ごとに確かめながら追い、途中で断れば nil(`backgroundOutcome`
    /// の `.target` だけ)。
    /// - Parameter currentFolder: 利用者が見ているフォルダ。先がデスクトップ・書類・ダウンロードの中なら、同じ場所の中を
    ///   見ているときだけ読む(フォルダの絵と同じ規則)。
    static func backgroundTarget(
        of url: URL, currentFolder: URL?, mountTable: MountTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> URL? {
        backgroundOutcome(
            of: url, currentFolder: currentFolder, mountTable: mountTable,
            protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes
        ).target
    }

    /// `backgroundTarget` の、断ったのと決められなかったのを区別する版(`Outcome`)。
    static func backgroundOutcome(
        of url: URL, currentFolder: URL?, mountTable: MountTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> Outcome {
        target(of: url, bookmarkOptions: [.withoutUI, .withoutMounting]) { target in
            // ネットワーク越し・繋がっていないボリューム(`/Volumes/<名前>` が表に無い。触ると自動マウントや 30 秒の待ちになりうる)・
            // TCC の保護下(見ている場所と同じデスクトップ等の中を除く)は断る。**触らずに**決める。
            !mountTable.isOnAnUnmountedVolume(target)
                && DirectoryProbe.mayReadUnentered(
                    target, from: currentFolder, mountTable: mountTable,
                    prefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes
                )
        }
    }

    /// `backgroundTarget` に先の stat 1 回を足したもの。
    static func backgroundTargetInfo(
        of url: URL, currentFolder: URL?, mountTable: MountTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> Target? {
        if case .target(let info) = backgroundInfo(
            of: url, currentFolder: currentFolder, mountTable: mountTable,
            protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes
        ) { return info }
        return nil
    }

    /// `backgroundTargetInfo` の、断ったのと決められなかったのを区別する版(`Outcome` と同じ区別。`FileBrowserThumbnailProvider` が
    /// 断られたリンクを覚えるのに使う)。
    enum InfoOutcome: Sendable {
        case target(Target)
        case refused
        case unresolvable
    }

    static func backgroundInfo(
        of url: URL, currentFolder: URL?, mountTable: MountTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> InfoOutcome {
        switch backgroundOutcome(
            of: url, currentFolder: currentFolder, mountTable: mountTable,
            protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes
        ) {
        case .target(let target): .target(info(of: target))
        case .refused: .refused
        case .unresolvable: .unresolvable
        }
    }

    // MARK: - 利用者の操作(どこへでも)

    /// 記号リンク・エイリアス `url` の先。場所は選ばない(Finder と同じ)。記号リンク・エイリアスでなければ nil。
    static func openingTarget(of url: URL) -> URL? {
        target(of: url, bookmarkOptions: [.withoutUI]) { _ in true }.target
    }

    /// `openingTarget` に先の stat 1 回を足したもの。
    static func openingTargetInfo(of url: URL) -> Target? {
        openingTarget(of: url).map(info(of:))
    }

    // MARK: - 下請け

    private static func info(of target: URL) -> Target {
        let values = try? target.resourceValues(forKeys: [
            .isDirectoryKey, .isPackageKey, .isAliasFileKey, .isSymbolicLinkKey, .totalFileSizeKey, .fileSizeKey,
            .contentModificationDateKey,
        ])
        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        return Target(
            url: target, exists: values != nil, isDirectory: isDirectory, isPackage: isPackage,
            isAliasFile: values?.isAliasFile == true && values?.isSymbolicLink != true,
            fileSize: isDirectory && !isPackage ? nil : (values?.totalFileSize ?? values?.fileSize).map(Int64.init),
            modificationDate: values?.contentModificationDate
        )
    }

    /// 先がさらにエイリアスのファイルなら追う(記号リンクは `followSymbolicLinks` が解く)。鎖を追い切れなければ `.unresolvable`。
    private static func target(
        of url: URL, bookmarkOptions: URL.BookmarkResolutionOptions, mayRead: (URL) -> Bool
    ) -> Outcome {
        var current = url
        for _ in 0..<maxAliasHops {
            let once = targetOnce(of: current, bookmarkOptions: bookmarkOptions, mayRead: mayRead)
            guard case .target(let target) = once else { return once }
            // 触ってよい先(mayRead 済み)の stat 1 回。
            let values = try? target.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
            guard values?.isAliasFile == true, values?.isSymbolicLink != true else { return .target(target) }
            current = target
        }
        return .unresolvable
    }

    private static func targetOnce(
        of url: URL, bookmarkOptions: URL.BookmarkResolutionOptions, mayRead: (URL) -> Bool
    ) -> Outcome {
        if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            return followSymbolicLinks(symbolicLinkTarget(destination, linkAt: url), mayRead: mayRead)
        }
        guard let data = try? URL.bookmarkData(withContentsOf: url),
              let recorded = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
        else { return .unresolvable }
        let recordedOutcome = followSymbolicLinks(URL(filePath: recorded), mayRead: mayRead)
        guard case .target(let recordedTarget) = recordedOutcome else { return recordedOutcome }
        if FileManager.default.fileExists(atPath: recordedTarget.path) { return .target(recordedTarget) }
        var isStale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: data, options: bookmarkOptions, relativeTo: nil, bookmarkDataIsStale: &isStale
        ) else { return .unresolvable }
        return followSymbolicLinks(resolved, mayRead: mayRead)
    }

    /// `path` の各段を、`mayRead` で確かめてから lstat し、記号リンクなら先(字面)に差し替えて先頭からやり直す。
    /// 記号リンクの無い絶対パスになったら `.target`。無い段に着いたら残りは字面のまま(先が無いのは呼ぶ側が見る)。
    /// 途中で `mayRead` が断れば `.refused`、`maxHops` を超える(ループ)・読めない記号リンクなら `.unresolvable`。**FileIO の上で呼ぶ**。
    static func followSymbolicLinks(_ path: URL, mayRead: (URL) -> Bool, maxHops: Int = 32) -> Outcome {
        walk(path, mayRead: mayRead, maxHops: maxHops).outcome
    }

    /// `followSymbolicLinks` と同じく辿る。`mayRead` が断った段で止まったときは、**そこまで解いたパス**(断った段から先は字面のまま)を
    /// 返す ―― 共有のボリュームを指す記号リンクの下なら、共有のボリュームのパス。共有の段には触らない。辿れない(ループ・読めない
    /// リンク)なら nil。自動登録フォルダを実体のパスで書くとき(`CollectionStore.AutoFolder`)に使う。**FileIO の上で呼ぶ**。
    static func followSymbolicLinksAsFarAsAllowed(_ path: URL, mayRead: (URL) -> Bool, maxHops: Int = 32) -> URL? {
        let walked = walk(path, mayRead: mayRead, maxHops: maxHops)
        return walked.outcome == .unresolvable ? nil : walked.reached
    }

    /// 辿った結果と、止まった時点のパス(`.target` ならその先、`.refused` なら断った段まで解いたパス)。
    ///
    /// この型の中で URL は `URL(filePath:)` で作る(2026-12-06 のブランチのレビュー)。`URL(fileURLWithPath:)` は向き(`isDirectory:`)を
    /// 渡さないとパスを stat するので、`mayRead` が断る前に共有の段へ触り、応答しない共有で FileIO のスレッドが止まった。
    private static func walk(_ path: URL, mayRead: (URL) -> Bool, maxHops: Int) -> (outcome: Outcome, reached: URL) {
        var components = lexicalComponents(of: path.path)
        func current() -> URL { URL(filePath: "/" + components.joined(separator: "/")) }
        var hops = 0
        var index = 0
        while index < components.count {
            let prefix = URL(filePath: "/" + components[0...index].joined(separator: "/"))
            guard mayRead(prefix) else { return (.refused, current()) }
            var status = stat()
            guard lstat(prefix.path, &status) == 0 else { break }
            if status.st_mode & S_IFMT == S_IFLNK {
                hops += 1
                guard hops <= maxHops,
                      let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: prefix.path)
                else { return (.unresolvable, current()) }
                let replaced = lexicalComponents(of: symbolicLinkTarget(destination, linkAt: prefix).path)
                components = replaced + components[(index + 1)...]
                index = 0
                continue
            }
            index += 1
        }
        // 無い段で止まった残りも含めて、最後のパス全体をもう一度確かめる(呼ぶ側はこのパスを stat する)。読んでよいと分かった後だけ、
        // 向き(フォルダか)の入った URL にする(呼ぶ側・テストは URL をそのまま比べる。ここで stat してよいのは `mayRead` が通した後)。
        let target = current()
        guard mayRead(target) else { return (.refused, target) }
        let readable = URL(fileURLWithPath: target.path)
        return (.target(readable), readable)
    }

    /// `readlink` の値を絶対パスにする。相対ならリンクのあるフォルダから。`.`・`..` は**字面で**畳む(型コメント)。
    static func symbolicLinkTarget(_ destination: String, linkAt link: URL) -> URL {
        let absolute = destination.hasPrefix("/")
            ? destination
            : link.deletingLastPathComponent().path + "/" + destination
        return URL(filePath: "/" + lexicalComponents(of: absolute).joined(separator: "/"))
    }

    /// パスの段(`.`・`..` を字面で畳んだもの)。
    private static func lexicalComponents(of path: String) -> [String] {
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": _ = components.popLast()
            default: components.append(String(component))
            }
        }
        return components
    }
}
