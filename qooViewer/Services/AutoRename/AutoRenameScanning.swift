import Foundation

/// 対象フォルダがいま使えるか(docs/plans/auto-rename-study.md §6)。**保存しない**(実行役が毎回見る)。
nonisolated enum AutoRenameTargetAvailability: Equatable, Sendable {
    case available
    /// よく使う項目から外された(§6.2 の決定: 状態は変えず止め、よく使う項目に戻されたら再開)。
    case outsideFavorites
    /// ボリュームが繋がっていない、または同じ場所に**別の**ボリュームが繋がっている(UUID が違う)。削除扱いにしない。
    case volumeNotConnected
    /// ネットワーク上(§6.1。対象にできない。後から同じパスに共有がマウントされた場合)。
    case networkVolume
    /// 読み書きの許可が無い(`FolderAccessStore` が覆っていない・`EPERM` / `EACCES`)。
    case noAccess
    /// ボリュームは繋がっているのにフォルダが無い(`ENOENT` / フォルダでない)。**これだけが自動で OFF にする理由**。
    case missing
}

nonisolated enum AutoRenameTargetProbe {
    struct Input: Sendable {
        var path: String
        var volumeUUID: String?
        var isUnderFavorite: Bool
        var hasAccess: Bool
    }

    /// **ブロッキングする**(lstat・ボリュームの UUID の問い合わせ)ので `FileSystem` の上で呼ぶ。
    ///
    /// 見る順番に意味がある: 消えていないのに消えたと判定しないよう、ボリュームの接続(UUID の一致まで)を確かめてから、はじめて
    /// フォルダの有無を見る(§6.2)。順番とフォルダの有無は窓口 C(`ItemStatus.judgeFolder`。同期フォルダ・自動登録フォルダの欄と同じ口。
    /// 2026-12-17 ―― 以前はここが自分で持っていた)。よく使う項目・ネットワーク・読み書きの許可は自動リネームの決まりとしてここで足し、
    /// ブックマークは渡さない(渡すと、動いた対象フォルダを「無い」で OFF にしなくなる ―― §6.2 の今の振る舞い)。
    static func availability(_ input: Input, mounts: VolumeTable, access: borrowing FileAccess) -> AutoRenameTargetAvailability {
        guard input.isUnderFavorite else { return .outsideFavorites }
        // ネットワークかは、繋がっているかより先に見ても答えは変わらない(繋がっていないボリュームの下はネットワークのマウントに当たらない)。
        if mounts.volume(containing: input.path)?.location == .network { return .networkVolume }
        // リンクそのものを見る(以前の lstat。フォルダへのリンクはフォルダでない)。
        switch ItemStatus.judgeFolder(
            atPath: input.path, recordedVolume: input.volumeUUID, hasAccess: input.hasAccess, bookmark: nil, followsLink: false,
            volumes: .init(mounts: mounts), access: access
        ) {
        case .present: break
        case .absent: return .missing
        case .volumeNotConnected: return .volumeNotConnected
        case .inTrash, .notResponding, .noPermission, .undetermined: return .noAccess
        }
        // 読めて書けて入れるか(以前の access(2) の R_OK | W_OK | X_OK。窓口の info の accessibility も access(2)、リンクを辿る)。
        guard let info = try? access.info(URL(filePath: input.path, directoryHint: .isDirectory), followingLinks: true, [.accessibility]).get(),
              info.isReadable == true, info.isWritable == true, info.isTraversable == true
        else { return .noAccess }
        return .available
    }
}

/// 走査 1 回ぶんの「どの規則をどのフォルダに掛けるか」。メインアクターで組み、値のまま `FileSystem` へ渡す。
nonisolated struct AutoRenamePlan: Sendable, Equatable {
    struct Rule: Sendable, Equatable {
        let id: UUID
        let name: String
        let text: AutoRename.RuleText
    }

    struct Target: Sendable, Equatable {
        let id: UUID
        /// `rules` の添字(規則の一覧の並び)。
        let ruleIndex: Int
        let path: String
        let includesSubfolders: Bool
    }

    /// 規則の一覧の並びどおり。
    let rules: [Rule]
    let targets: [Target]
    /// 実行ログから元の名前に戻した項目(AutoRenameStore.excludedPaths)。名前を変えない。
    var excludedPaths: Set<String> = []

    init(rules: [Rule], targets: [Target], excludedPaths: Set<String> = []) {
        self.rules = rules
        self.targets = targets
        self.excludedPaths = excludedPaths
    }

    var isEmpty: Bool { targets.isEmpty }

    /// `folder` の直下の項目に掛ける規則(一覧の並び)。
    func ruleIndices(forFolder folder: String) -> [Int] {
        let folder = PlaceKey.spelling(of: folder)
        let indices = Set(targets.filter {
            folder == $0.path || ($0.includesSubfolders && PlaceKey.path(folder, isAtOrUnder: $0.path))
        }.map(\.ruleIndex))
        return indices.sorted()
    }

    /// `folder` の中へ降りるか(その下に掛ける規則が 1 つでもありうる)。
    func shouldDescend(into folder: String) -> Bool {
        let folder = PlaceKey.spelling(of: folder)
        return targets.contains {
            ($0.includesSubfolders && PlaceKey.path(folder, isAtOrUnder: $0.path))
                || ($0.path != folder && PlaceKey.path($0.path, isAtOrUnder: folder))
        }
    }

    /// `folder` がどれかの対象に関わるか(対象の中、または対象を中に持つ)。FSEvents のパスの振り分けに使う。
    func isRelevant(folder: String) -> Bool {
        !ruleIndices(forFolder: folder).isEmpty || shouldDescend(into: folder)
    }

    /// 走査の出発点。ほかの対象の配下にある対象は、祖先から降りれば必ず届くので外す(`shouldDescend` が対象の祖先を通す)。
    var roots: [String] {
        let paths = Set(targets.map(\.path)).sorted { $0.count < $1.count }
        var kept: [String] = []
        for path in paths where !kept.contains(where: { PlaceKey.path(path, isAtOrUnder: $0) }) {
            kept.append(path)
        }
        return kept
    }
}

/// フォルダを読んで、名前を変える候補を決める(**ブロッキングする**。`FileSystem` の上で呼ぶ)。ファイルの名前はまだ変えない。
nonisolated enum AutoRenameScanner {
    struct Candidate: Sendable, Equatable {
        let folder: String
        let name: String
        let isDirectory: Bool
        let newName: String
        let ruleNames: [String]
        /// 書き終わりの判定のための様子(`takesSnapshots` のときだけ)。読めなければ nil。
        let snapshot: AutoRename.ItemSnapshot?

        var path: String { folder + "/" + name }
    }

    struct Skip: Sendable, Equatable {
        let folder: String
        let name: String
        let reason: AutoRename.SkipReason
        let ruleNames: [String]

        var path: String { folder + "/" + name }
    }

    struct Result: Sendable, Equatable {
        /// 深いフォルダが先(中身の名前を変えてから、フォルダの名前を変える)。
        var candidates: [Candidate] = []
        var skips: [Skip] = []
        /// ビューアで開いている本(またはそれを含むフォルダ)なので見送ったものがあったフォルダ。閉じた後に見直す。
        var foldersWithItemsInUse: Set<String> = []
    }

    /// - Parameters:
    ///   - recursive: 配下へ降りるか(`plan.shouldDescend` が通すフォルダだけ)。false なら `folder` の直下だけ。
    ///   - inUsePaths: ビューアで開いている本のパス。それ自身・それを中に持つ項目・その中の項目の名前は変えない(`FileItems.overlaps`)。
    ///   - isProtected: macOS が要るフォルダか(`FileItems.isProtectedLocation`)。当たる項目の名前は変えない(テストが差し替える ――
    ///     本物の判定は実際のホームのパスなので、一時フォルダでは当たらない)。
    static func examine(
        folder: String, recursive: Bool, plan: AutoRenamePlan, inUsePaths: [String] = [], takesSnapshots: Bool,
        isRegistered: @escaping (String) -> Bool = BulkRename.isRegisteredExtension,
        isProtected: (String) -> Bool = FileItems.isProtectedLocation(path:), access: borrowing FileAccess
    ) -> Result {
        var result = Result()
        var visited = 0
        // 開いている本との照合は、ファイルブラウザ・「元の名前に戻す」と同じ鍵(大文字小文字を畳む `PlaceKey.Candidate`)
        // で比べる(2026-10-04 のレビューの R3-4。以前は綴りどおりで、よく使う項目を別の綴り(`~/books`)で登録すると、ディスクの綴り
        // (`~/Books/…`)で開いている本を候補にしえた)。先に畳んでおく(項目ごとに畳み直さない)。
        visit(
            PlaceKey.spelling(of: folder), recursive: recursive, plan: plan,
            inUseKeys: inUsePaths.map { PlaceKey.Candidate(path: $0) },
            takesSnapshots: takesSnapshots, isRegistered: isRegistered, isProtected: isProtected, result: &result, visited: &visited,
            access: access
        )
        return result
    }

    /// 1 回の走査で読むフォルダの上限(記号リンクは辿らないので輪にはならないが、巨大な木で止まらなくならないように)。
    static let maxFoldersPerExamination = 100_000

    /// 1 つのフォルダの読み(`visit`)。配下のフォルダを全部見終えてから、このフォルダの項目を決める。
    private struct VisitFrame {
        let folder: String
        let ruleIndices: [Int]
        let existing: Set<String>
        let subfolders: [String]
        let items: [(name: String, isDirectory: Bool)]
        var nextSubfolder = 0
    }

    /// `folder` から下を、**配下のフォルダを先に**(名前の順に)、その後でフォルダ自身の項目を決める。
    ///
    /// **再帰しない**(2026-10-25 のハング・クラッシュの監査 A3-3)。以前は 1 段ごとに自分を呼び直していて、短い名前の深い木
    /// (`opendir` の PATH_MAX で約 500 段)で FileSystem のスレッドのスタック(512KB)を使い切りえた。ほかの木の走査(`liftWriteProtection`・
    /// `firstUnremovableFolder`)と同じく、明示の積み上げで辿る。辿る順と決める順は再帰のときと同じ。
    private static func visit(
        _ folder: String, recursive: Bool, plan: AutoRenamePlan, inUseKeys: [PlaceKey.Candidate], takesSnapshots: Bool,
        isRegistered: @escaping (String) -> Bool, isProtected: (String) -> Bool, result: inout Result, visited: inout Int,
        access: borrowing FileAccess
    ) {
        func enter(_ folder: String, access: borrowing FileAccess) -> VisitFrame? {
            // 名前は付属の項目(`._*`)も含めてディスクにあるとおり(衝突の判定に使う)。
            let everything = ListOptions(includesHidden: true, includesSystemCompanions: true)
            guard visited < maxFoldersPerExamination, !Cancellation.isRequestedInCurrentScope,
                  let listed = try? access.list(URL(filePath: folder, directoryHint: .isDirectory), everything, [.kind, .flags])
            else { return nil }
            let names = listed.map(\.name)
            visited += 1
            let ruleIndices = plan.ruleIndices(forFolder: folder)
            var subfolders: [String] = []
            var items: [(name: String, isDirectory: Bool)] = []
            for item in listed {
                let name = item.name
                // 隠し項目(ドットで始まる名前。qooViewer の作業用の `.qooViewer-*` もここで外れる)は扱わない。
                guard !name.hasPrefix(".") else { continue }
                let path = folder + "/" + name
                // 読めなかった項目(フラグが無い)・記号リンク・UF_HIDDEN は扱わない。
                guard let flags = item.info.flags, item.info.kind != .symbolicLink, !flags.contains(.hidden) else { continue }
                var isDirectory = item.info.kind == .folder
                if isDirectory, isPackage(path, access: access) {
                    // パッケージ(.app など)は 1 つのファイルとして扱い、中へ降りない(ファイルブラウザの一覧と同じ)。
                    isDirectory = false
                } else if isDirectory, recursive, plan.shouldDescend(into: path) {
                    subfolders.append(path)
                }
                if !ruleIndices.isEmpty, !plan.excludedPaths.contains(path) { items.append((name, isDirectory)) }
            }
            return VisitFrame(
                folder: folder, ruleIndices: ruleIndices, existing: Set(names),
                subfolders: recursive ? subfolders.sorted() : [], items: items
            )
        }

        guard let root = enter(folder, access: access) else { return }
        var stack = [root]
        while var frame = stack.popLast() {
            if frame.nextSubfolder < frame.subfolders.count {
                let subfolder = frame.subfolders[frame.nextSubfolder]
                frame.nextSubfolder += 1
                stack.append(frame)
                if let child = enter(subfolder, access: access) { stack.append(child) }
                continue
            }
            decideItems(
                in: frame, plan: plan, inUseKeys: inUseKeys, takesSnapshots: takesSnapshots,
                isRegistered: isRegistered, isProtected: isProtected, result: &result, access: access
            )
        }
    }

    /// 1 つのフォルダの項目の新しい名前を決める(`visit`。配下のフォルダを見終えた後)。
    private static func decideItems(
        in frame: VisitFrame, plan: AutoRenamePlan, inUseKeys: [PlaceKey.Candidate], takesSnapshots: Bool,
        isRegistered: @escaping (String) -> Bool, isProtected: (String) -> Bool, result: inout Result, access: borrowing FileAccess
    ) {
        let folder = frame.folder
        guard !frame.ruleIndices.isEmpty else { return }
        var existing = frame.existing
        let rules = frame.ruleIndices.map { plan.rules[$0] }
        let texts = rules.map(\.text)
        for item in frame.items.sorted(by: { $0.name < $1.name }) {
            let applicable = rules.filter { !item.isDirectory || $0.text.appliesToFolders }
            let decision = AutoRename.decide(
                name: item.name, isDirectory: item.isDirectory, rules: texts, existingNames: existing, isRegistered: isRegistered
            )
            switch decision {
            case .unchanged:
                continue
            case .skipped(let reason):
                result.skips.append(Skip(folder: folder, name: item.name, reason: reason, ruleNames: applicable.map(\.name)))
            case .rename(let newName):
                let path = folder + "/" + item.name
                // macOS が要るフォルダ(ホームを対象にしたときの `Movies` など)は変えない(2026-10-04 のレビュー R3-2。ファイルブラウザの
                // 名前の変更は FBA-11 から断っていたが、自動の改名は素通りだった ―― よく使う項目そのものも対象にできるので、ホームを
                // 対象にすると規則がホームの標準のフォルダの名前を変えた)。見送りとしては残さない(規則の誤りではなく、毎回同じ)。
                if isProtected(path) { continue }
                // 開いている本そのもの・それを中に持つ項目・開いている本の中の項目(フォルダの本のページ)は変えない。規則は
                // 「元の名前に戻す」・ファイルブラウザと同じ `FileItems.overlaps`(2026-12-18。以前ここだけ「中に持つ」向きしか見ず、
                // 開いているフォルダの本のページの名前を変えた)。
                if FileItems.overlaps(PlaceKey.Candidate(path: path), anyOf: inUseKeys) {
                    result.foldersWithItemsInUse.insert(folder)
                    continue
                }
                let snapshot = takesSnapshots
                    ? AutoRenameFileSystem.snapshot(of: access.fileURL(path: path), isDirectory: item.isDirectory, access: access) : nil
                result.candidates.append(Candidate(
                    folder: folder, name: item.name, isDirectory: item.isDirectory, newName: newName,
                    ruleNames: applicable.map(\.name), snapshot: snapshot
                ))
                // 後の項目の衝突の判定に、この名前が埋まる予定を入れる(元の名前はまだ空かないものとして残す)。
                existing.insert(newName)
            }
        }
    }

    private static func isPackage(_ path: String, access: borrowing FileAccess) -> Bool {
        (try? access.info(URL(fileURLWithPath: path, isDirectory: true), followingLinks: false, [.package]).get())?.isPackage ?? false
    }
}

extension AutoRename.SkipReason {
    /// 実行ログと確認の一覧に出す理由。
    nonisolated func message(locale: Locale) -> String {
        switch self {
        case .wouldKeepChanging:
            return String(localized: "Applying the rules again would change the name again, so it was left as it is.", language: locale)
        case .invalidName(_, let problem):
            switch problem {
            case .leadingDot:
                return String(localized: "The new name would begin with a dot “.”.", language: locale)
            case .invalid(let failure):
                return failure.localizedDescription
            }
        case .avoidedNameWouldKeepChanging:
            return String(
                localized: "An item with the new name already exists, and the rules would change the numbered name again.",
                language: locale
            )
        }
    }

    nonisolated var result: String {
        switch self {
        case .wouldKeepChanging(let result), .invalidName(let result, _), .avoidedNameWouldKeepChanging(let result): result
        }
    }
}
