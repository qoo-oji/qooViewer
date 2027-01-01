import Foundation
import Synchronization

/// **ファイルブラウザのファイル操作はすべてここを通る**(改善要望7 段階 2、2026-09-13。
/// qooLibrary の `FileItems` を、qooViewer の計画 §2.3 に合わせて写したもの)。
///
/// ■ 状態を持たない actor
/// 各メソッドの本体は「段取り」だけで、ブロッキングする仕事は
/// **必ず `FileSystem.run` の中**で、ファイルシステムの窓口の口(`FileAccess` の move・remove・copyItem・setInfo・info・list ほか)だけで行う
/// (段 6、2026-12-18: この型は窓口の外の共通部品。errno を見る手順 ―― 排他の改名・一過性の削除失敗の試し直し・写す本体 ―― は窓口の中)(`FileSystem` の型コメント: 協調プールを塞ぐとアプリの async 処理が
/// 全部止まる)。`FileSystem.run` は呼び出し元を必ず中断させるので、I/O のあいだこの actor も
/// 手放される。状態を 1 つも持たないので手放しても正しさは損なわれず、**1 件のハング(応答しない共有)が
/// 他の操作を巻き添えにしない**。代わりに同時に走る操作が交錯しうるが、`RENAME_EXCL` / `COPYFILE_EXCL` が
/// 「取りこぼした衝突で健康なファイルを書き潰す」ことを構造的に防ぐので、最悪でも EEXIST で済む。
///
/// 見分け方: `@Sendable` なクロージャ(FileSystem.run の中)から呼べるのは static / nonisolated だけなので、
/// **この型の static メンバは「ブロッキング側」、素のメソッドは「段取り側」**と読める。
///
/// ■ 決めごとの出典
/// 実測の根拠はすべて qooLibrary(.claude/plans/file-browser-study.md §4.2 の表)。個々の理由は各所のコメント。
actor FileItems {
    let environment: FileOperationEnvironment
    /// false で必ず実コピーにする。**テストのための逃げ道**(進捗・中止・元の検証は、クローンできない
    /// 経路でしか通らない)。本番は既定のまま。
    private let allowsCloning: Bool
    /// 変えたことの知らせ先(`FileSystemChange` の型コメント)。**操作が済むたびに、済んだ分だけ**を渡す(一部だけ済んだ操作も)。
    /// 書き換えない値なので「状態を持たない」は変わらない。アプリの `shared` だけが `FileSystemChangeCenter.shared` へ繋ぎ、
    /// テストの作るインスタンスは繋がない(nil)。
    private let changeObserver: (@Sendable (FileSystemChange) -> Void)?
    /// `reportingOnce` の中なら、変えたことを溜める先。
    @TaskLocal private static var collectedChanges: CollectedChanges?

    init(
        environment: FileOperationEnvironment = .live, allowsCloning: Bool = true,
        changeObserver: (@Sendable (FileSystemChange) -> Void)? = nil
    ) {
        self.environment = environment
        self.allowsCloning = allowsCloning
        self.changeObserver = changeObserver
    }

    /// 変えたことを知らせる(操作の入り口はどれもこれを通る)。
    nonisolated func report(_ change: FileSystemChange) {
        if Self.collectedChanges?.change.withLock({ $0?.merge(change) }) != nil { return }
        changeObserver?(change)
    }

    /// 1 件ずつ変える繰り返しを `body` でする。その間に変えたことは、起きた順のまま**終わりに 1 回**で知らせる(途中でやめても、済んだ分)。
    /// 受け手は知らせのたびに保存データの付け替えと一覧の読み直しをするので、件数ぶん走らせない。まとめ忘れても知らせは届く(回数が増えるだけ)。
    func reportingOnce<Value>(
        isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> Value
    ) async rethrows -> Value {
        let collected = CollectedChanges()
        defer {
            let change = collected.change.withLock { change in
                defer { change = nil }
                return change
            }
            if let change, !change.isEmpty { changeObserver?(change) }
        }
        return try await Self.$collectedChanges.withValue(collected, operation: body)
    }

    private nonisolated final class CollectedChanges: Sendable {
        /// nil はまとめ終えた(`body` の中で始めた Task が後から変えた分は、溜めずにすぐ知らせる)。
        let change = Mutex<FileSystemChange?>(FileSystemChange())
    }

    /// ゴミ箱へ送る操作の期限。UI の文脈が無いプロセスでは `NSWorkspace.recycle` の完了ハンドラが
    /// 永久に来ない(qooLibrary 実測)ので、待つのをやめられるようにする。
    nonisolated static let trashTimeout: Duration = .seconds(120)

    // MARK: - 書いて置く(新しいものを置く操作は、全部ここを通る)
    //
    // 書く場所を取って書き手に書かせる `beginPlacing` と、書けたかを確かめて本来の姿にする `finishPlacing` の 2 つだけで、コピー・別の
    // ボリュームへの移動・圧縮・展開・エイリアス・書き出し・保存が全部通る(2026-12-26。以前は操作ごとに隠しの名前・退避・確かめ・片付けを
    // 持っていて、SMB で隠しの印が残る不具合の修正が 4 か所に要った)。書く場所と片付けは `PendingItem`。

    /// `target` に置くものを `write` に書かせる。失敗・中止なら、書いたものを片付けてから投げる(中止は `CancellationError`)。
    ///
    /// 名前を取るのは書き手が作る時で、書き手はどれも、既にあれば失敗する作り方をする。先に塞がれたら、番号の付く置き方は次の番号で
    /// 書き直し、ほかは `alreadyExists`。置き換えるときは隣の「元の名前.part」に書かせ、元の項目には触らない。
    /// - Parameter moving: 書かずに動かすもの(同じボリュームの移動の「置き換える」。仮の名前は要らない)。
    nonisolated static func beginPlacing(
        _ target: URL, _ placing: Placing, moving: URL? = nil, access: borrowing FileAccess, write: (PendingItem) throws -> Void
    ) throws -> PendingItem {
        let folder = target.deletingLastPathComponent()
        var tried: Set<String> = []
        while true {
            let item: PendingItem
            switch placing {
            case .new:
                item = PendingItem(target: target)
            case .numbered(let naming):
                let name = naming { tried.contains($0) || itemExists(at: folder.appendingPathComponent($0), access: access) }
                item = PendingItem(target: folder.appendingPathComponent(name))
            case .replacing, .overwriting:
                // 置き換えるものを書く場所。`target` に何も無ければ本来の名前。
                pendingReplacement: do {
                    guard let replaced = FileIdentity.of(target, access: access) else { item = PendingItem(target: target); break pendingReplacement }
                    if let moving { item = PendingItem(target: target, url: moving, replaced: replaced); break pendingReplacement }
                    // 名前の上限は、どの形式も 255(SMB は UTF-8 のバイト、ほかは文字)。`.part` と番号の分を空ける。
                    var base = target.lastPathComponent
                    while FileOperationPreflight.nameBytesAtDestination(base) > 240 { base.removeLast() }
                    let folder = target.deletingLastPathComponent()
                    let name = FileNameValidation.nextAvailableName(for: base + ".part", isDirectory: false) {
                        itemExists(at: folder.appendingPathComponent($0), access: access)
                    }
                    let beside = folder.appendingPathComponent(name)
                    if case .overwriting = placing {
                        // 保存パネルで選んだファイル 1 つの許可では、サンドボックスが隣に作るのを EPERM で断る。ほかの失敗(書けないフォルダは EACCES)なら、
                        // 書いても置けないので始めない。
                        do {
                            try access.openForWriting(.anyPlace(beside), .createNew).close()
                            try access.remove(beside, .fileOnly)
                        } catch let error as POSIXError where error.code == .EPERM {
                            let container = try FileManager.default.url(
                                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true
                            )
                            item = PendingItem(
                                target: target, url: container.appendingPathComponent(target.lastPathComponent), replaced: replaced, container: container
                            )
                            break pendingReplacement
                        } catch {
                            throw failure(error, item: target)
                        }
                    }
                    item = PendingItem(target: target, url: beside, replaced: replaced)
                }
            }
            do {
                try write(item)
                return item
            } catch {
                let isTaken = !item.hasCreatedItems && ItemProblem(foundationError: error) == .exists
                item.discard(using: access)
                guard isTaken else { throw failure(error, item: item.target) }
                guard case .numbered = placing else { throw FileOperationError.alreadyExists(target) }
                tried.insert(item.target.lastPathComponent)
            }
        }
    }

    /// `item` に書いたものが揃っているかを確かめ、本来の姿にして受領書を返す。置けなければ、書いたものを片付けてから投げる。
    ///
    /// 置き換えるときは、**書き終えて確かめた後で**元の項目をゴミ箱へ入れ、すぐに改名する(FreeFileSync の copyFileTransactional と同じ順)。
    /// 改名できなければゴミ箱から戻す。ゴミ箱の無い場所と、書き出し・保存は `replaceItemAt`(失敗すれば元が残る)。
    nonisolated static func finishPlacing(
        _ item: PendingItem, _ placing: Placing, from source: URL, written: Written, environment: FileOperationEnvironment,
        access: borrowing FileAccess
    ) throws -> TransferReceipt {
        do {
            switch written {
            case .wholeItem:
                break
            case .file, .zip:
                try access.synchronize(item.url)
                if case .zip(let count) = written {
                    try ZipCompressor.verifyWrittenArchive(at: item.url, expectedEntryCount: count, reportingAs: item.target, access: access)
                }
                item.complete()
            }
            var trashed: URL?
            if item.replaced != nil {
                // 書き終えた `item` と、`target` に元からある項目を入れ替える。`trashed` は元の項目のゴミ箱の中の場所(ゴミ箱を使わなければ nil)。
                let target = item.target
                // 書いている間に、元の項目が別のものに変わった・その本を開いた。
                guard FileIdentity.of(target, access: access) == item.replaced else { throw FileOperationError.alreadyExists(target) }
                var unlocking = false
                var change = ItemChange.overwrite
                if case .replacing(let allowed) = placing { (unlocking, change) = (allowed, .replace) }
                if let refusal = changeRefusal(for: target, change, environment: environment, access: access) { throw refusal }
                if change == .replace, environment.hasTrash(target.deletingLastPathComponent(), access) {
                    guard unlocking || !isLocked(target, access: access) else { throw FileOperationError.itemLocked(target) }
                    let moved: URL
                    do {
                        // ロックはゴミ箱の中で掛け直す(戻したときにロックも戻る)。
                        moved = try FileSystem.liftingProtection(of: target) { try environment.trashItemSynchronously(target, access) }
                    } catch {
                        // **消さず、置き換えない**(2026-09-14 の監査 8: 以前は完全削除へ落ちて、確認なしに元を失った)。
                        throw FileOperationError.replacedItemKept(target: target, reason: failureReason(error))
                    }
                    do {
                        try moveIntoPlace(item.url, to: target, unlocking: true, access: access)
                    } catch {
                        do {
                            try moveIntoPlace(moved, to: target, unlocking: true, access: access)
                        } catch {
                            item.didPlace()
                            throw FileOperationError.replaceInterrupted(target: target, written: item.url, original: moved)
                        }
                        throw error
                    }
                    trashed = moved
                } else {
                    // 元はすぐに消える。中のロックも差し替えを途中で止めるので、先に見る。
                    let locked = lockedItems(atOrUnder: target, access: access)
                    guard locked.isEmpty || unlocking else { throw FileOperationError.itemLocked(target) }
                    try settleBeforeErasing(inVolumeOf: target, environment: environment, access: access)
                    for url in locked { setLocked(url, false, access: access) }
                    do {
                        _ = try FileSystem.liftingProtection(of: item.url) {
                            try access.move(item.url, to: target, replacing: .replaceItem(keepingAttributes: change == .overwrite))
                            return target
                        }
                    } catch {
                        for url in locked { setLocked(url, true, access: access) }
                        guard !itemExists(at: target, access: access) else { throw error }
                        // NAS・FAT では、macOS が元を「元の名前.sb-…」へ動かした後で止まり、戻せないことがある。書き終えた方まで片付けない。
                        item.didPlace()
                        try moveIntoPlace(item.url, to: target, unlocking: true, access: access)
                    }
                }
            }
            item.didPlace()
            return TransferReceipt(
                source: source, destination: item.target, replacedItemInTrash: trashed, identity: FileIdentity.of(item.target, access: access),
                replacedItemIdentity: trashed.flatMap { FileIdentity.of($0, access: access) }, didReplace: item.replaced != nil
            )
        } catch {
            item.discard(using: access)
            throw failure(error, item: item.target)
        }
    }

    /// 元の項目・前の中身を消す前に、`url` のボリュームに書いたものが全部落ちるのを待つ。**元を消す所は、これの後にしか無い**。
    /// ファイルごとの分は、書き手が閉じる前に済ませてある(Apple の smbfs では、ボリュームの待ちは書いたばかりのファイルを送らない)。
    nonisolated static func settleBeforeErasing(
        inVolumeOf url: URL, environment: FileOperationEnvironment, access: borrowing FileAccess
    ) throws {
        try environment.settle(url, access)
    }

    /// 項目を `target` の名前へ動かす(同じボリュームの改名)。改名を断るロック・追記のみの印は、外して動かし、動かした先(動かせなければ
    /// 元の場所)で掛け直す。ロックされた項目は `unlocking` のときだけ動かす。別のボリュームなら `ItemProblem.crossesVolumes`。
    nonisolated static func moveIntoPlace(
        _ source: URL, to target: URL, replacing: Replacing = .never, unlocking: Bool, access: borrowing FileAccess
    ) throws {
        guard unlocking || !isLocked(source, access: access) else { throw FileOperationError.itemLocked(source) }
        _ = try FileSystem.liftingProtection(of: source) {
            try access.move(source, to: target, replacing: replacing)
            return target
        }
    }

    /// 書き出し・保存の 1 ファイルを `destination` に置く(同じ名前があれば置き換える ―― 保存パネル・書き出しの確認で尋ね済み)。`write` は
    /// 渡された項目へ書き、中身の種類を返す。呼んだ側のアクタで走る。
    ///
    /// 知らせは `created` だけ(`replaced` にしない)。`replaced` は「そこにあった本の保存データは新しい項目のものではない」として
    /// 付け替え役が保存データを消す合図だが、書き出しの置き換えは同じ本を作り直す使い方(cbz を開いて同じ場所へ cbz で書き出す)が
    /// 普通にあり、以前もここで保存データを消していなかった(中身が変わったことは、次に開いたときに指紋で分かる ―― ContentFingerprint)。
    /// ビューアで開いている本の上に書き出せるのも、同じ理由。
    ///
    /// フォルダに書けるかは、事前の検査では見ない(保存パネルの許可はファイル 1 つ分で、フォルダは書けないと答える)。書く前に実際に作って決まる。
    /// - Parameter bytes: 書くバイト数(分からなければ nil)。
    nonisolated func place(at destination: URL, bytes: Int64? = nil, _ write: (PendingItem) async throws -> Written) async throws {
        let environment = environment
        let item = try await FileSystem.run { access in
            try FileOperationPreflight.checkFits(PlaceLoad(destination, bytes: bytes), access: access)
            return try Self.beginPlacing(destination, .overwriting, access: access) { _ in }
        }
        let written: Written
        do {
            written = try await write(item)
            try Task.checkCancellation()
        } catch {
            await FileSystem.run { access in item.discard(using: access) }
            throw Self.failure(error, item: destination)
        }
        _ = try await FileSystem.run { access in
            try Self.finishPlacing(item, .overwriting, from: destination, written: written, environment: environment, access: access)
        }
        report(FileSystemChange(created: [destination]))
    }

    /// `data` を 1 ファイルとして置く(ビューアの画像の保存・保存データと規則の書き出し)。
    nonisolated func place(_ data: Data, at destination: URL) async throws {
        try await place(at: destination, bytes: Int64(data.count)) { item in
            try await FileSystem.run { access in
                let file = try item.createFile(using: access)
                try file.write(data)
                try file.close()
            }
            return .file
        }
    }

    // MARK: - ゴミ箱へ送れるか

    /// `items` をゴミ箱へ送れるか(1 つでもゴミ箱の無い場所にあれば false ―― `TrashAvailability.hasTrash(forAll:)`)。
    /// 「ゴミ箱に入れる」で、ゴミ箱が無いので完全に削除すると尋ねるか、衝突の確認で「置き換えると元はすぐ消える」と書くかを機能が決める材料
    /// (計画 fs-commonization の表 3「canTrash」。以前は `FileBrowserOperations.hasTrash` と `FileOperationEnvironment.hasTrash` の
    /// 2 つの差し替え口に分かれていた ―― テストでゴミ箱を無しにすると、確認の文と実際の動きが同じ答えになる)。
    func canTrash(_ items: [URL]) async -> Bool {
        let environment = environment
        return await FileSystem.run { access in TrashAvailability.hasTrash(forAll: items, access: access, using: environment.hasTrash) }
    }

    // MARK: - 新規フォルダ

    /// フォルダを 1 つ作る。**既にあれば失敗する**(`withIntermediateDirectories: true` は既存でも
    /// エラーにならないので、そのままだと同名の「新規フォルダ」が黙って何も起きない。qooLibrary で発見)。
    @discardableResult
    func createFolder(at url: URL) async throws -> URL {
        do {
            _ = try FileNameValidation.validated(url.lastPathComponent)
        } catch let failure as FileNameValidation.Failure {
            throw FileOperationError.invalidName(url.lastPathComponent, reason: failure)
        }
        let created = try await FileSystem.run { access in
            try FileOperationPreflight.checkBeforePlacing(PlaceLoad(url), access: access)
            guard !Self.itemExists(at: url, access: access) else { throw FileOperationError.alreadyExists(url) }
            do {
                try access.createFolder(url, intermediate: false, failsIfExists: true)
            } catch {
                // 確かめてから作るまでの間に誰かが作った場合も、ここで「既にある」として断る。
                if Self.itemExists(at: url, access: access) { throw FileOperationError.alreadyExists(url) }
                throw Self.failure(error, item: url)
            }
            return url
        }
        report(FileSystemChange(created: [created]))
        return created
    }

    // MARK: - エイリアス

    /// Finder の「エイリアスを作成」(2026-10-01)。`items` のそれぞれの**隣に**、Finder と同じ名前(`FinderAliasName`)のエイリアスを置く。
    /// 1 つが失敗しても残りは続ける(失敗は結果に並べる)。
    ///
    /// エイリアスはブックマークのファイル(`URL.writeBookmarkData`)。Finder が作るものと種類・作成者・フラグが同じになる
    /// (`alis` / `fdrp`(フォルダ)/ `fapa`(アプリ)、作成者 `MACS`、エイリアスのフラグ。使い捨てのボリュームで Finder のものと比べた)。
    /// サンドボックスの中から書ける(テストホストで実測)。元の項目には触らないので、ビューアで開いている本でもよい。
    /// - Parameter naming: 名前の決め方(機能の `FinderAliasName` ―― 表 1 の 4)。Finder に見えている名前(拡張子を隠していれば無し)と、
    ///   その名前が塞がっているかの問い合わせを受け取り、置く名前を返す。塞がっていれば次の候補で呼び直す。
    func makeAliases(
        of items: [URL], naming: @escaping @Sendable (_ shownName: String, _ isTaken: (String) -> Bool) -> String
    ) async -> TransferOutcome {
        let environment = environment
        let outcome = await FileSystem.run { (access: borrowing FileAccess) -> TransferOutcome in
            var outcome = TransferOutcome()
            for item in items {
                do {
                    outcome.receipts.append(try Self.makeAlias(of: item, naming: naming, environment: environment, access: access))
                } catch {
                    outcome.failures.append(FailedItem(url: item, reason: Self.failureReason(error)))
                }
            }
            return outcome
        }
        if !outcome.receipts.isEmpty {
            report(FileSystemChange(created: outcome.receipts.map(\.destination)))
        }
        return outcome
    }

    /// 1 つぶん(`makeAliases`)。`URL.writeBookmarkData` は宛先にあるファイルを黙って置き換えるので、名前を取った自分のファイルへ書く。
    nonisolated static func makeAlias(
        of item: URL, naming: @escaping (_ shownName: String, _ isTaken: (String) -> Bool) -> String, environment: FileOperationEnvironment,
        access: borrowing FileAccess
    ) throws -> TransferReceipt {
        guard itemExists(at: item, access: access) else { throw FileOperationError.itemMissing(item) }
        try FileOperationPreflight.checkBeforePlacing(PlaceLoad(item), access: access)
        let data = try access.bookmark(for: item, use: .aliasFileContents)
        // 基は Finder に見えている名前(拡張子を隠していれば無し。FinderAliasName の型コメント)。
        let shownName = (try? access.info(item, followingLinks: false, [.localizedName]).get())?.localizedName
        let displayName = shownName.flatMap { $0.isEmpty ? nil : $0 } ?? item.lastPathComponent
        let placing = Placing.numbered { naming(displayName, $0) }
        let alias = try beginPlacing(item, placing, access: access) { alias in
            let file = try alias.createFile(using: access)
            try access.writeAlias(data, to: alias.url)
            // 同じ実体に書かれるので、開いてある口で落とす(書いたばかりのエイリアスを開き直すのは、1 つ数ミリ秒かかる)。
            try file.closeSynchronized()
            alias.complete()
        }
        return try finishPlacing(alias, placing, from: item, written: .wholeItem, environment: environment, access: access)
    }

    // MARK: - コピー・移動

    /// 写すか移すか(`transfer`)。
    nonisolated enum TransferMode: Sendable {
        case copy
        case move
    }

    /// 項目を `folder` へ写す・移す(以前の `copy`・`move` を 1 つにした。中の手順は同じ ―― 段 5)。
    /// 移すとき、ロックされた項目は `options.unlockingLocked` のときだけ運ぶ(`movingIsBlockedByLock`)。
    func transfer(_ items: [URL], to folder: URL, _ mode: TransferMode, options: TransferOptions = .init()) async throws -> TransferOutcome {
        let isMove = mode == .move
        var outcome = TransferOutcome()
        // 移動・コピーの共通の段取り。**ブロッキングする仕事は preflight / resolve / carry の 3 つに追い出してあり、
        // どれも FileSystem.run の中で走る。** 1 項目あたりの往復は通常 2 回(衝突の判定、運ぶ処理)。
        transferring: if !items.isEmpty {
            // **名前が宛先の上限を超える項目は、事前検査の前に尋ねる**(Finder と同じく「スキップして続ける」か「中止」。2026-10-24)。
            // 尋ねる口が無ければ尋ねず、事前検査が以前どおり断る。
            var remaining = items
            var skippedForLongNames: [URL] = []
            if let resolver = options.longNameResolver {
                let tooLong = FileOperationPreflight.itemsWithNamesTooLong(items, destination: folder, mounts: FileSystem.volumes())
                if !tooLong.isEmpty {
                    guard await resolver(tooLong) else {
                        options.cancellation.request()
                        outcome.wasCancelled = true
                        outcome.unprocessed = items
                        break transferring
                    }
                    let skipping = Set(tooLong)
                    remaining.removeAll { skipping.contains($0) }
                    skippedForLongNames = tooLong
                    if remaining.isEmpty {
                        outcome.skipped = tooLong
                        break transferring
                    }
                }
            }
            // 閉包へは変えない値で渡す(`var` を捕まえると、CI の Xcode 26.6 が Swift 6 で誤りになる警告を出す)。
            let items = remaining
            let allowsCloning = allowsCloning
            let environment = environment
            let tracker = try await FileSystem.run(cancellation: options.cancellation) { (access: borrowing FileAccess) -> ProgressTracker in
                // **1 バイトも書く前に、分かる失敗はここで全部断る。** 一括処理の途中で失敗すると、そこまでの分と
                // それ以降の分で状態が割れる。そもそも始めないのがいちばん安全。
                //
                // 総量の走査は 5 万件なら数秒かかるので、この関数全体がブロッキング。
                do {
                    let sink: ProgressSink? = options.progress
                    let mounts = FileSystem.volumes()
                    for item in items {
                        guard Self.itemExists(at: item, access: access) else { throw FileOperationError.itemMissing(item) }
                        if isMove, let refusal = Self.changeRefusal(for: item, .move, mounts: mounts, environment: environment, access: access) { throw refusal }
                        // 宛先が、運ぶフォルダ自身かその配下でないこと。
                        if access.kind(of: item, followingLinks: false) == .folder {
                            // リンクは窓口 B で解き、場所の鍵で比べる(`/private` の有無を同じとみなす。2026-12-13 までは Foundation の
                            // `resolvingSymlinksInPath` で両側の `/private` を外して文字列で比べていた)。
                            let source = PlaceKey(ItemFacts.resolvingLinks(item, access: access).reached)
                            let target = PlaceKey(ItemFacts.resolvingLinks(folder, access: access).reached)
                            if target.isAtOrUnder(source) {
                                throw FileOperationError.destinationInsideSource(source: item, destination: folder)
                            }
                        }
                    }
                    // **同一ボリューム内の移動は 1 バイトも書かない**(rename)ので、走査も空き容量の検査もしない。
                    // 判定はマウント表で(volumeUUID は SMB で nil になり、クローン非対応の exFAT では「一瞬で終わる」判定が
                    // 偽になる ―― それで空きの少ないボリューム内の正当な移動を「空き容量不足」で断っていた。qooLibrary で発見)。
                    let writesNoBytes = isMove && items.allSatisfy { Self.isOnSameVolume($0, folder, mounts: mounts, access: access) }
                    let tracker = ProgressTracker(
                        sink: sink, items: items, destination: folder, writesNoBytes: writesNoBytes, mayClone: allowsCloning,
                        access: access
                    )
                    try FileOperationPreflight.checkBeforePlacing(tracker.load, access: access)
                    return tracker
                }
            }
            tracker.begin()

            let carrier = Carrier(
                isMove: isMove, unlocking: options.unlockingLocked, allowsCloning: allowsCloning, tracker: tracker, environment: environment
            )
            /// 別のボリュームへ写し終えて、元を消すのを待っている項目(受領書の添字と、変わっていないかの確かめ方)。
            var erasing: [(receipt: Int, check: SourceChangeCheck)] = []
            var firstError: (any Error)?
            /// 「以降すべてに適用」で決まった答え。この 1 回の操作の中だけで覚える。
            var blanketDecision: ConflictDecision?
            /// この操作で置いた項目の実体(衝突の判定に使う)。**足していく**(2026-09-15 の 3 回目の監査。以前は項目ごとに受領書全部から
            /// 作り直していたので、項目数の 2 乗 ―― 数万件の移動で数十秒を集合作りに使った)。
            var placed = Set<FileIdentity>()

            for (index, item) in items.enumerated() {
                if options.cancellation.isRequested || Task.isCancelled {
                    outcome.wasCancelled = true
                    outcome.unprocessed = Array(items[index...])
                    break
                }
                tracker.startItem(item)
                let target = folder.appendingPathComponent(item.lastPathComponent)
                do {
                    // **ブロッキングする部分(存在確認・動かしてよいか)とユーザーを待つ部分を分けてある。** 前者は
                    // FileSystem の上、後者(conflictResolver の await)はこの actor の上。尋ねたあとにもう一度調べるのは、
                    // 考えている間に宛先が変わっているかもしれないため。
                    let decision = blanketDecision ?? ConflictDecision(options.conflictPolicy)
                    var check = try await FileSystem.run { [placed] access in
                        try Self.checkConflict(
                            item, target, decision: decision, isMove: isMove, placed: placed, environment: environment, access: access)
                    }
                    var remembered: ConflictDecision?
                    if case .needsUserDecision = check {
                        guard let resolver = options.conflictResolver else {
                            throw FileOperationError.conflictResolutionRequired(destination: target)
                        }
                        let answer = await resolver(FileConflict(
                            source: item, destination: target, isMove: isMove, hasMoreItems: index < items.count - 1,
                            isSingleItem: items.count == 1
                        ))
                        guard answer.policy != .ask else { throw FileOperationError.conflictResolutionRequired(destination: target) }
                        if answer.applyToRemaining { remembered = answer }
                        check = try await FileSystem.run { [placed] access in
                            try Self.checkConflict(
                                item, target, decision: answer, isMove: isMove, placed: placed, environment: environment, access: access)
                        }
                    }
                    let resolution = switch check {
                    case .decided(let placing): Resolution(placing: placing, rememberedDecision: remembered)
                    case .skip: Resolution(rememberedDecision: remembered)
                    case .refused(let error): Resolution(rememberedDecision: remembered, refusal: error)
                    case .merge: Resolution(rememberedDecision: remembered, merges: true)
                    case .needsUserDecision: throw FileOperationError.conflictResolutionRequired(destination: target)
                    }
                    if let remembered = resolution.rememberedDecision { blanketDecision = remembered }
                    if resolution.merges {
                        // フォルダ同士の「結合」。中身を 1 件ずつ運び、置いたもの・置き換えたものの受領書を返す(取り消しはそれらだけを
                        // ゴミ箱へ送り、置き換えた元を戻す ―― コピーの取り消しのまま)。
                        // フォルダ同士の結合(`ConflictPolicy.merge`)。`source` の中身を `target` の中へ 1 件ずつ運ぶ。
                        //
                        // - 宛先に無い項目はそのまま写す(フォルダならフォルダごと 1 件)。
                        // - 両方にあるフォルダ同士は、さらにその中をまとめる(受領書は中で置いたものだけ)。
                        // - 両方にあるファイル・型の違う項目は**新しい方を残す**(Finder の「新しい方の項目がすべて保持されます」)。運ぶ側が新しければ
                        //   `.replace` と同じ手順(開いている本・macOS が要るフォルダ・ロックは断る)、古いか同じなら残す。
                        //
                        // 写すのは `carry` なので、書きかけの片付け・元の変化の確かめ・中止は普通のコピーと同じ。ブロッキングするので FileSystem の上で呼ぶ。
                        //
                        // **再帰しない**(2026-10-25 のハング・クラッシュの監査 A3-3)。以前は両方にあるフォルダごとに自分を呼び直していて、深い木の
                        // 結合で FileSystem のスレッドのスタック(512KB)を使い切りえた。明示の積み上げで、同じ順(各フォルダの中は名前の順、両方にある
                        // フォルダはその場で中へ)に辿る。
                        let merged = await FileSystem.run(cancellation: options.cancellation) { (access: borrowing FileAccess) -> MergeOutcome in
                            struct Frame {
                                let source: URL
                                let target: URL
                                var names: IndexingIterator<[String]>
                            }
                            var outcome = MergeOutcome()
                            let rootNames: [String]
                            do {
                                rootNames = try Self.directoryEntryNames(item, access: access).sorted()
                            } catch {
                                outcome.failure = FailedItem(url: item, reason: Self.failureReason(error))
                                return outcome
                            }
                            var stack = [Frame(source: item, target: target, names: rootNames.makeIterator())]
                            while var frame = stack.popLast() {
                                guard let name = frame.names.next() else {
                                    // 前に途中で止まった書きかけのフォルダなら、中身が揃ったので印を外す。
                                    if (try? access.info(frame.target, followingLinks: false, [.timestamps]).get())?.isUnfinished(at: frame.target) == true {
                                        PendingItem(target: frame.target).complete(likeItemAt: frame.source)
                                    }
                                    continue
                                }
                                stack.append(frame)
                                if Cancellation.isRequestedInCurrentScope {
                                    outcome.wasCancelled = true
                                    return outcome
                                }
                                let childSource = frame.source.appendingPathComponent(name)
                                let childTarget = frame.target.appendingPathComponent(name)
                                do {
                                    let placing: Placing
                                    switch Self.mergeStep(childSource, onto: childTarget, access: access) {
                                    case .new:
                                        placing = .new
                                    case .descend:
                                        // 両方にあるフォルダ同士: その中を先に(名前の順に)まとめる。
                                        let innerNames: [String]
                                        do {
                                            innerNames = try Self.directoryEntryNames(childSource, access: access).sorted()
                                        } catch {
                                            outcome.failure = FailedItem(url: childSource, reason: Self.failureReason(error))
                                            return outcome
                                        }
                                        stack.append(Frame(source: childSource, target: childTarget, names: innerNames.makeIterator()))
                                        continue
                                    case .replace:
                                        switch try Self.checkConflict(
                                            childSource, childTarget, decision: ConflictDecision(.replace), isMove: false, placed: [],
                                            environment: carrier.environment, access: access
                                        ) {
                                        case .decided(let replacing):
                                            placing = replacing
                                        case .refused(let error):
                                            outcome.failure = FailedItem(url: childSource, reason: error.localizedDescription)
                                            return outcome
                                        case .skip, .needsUserDecision, .merge:
                                            tracker.exclude(childSource, access: access)
                                            continue
                                        }
                                    case .keep:
                                        // 宛先の方が新しい(か同じ)。残す。前段で数えた全体のバイト数にこの項目も入っているので、運ばなかった分は
                                        // 総量から外す(2026-10-24 のレビュー: 外さないと、宛先の方が新しい項目が多い結合で帯が途中で止まって見え、
                                        // 最後に一気に終わった)。総量を数えていない(クローンで済む)ときは数えない ―― 使わない走査になる。
                                        tracker.exclude(childSource, access: access)
                                        continue
                                    }
                                    outcome.receipts.append(try Self.carry(childSource, to: childTarget, placing, using: carrier, access: access).receipt)
                                } catch is CancellationError {
                                    outcome.wasCancelled = true
                                    return outcome
                                } catch {
                                    outcome.failure = FailedItem(url: childSource, reason: Self.failureReason(error))
                                    return outcome
                                }
                            }
                            return outcome
                        }
                        outcome.receipts += merged.receipts
                        for receipt in merged.receipts { if let identity = receipt.identity { placed.insert(identity) } }
                        tracker.finishItem()
                        if let failure = merged.failure {
                            outcome.failures.append(failure)
                            outcome.unprocessed = Array(items[(index + 1)...])
                            break
                        }
                        if merged.wasCancelled {
                            outcome.wasCancelled = true
                            outcome.unprocessed = Array(items[(index + 1)...])
                            break
                        }
                        continue
                    }
                    if let refusal = resolution.refusal {
                        // 置き換える相手がビューアで開いている本などだった(`changeRefusal`)。この項目は飛ばして
                        // 理由を残し、**残りは続ける**(2026-10-04 の監査 FBA-1・決定 17(a)。名前の変更・移動・ゴミ箱が開いている本を
                        // 断るのと同じ扱い。1 件のために全体を止めると、同じ確認でほかの項目を選んだ利用者の意図まで捨てる)。
                        outcome.failures.append(FailedItem(url: item, reason: refusal.localizedDescription))
                        tracker.finishItem()
                        continue
                    }
                    guard let placing = resolution.placing else {
                        outcome.skipped.append(item)
                        tracker.finishItem()
                        continue
                    }
                    let expectedIdentity = options.expectedIdentities[item]
                    let carried = try await FileSystem.run(cancellation: options.cancellation) { access in
                        try Self.carry(item, to: target, placing, expectedIdentity: expectedIdentity, using: carrier, access: access)
                    }
                    if let check = carried.sourceCheck { erasing.append((outcome.receipts.count, check)) }
                    outcome.receipts.append(carried.receipt)
                    if let identity = carried.receipt.identity { placed.insert(identity) }
                    tracker.finishItem()
                } catch is CancellationError {
                    outcome.wasCancelled = true
                    outcome.unprocessed = Array(items[index...])
                    break
                } catch {
                    firstError = error
                    outcome.failures.append(FailedItem(url: item, reason: Self.failureReason(error)))
                    outcome.unprocessed = Array(items[(index + 1)...])
                    break
                }
            }
            // **元を消すのは、写したものが全部ディスクへ落ちてから、最後にまとめて**(途中で中止・失敗しても、写し終えた分は移し終える)。
            if !erasing.isEmpty {
                let copies = erasing.map { (receipt: outcome.receipts[$0.receipt], check: $0.check) }
                let problems = await FileSystem.run { access in Self.eraseSources(copies, using: carrier, access: access) }
                for (entry, problem) in zip(erasing, problems) {
                    guard let problem else { continue }
                    outcome.receipts[entry.receipt].sourceRemains = true
                    outcome.receipts[entry.receipt].sourceIsIncomplete = problem.erasedSome
                    outcome.failures.append(FailedItem(url: outcome.receipts[entry.receipt].source, reason: problem.reason))
                }
            }
            // 最後の項目の衝突で「中止」を選ぶと、次の区切りが来ないまま終わる。そのままだと「スキップ」と同じ結果になり、
            // まとめた操作(CompositeFileCommand)が済んだ子を巻き戻さなかったので、中止として返す(2026-09-14)。
            if !outcome.wasCancelled, options.cancellation.isRequested { outcome.wasCancelled = true }
            outcome.skipped += skippedForLongNames
            // 1 件も動かずに失敗したなら、受け取るべき受領書が無いので素の失敗として投げる
            // (呼び出し側は理由をそのまま見せればよい)。
            if outcome.receipts.isEmpty, outcome.skipped.isEmpty, let firstError { throw firstError }
        }
        // 元が残った移動は「作った」として知らせる(保存データは元の側に残す)。
        let relocated = isMove ? outcome.receipts.filter { !$0.sourceRemains } : []
        report(FileSystemChange(relocations: relocated.map { .init(from: $0.source, to: $0.destination) },
                                         created: outcome.receipts.filter { !isMove || $0.sourceRemains }.map(\.destination),
                                         replaced: outcome.receipts.filter(\.didReplace).map(\.destination),
                                         // 「置き換える」で置き換えた項目のうちゴミ箱へ送ったもの(行き先 → ゴミ箱の中。`FileSystemChange.replacedIntoTrash`)。
                                         replacedIntoTrash: outcome.receipts.compactMap { receipt in
                                             receipt.replacedItemInTrash.map { FileSystemChange.Relocation(from: receipt.destination, to: $0) }
                                         }))
        return outcome
    }

    /// 移動でロックが邪魔をするか(2026-09-14)。同じボリュームなら rename(2) なので項目自身のロックだけが断り(EPERM)、
    /// 別のボリュームはコピーしてから元を消すので、中のロックされた子で元の削除が止まる。
    nonisolated static func movingIsBlockedByLock(
        _ item: URL, to folder: URL, mounts: VolumeTable, access: borrowing FileAccess
    ) -> Bool {
        isOnSameVolume(item, folder, mounts: mounts, access: access) ? isLocked(item, access: access) : containsLockedItem(item, access: access)
    }

    /// 項目と宛先のフォルダが同じボリュームの上か。**リンクを解いてから**マウント表で比べる(2026-09-14 の 2 回目の監査。
    /// `VolumeTable.areOnSameVolume` はパスの文字列で比べるので、別のボリュームを指すフォルダのリンクの下の項目を「同じボリューム」と
    /// 見て、空き容量と中のロックの確認を飛ばしていた)。項目自身がリンクならリンクとして運ぶので、解くのは親だけ。
    /// ブロッキングする(リンクの解決)ので FileSystem の上で呼ぶ。
    nonisolated static func isOnSameVolume(_ item: URL, _ folder: URL, mounts: VolumeTable, access: borrowing FileAccess) -> Bool {
        mounts.areOnSameVolume(
            ItemFacts.resolvingParentLinks(item, access: access), ItemFacts.resolvingLinks(folder, access: access).reached
        )
    }

    // MARK: - 名前の変更

    /// - Parameter name: **`appendingPathComponent` に渡す前に検証する**(`/` を含むとパス区切りと解釈され、
    ///   名前の変更のつもりが別フォルダへの移動になる)。
    /// - Parameter unlockingLocked: ロックされた項目は rename(2) が EPERM で断る。true(利用者が確認で「続ける」と答えた、
    ///   または取り消しで自分が名前を変えたものを戻す)ならロックを外して変え、変えた先で掛け直す。false なら「ロックされています」。
    /// - Parameter keepsNameExactly: 前後の空白を落とさない(一括リネーム。`FileNameValidation.validatedExactly`)。
    func rename(_ item: URL, to name: String, unlockingLocked: Bool = false, keepsNameExactly: Bool = false) async throws -> RenameReceipt {
        let validName: String
        do {
            validName = keepsNameExactly ? try FileNameValidation.validatedExactly(name) : try FileNameValidation.validated(name)
        } catch let failure as FileNameValidation.Failure {
            throw FileOperationError.invalidName(name, reason: failure)
        }
        let target = item.deletingLastPathComponent().appendingPathComponent(validName)
        let environment = environment
        let receipt = try await FileSystem.run { access in
            guard Self.itemExists(at: item, access: access) else { throw FileOperationError.itemMissing(item) }
            try FileOperationPreflight.checkBeforePlacing(PlaceLoad(target), access: access)
            if let refusal = Self.changeRefusal(for: item, .rename, environment: environment, access: access) { throw refusal }
            let replacing: Replacing
            if ItemFacts.isSameEntry(item, target, access: access), Self.namesDifferOnlyInCaseOrNormalization(item.lastPathComponent, validName) {
                // **書き換え先がその項目自身なら衝突ではない。** 大文字小文字を区別しないボリューム
                // (APFS の既定)で `comic.cbz` → `Comic.cbz`、どの形式でも NFD → NFC だけの改名は、
                // 宛先の存在確認が「自分自身」を見つける。ここで衝突と判定すると Finder でできる改名が
                // できない(qooLibrary で監査により発見)。RENAME_EXCL も自分自身に EEXIST を返しうるので素の rename(2)。
                replacing = .overwriting
            } else {
                replacing = .never
            }
            do {
                try Self.moveIntoPlace(item, to: target, replacing: replacing, unlocking: unlockingLocked, access: access)
            } catch ItemProblem.exists {
                throw FileOperationError.alreadyExists(target)
            } catch {
                throw Self.failure(error, item: item)
            }
            return RenameReceipt(original: item, renamed: target, identity: FileIdentity.of(target, access: access))
        }
        report(FileSystemChange(relocations: [.init(from: receipt.original, to: receipt.renamed)]))
        return receipt
    }

    // MARK: - ゴミ箱

    /// ゴミ箱へ送る。**ゴミ箱の無い場所では送らずに `trashUnavailable` を投げる**(呼び出し側が先に
    /// `TrashAvailability` で見て、確認のうえ `deletePermanently` へ振り分ける。TrashAvailability の型コメント)。
    ///
    /// 一部だけ送れた場合も、送れた分の受領書は捨てない(捨てると、ゴミ箱へ行ったのに Undo で戻せない)。
    ///
    /// - Parameter unlockingLocked: **ロックされた項目**(`uchg`)は `NSWorkspace.recycle` も `trashItem` も
    ///   「アクセス権がありません」で断る(2026-09-14 実測。中にロックされた項目があるだけのフォルダは送れる)。
    ///   false ならロックされた項目は送らずに「ロックされています」の失敗にする。true(利用者が「続ける」と答えた)
    ///   なら、ロックを外して送り、**ゴミ箱の中でロックを掛け直す**(Finder もゴミ箱の中でロックを保つ。
    ///   戻したときにロックも戻る)。送れなかった項目はその場でロックを戻す。
    func moveToTrash(_ items: [URL], unlockingLocked: Bool = false) async throws -> TrashOutcome {
        guard let first = items.first else { return TrashOutcome() }
        let environment = environment
        guard await canTrash(items) else { throw FileOperationError.trashUnavailable(first) }

        var outcome = TrashOutcome()
        // 動かさないもの(`changeRefusal`)は送らない。画面は淡色にし、入口でも断るが、ここが最後の砦(やり直しも通る)。
        let refusals = await FileSystem.run { access in
            let mounts = FileSystem.volumes()
            return items.map { Self.changeRefusal(for: $0, .trash, mounts: mounts, environment: environment, access: access) }
        }
        for case let (item, refusal?) in zip(items, refusals) {
            outcome.failures.append(FailedItem(url: item, reason: refusal.localizedDescription))
        }
        let candidates = zip(items, refusals).filter { $0.1 == nil }.map(\.0)
        guard let firstCandidate = candidates.first else { throw refusals[0] ?? FileOperationError.itemMissing(first) }
        let locked = await FileSystem.run { access in Set(candidates.filter { Self.isLocked($0, access: access) }) }
        let refusesLocked = !locked.isEmpty && !unlockingLocked
        let sending = refusesLocked ? candidates.filter { !locked.contains($0) } : candidates
        let unlocked: Set<URL> = !locked.isEmpty && unlockingLocked
            ? await FileSystem.run { access in Set(locked.filter { Self.setLocked($0, false, access: access) }) }
            : []
        if refusesLocked {
            for item in candidates where locked.contains(item) {
                outcome.failures.append(FailedItem(url: item, reason: FileOperationError.itemLocked(item).localizedDescription))
            }
        }
        guard !sending.isEmpty else { throw FileOperationError.itemLocked(firstCandidate) }

        // recycle は完了ハンドラの非同期 API なので FileSystem.run には載せない(待っているスレッドが無い)。
        // 代わりに期限を付ける。
        let result: (mapping: [URL: URL], problem: ItemProblem?)
        do {
            result = try await FileSystem.withDeadline(Self.trashTimeout) { await environment.recycle(sending) }
        } catch {
            // 待つのをやめた。外したロックは、まだ元の場所にあるものだけ戻す。
            await FileSystem.run { access in Self.relock(unlocked, access: access) }
            // 期限の失敗は以前と同じ「…秒以内に応答しませんでした」の文(`FileOperationError.timedOut`)。
            throw (error as? ItemProblem).map { Self.failure($0, item: firstCandidate) } ?? error
        }
        if !unlocked.isEmpty {
            await FileSystem.run { access in
                for item in unlocked {
                    // ゴミ箱へ行ったならその中で、行かなかったなら元の場所で掛け直す。
                    _ = Self.setLocked(result.mapping[item] ?? item, true, access: access)
                }
            }
        }
        let mapping = result.mapping
        let identities = await FileSystem.run { access in mapping.compactMapValues { FileIdentity.of($0, access: access) } }
        for item in sending {
            if let trashed = result.mapping[item] {
                outcome.receipts.append(TrashReceipt(originalURL: item, trashURL: trashed, identity: identities[item]))
            } else if let problem = result.problem {
                outcome.failures.append(FailedItem(url: item, reason: PosixFailure.reason(problem)))
            } else {
                // 失敗の報告も対応表も無い(ゴミ箱の無い場所で OS の確認を経て消えた、など)。
                // 送れたかもしれないが戻す手段が無いので、Undo の対象にしない受領書として残す。
                outcome.receipts.append(TrashReceipt(originalURL: item, trashURL: nil))
            }
        }
        if outcome.receipts.isEmpty, let problem = result.problem { throw Self.failure(problem, item: sending[0]) }
        report(FileSystemChange(removed: outcome.receipts.map(\.originalURL)))
        return outcome
    }

    /// ゴミ箱を経由しない完全削除。**取り消せない** ―― 呼び出し側は必ず事前に確認を取る
    /// (「この項目はすぐに削除されます。この操作は取り消せません。」計画 §4)。
    ///
    /// 1 件の失敗で全体を止めない(消えた項目と消えなかった項目を分けて返す)。部分的な成功は巻き戻せない。
    ///
    /// - Parameter unlockingLocked: false なら、ロックされた項目(自身か、フォルダなら中のどれか)は消さずに
    ///   「ロックされています」の失敗にする(`removeItem` はロックされた子に当たった時点で止まり、そこまでの子だけが
    ///   消えた中途半端な木を残すので、**触る前に**断る)。true(利用者が「続ける」と答えた)なら、消す直前に
    ///   まとめて外す。消せなかったら外したロックを戻す(「消えてもいないのにロックだけ外れた」を残さない)。
    func deletePermanently(_ items: [URL], unlockingLocked: Bool = false) async -> DeletionOutcome {
        let environment = environment
        var outcome = DeletionOutcome()
        for item in items {
            let failure: String? = await FileSystem.run { access in
                guard Self.itemExists(at: item, access: access) else {
                    return AppLanguage.currentLocale.text("The item could not be found.")
                }
                // **消してはいけない・消せないと分かっているものは、1 つも消さずに断る**(`changeRefusal`)。
                if let refusal = Self.changeRefusal(for: item, .delete, environment: environment, access: access) {
                    return refusal.localizedDescription
                }
                // ロックの確かめ・外す・消すを**1 つのかたまり**にする(往復を分けると、その隙間で止まったときに
                // ロックだけ外れた状態が残る)。
                var cleared: [URL] = []
                if Self.containsLockedItem(item, access: access) {
                    guard unlockingLocked else { return FileOperationError.itemLocked(item).localizedDescription }
                    cleared = Self.lockedItems(atOrUnder: item, access: access).filter { Self.setLocked($0, false, access: access) }
                }
                // 中のフォルダも同じ(書けない・読めないフォルダがあると、そこまでの子だけが消えた木が残る)。ロックを外した**後で**見る
                // (ロックされたフォルダは書けないと答えるが、利用者が「続ける」と答えたなら外してから消してよい)。
                if let blocking = Self.firstUnremovableFolder(under: item, access: access) {
                    Self.relock(cleared, access: access)
                    return FileOperationError.removalNotPermitted(item: item, folder: blocking).localizedDescription
                }
                do {
                    try access.remove(item, .recursively)
                    return nil
                } catch {
                    Self.relock(cleared, access: access)
                    return PosixFailure.reason(error)
                }
            }
            if let failure {
                outcome.failures.append(FailedItem(url: item, reason: failure))
            } else {
                outcome.deleted.append(item)
            }
        }
        report(FileSystemChange(removed: outcome.deleted))
        return outcome
    }

    /// ゴミ箱から元の場所へ戻す(TrashCommand の Undo)。**元の場所に何かあれば上書きしない**(失敗として返す)。
    func restoreFromTrash(_ receipts: [TrashReceipt]) async -> RestoreOutcome {
        let environment = environment
        var outcome = RestoreOutcome()
        var returned: [FileSystemChange.Relocation] = []
        for receipt in receipts {
            guard let trashURL = receipt.trashURL else {
                outcome.failures.append(FailedItem(
                    url: receipt.originalURL,
                    reason: AppLanguage.currentLocale.text("The item’s location in the Trash is unknown.")
                ))
                continue
            }
            let failure: String? = await FileSystem.run { access in
                // 送ったそのものがまだゴミ箱にあるか(TrashReceipt.identity)。
                guard FileIdentity.matches(trashURL, receipt.identity, access: access) else {
                    return AppLanguage.currentLocale.text("The item is no longer in the Trash.")
                }
                guard Self.itemExists(at: receipt.originalURL.deletingLastPathComponent(), access: access) else {
                    return AppLanguage.currentLocale.text("The original folder no longer exists.")
                }
                // ほかの移動と同じ道(`carry`)で戻す: 開いている本は断り、元の場所が塞がっていれば上書きせず、ゴミ箱が別のボリューム
                // (ネットワークホームなど)なら写して、ディスクへ落ちてから消す。ロックしたまま送った項目は、ゴミ箱の中でもロックされている。
                let tracker = ProgressTracker(sink: nil, load: PlaceLoad(receipt.originalURL), totalItems: 1)
                let carrier = Carrier(isMove: true, unlocking: true, allowsCloning: true, tracker: tracker, environment: environment)
                do {
                    let carried = try Self.carry(trashURL, to: receipt.originalURL, .new, using: carrier, access: access)
                    guard let check = carried.sourceCheck else { return nil }
                    return Self.eraseSources([(carried.receipt, check)], using: carrier, access: access)[0]?.reason
                } catch {
                    return Self.failureReason(error)
                }
            }
            if let failure {
                outcome.failures.append(FailedItem(url: receipt.originalURL, reason: failure))
            } else {
                outcome.restored.append(receipt.originalURL)
                returned.append(.init(from: trashURL, to: receipt.originalURL))
            }
        }
        report(FileSystemChange(created: outcome.restored, returnedFromTrash: returned))
        return outcome
    }

    // MARK: - 衝突

    private nonisolated struct Resolution: Sendable {
        /// nil = スキップ・断り・結合。
        var placing: Placing?
        /// 「以降すべてに適用」で答えが決まったなら、その答え。
        let rememberedDecision: ConflictDecision?
        /// 置き換えを断った理由(相手がビューアで開いている本など)。失敗として数える。
        var refusal: FileOperationError?
        /// フォルダ同士の「結合」。
        var merges = false
    }

    private nonisolated enum ConflictCheck: Sendable {
        case decided(Placing)
        case skip
        case needsUserDecision
        /// 置き換えてはいけない相手だった。何にも触っていない。
        case refused(FileOperationError)
        /// フォルダ同士を結合する(何にも触っていない)。
        case merge
    }

    /// 「置き換える」で既存の項目のロックが邪魔をするか。**触る前に**確かめる(FileBrowserOperations が確認に使う)。
    /// ゴミ箱へ送るのは項目自身のロックだけが断る。ゴミ箱の無い場所では元をすぐに消すので、中のロックも途中で止める。
    nonisolated static func replacingIsBlockedByLock(_ target: URL, deletesImmediately: Bool, access: borrowing FileAccess) -> Bool {
        deletesImmediately ? containsLockedItem(target, access: access) : isLocked(target, access: access)
    }

    // MARK: - 動かしてよいか(ブロッキング側)

    /// `item` を動かす・消す・置き換えるのを、**何にも触らずに断る**理由。無ければ nil。動かす操作は全部、動かす直前にここを通る
    /// (取り消し・やり直し・自動リネームも同じ操作を通る)。何を見るかは `ItemChange` の表 1 つで決まる。
    ///
    /// - macOS が要るフォルダ(`isProtectedLocation`)。「置き換える」の宛先は運ぶ元の綴りのまま(`movies`)なので、綴りの違いを畳んで見る
    ///   (2026-10-04 のレビュー R3-2: 素通しだと `~/Movies` がゴミ箱へ送られた)。
    /// - ビューアで開いている本(それを含むフォルダ・その中の項目も。2026-10-04 の監査 FBA-1)。
    /// - ボリュームそのもの・中にボリュームが繋がったフォルダ。完全削除はマウントの境界を越えて中身を全部消してから EBUSY になる
    ///   (2026-09-23 の監査の高 1。使い捨てのディスクイメージで実測)。別のボリュームへの移動も、全部写してから元を空にしていた。
    /// - 完全削除だけ: 親フォルダに書けない。子から消し進めるので、中身を全部消した後で断られていた(2026-10-04 の監査 FBA-11)。ゴミ箱・移動は
    ///   改名なので、許可が無ければ何も動かずに失敗する。判定を足すと、項目だけの許可で通っていたものまで断りかねない
    ///   (`FileBrowserOperations.paste` のコメント)。
    /// - Parameter mounts: 何件もまとめて調べるときは、1 回だけ読んだ表を渡す(読むのは 1 回 0.2 ms ほど)。
    nonisolated static func changeRefusal(
        for item: URL, _ change: ItemChange, mounts: VolumeTable? = nil, environment: FileOperationEnvironment, access: borrowing FileAccess
    ) -> FileOperationError? {
        if isProtectedLocation(item) { return .protectedLocation(item) }
        if change != .overwrite, replacedItemOverlaps(item, anyOf: environment.openBookPaths(), access: access) { return .itemIsOpenBook(item) }
        if change != .rename, change != .overwrite {
            // `item` がマウントポイントそのものか、配下にマウントポイントを含むか(完全削除が断る。`deletePermanently`)。
            //
            // マウント表のパスは実在のパス(`/private/tmp/…`)なので、親フォルダだけシンボリックリンクを解いて比べる(項目自身は解かない ――
            // ボリュームを指すシンボリックリンクを消すのはリンクだけで、中へは降りない)。**ファイルに触る**ので `FileSystem` の上で呼ぶ。
            let mounts = mounts ?? FileSystem.volumes()
            let resolved = ItemFacts.resolvingParentLinks(item, access: access)
            if containsMountPoint(path: resolved.path, mounts: mounts) || containsMountPoint(path: item.path, mounts: mounts) {
                return change == .delete || change == .trash ? .volumeCannotBeDeleted(item) : .volumeCannotBeMoved(item)
            }
        }
        if change == .delete {
            let parent = item.deletingLastPathComponent()
            do {
                try FileOperationPreflight.checkWritable(parent, access: access)
            } catch {
                return .removalNotPermitted(item: item, folder: parent)
            }
        }
        return nil
    }

    private nonisolated static func checkConflict(
        _ source: URL, _ target: URL, decision: ConflictDecision, isMove: Bool, placed: Set<FileIdentity>,
        environment: FileOperationEnvironment, access: borrowing FileAccess
    ) throws -> ConflictCheck {
        let policy = decision.policy
        // 存在は**リンクを辿らずに**見る。fileExists はリンクを辿るので、リンク切れのシンボリックリンクが
        // 名前を占めていると「空いている」と誤判定し、直後の EXCL が EEXIST で失敗する。
        guard itemExists(at: target, access: access) else { return .decided(.new) }
        // 同じ場所へ運ぼうとしている(自分のフォルダへのドロップ)。移動なら方針によらず何もしない
        // (「両方残す」で `name 2` へ改名してしまわない)。コピーは「両方残す」なら複製、それ以外は何もしない
        // (「置き換える」で自分自身を置き換えると、運ぶ元ごと消える)。
        // 綴りだけ違う同じ項目(大文字小文字を区別しないボリュームで、別の綴りで開いたフォルダからのドロップ)も同じ場所として扱う
        // (2026-10-04 のレビュー R3-1 と同じ根。以前は文字列だけで比べ、「置き換える」で運ぶ元そのものを消していた)。
        if Self.isSameEntry(source, target, access: access), isMove || policy != .keepBoth { return .skip }
        // フォルダか(リンクは辿らない)。拡張子の前に番号を入れるかが変わる。
        let isDirectory = access.kind(of: source, followingLinks: false) == .folder
        let keepingBoth = ConflictCheck.decided(.numbered(for: target.lastPathComponent, isDirectory: isDirectory))
        // **この操作で置いたばかりの項目とぶつかったら、尋ねずに両方残す**(2026-09-14 の 2 回目の監査)。別々のフォルダの同じ名前の
        // 項目(大文字小文字を区別するボリュームの `a` と `A` も)を 1 回で運ぶと、2 件目の衝突の相手は 1 件目そのもので、以前は
        // 「置き換える」(確認の答えでも、先の本物の衝突で選んだ「すべてに適用」でも)で 1 件目を退け、ゴミ箱の無い宛先では
        // 移動してきた唯一の実体を確認なしに消していた。比べるのは実体なので、ファイルシステムの名前の畳み方(`ß`/`ss` など)に左右されない。
        if !placed.isEmpty, let existing = FileIdentity.of(target, access: access), placed.contains(existing) {
            return keepingBoth
        }
        switch policy {
        case .ask:
            return .needsUserDecision
        case .skip:
            return .skip
        case .keepBoth:
            return keepingBoth
        case .merge:
            // 結合はコピーのフォルダ同士だけ。それ以外(「すべてに適用」で覚えた結合がファイルに当たった)は尋ね直す。
            guard !isMove, isMergeableFolder(source, access: access), isMergeableFolder(target, access: access) else { return .needsUserDecision }
            // 結合する相手が運ぶ項目を中に含む(`x/a/a` を `x` へ運んで `x/a` と結合)。中身を書き足すと、運んでいる最中の元の
            // フォルダ(の子)に書き込むことになる。置き換えと同じく断る(2026-10-24 のレビュー)。
            if isSameItemOrInside(source, target, access: access) {
                throw FileOperationError.alreadyExists(target)
            }
            return .merge
        case .replace:
            // 置き換える相手が、運ぶ項目を中に含んでいる(`a/b/b` を `a` へ置き換えで運ぶ)。運ぶ項目ごと消えるので断る。綴りだけ違う同じフォルダ(`A/a` を `a` へ)も実体で見る(R3-1 と同じ根)。
            if isSameItemOrInside(source, target, access: access) {
                throw FileOperationError.alreadyExists(target)
            }
            // 書き始める前に断れるものはここで断る(置き換える直前に、`finishPlacing` がもう一度見る)。元の項目にはまだ触らない。
            if let refusal = changeRefusal(for: target, .replace, environment: environment, access: access) { return .refused(refusal) }
            let deletesImmediately = !environment.hasTrash(target.deletingLastPathComponent(), access)
            if !decision.unlockingLocked, replacingIsBlockedByLock(target, deletesImmediately: deletesImmediately, access: access) {
                throw FileOperationError.itemLocked(target)
            }
            return .decided(.replacing(unlocking: decision.unlockingLocked))
        }
    }

    // MARK: - 1 項目を運ぶ(ブロッキング側)

    /// 1 回の操作の間、どの項目にも同じもの。
    nonisolated struct Carrier: Sendable {
        let isMove: Bool
        /// ロックされた項目も外して運ぶ(移動だけ)。
        let unlocking: Bool
        let allowsCloning: Bool
        let tracker: ProgressTracker
        let environment: FileOperationEnvironment
    }

    /// 1 項目を運ぶ。同じボリュームの移動は改名で一瞬、ほかは写す。中止は `CancellationError`(書きかけは片付け済み)。
    /// - Returns: 受領書と、別のボリュームへの移動なら、元を消す前の確かめ方(元はまだ消していない ―― `eraseSources`)。
    private nonisolated static func carry(
        _ item: URL, to target: URL, _ placing: Placing, expectedIdentity: FileIdentity? = nil, using carrier: Carrier,
        access: borrowing FileAccess
    ) throws -> (receipt: TransferReceipt, sourceCheck: SourceChangeCheck?) {
        // 取り消しが戻す項目は、運ぶ直前にまだ自分が運んだそのものかを見る(`TransferOptions.expectedIdentities`)。
        if let expectedIdentity, !FileIdentity.matches(item, expectedIdentity, access: access) {
            throw FileOperationError.itemReplacedSinceOperation(item)
        }
        let environment = carrier.environment
        let mounts = FileSystem.volumes()
        var check: SourceChangeCheck?
        if carrier.isMove {
            if let refusal = changeRefusal(for: item, .move, mounts: mounts, environment: environment, access: access) { throw refusal }
            let renames = isOnSameVolume(item, target.deletingLastPathComponent(), mounts: mounts, access: access)
            // 邪魔をするロックがあるなら、触る前に断る。
            if !carrier.unlocking, renames ? isLocked(item, access: access) : containsLockedItem(item, access: access) {
                throw FileOperationError.itemLocked(item)
            }
            do {
                if renames {
                    let moved = try beginPlacing(target, placing, moving: item, access: access) { moved in
                        // 置き換えるときは、`finishPlacing` が元の項目を退けてから動かす。
                        if moved.url != item { try moveIntoPlace(item, to: moved.target, unlocking: true, access: access) }
                    }
                    return (try finishPlacing(moved, placing, from: item, written: .wholeItem, environment: environment, access: access), nil)
                }
            } catch let error as FileOperationError where error.isAcrossVolumes {
                // マウントの表では同じボリュームなのに、改名は通らなかった。下で写す。
            }
            // 時刻を使う確かめ方なら、写し始める前の時刻が要る。
            check = sourceChangeCheck(for: item, mounts: mounts)
        }
        let copied = try beginPlacing(target, placing, access: access) { copied in
            do {
                guard try FileCopyEngine.copy(from: item, to: copied, allowsCloning: carrier.allowsCloning, onBytesCopied: { carrier.tracker.addBytes($0) })
                else { throw CancellationError() }
            } catch ItemProblem.changedWhileCopying {
                // 変わったのは運ぶ元(ほかの失敗は、置く名前で伝える)。
                throw FileOperationError.sourceChangedDuringOperation(item)
            }
        }
        return (try finishPlacing(copied, placing, from: item, written: .wholeItem, environment: environment, access: access), check)
    }

    /// 別のボリュームへ写し終えた元を、1 つずつ消す。消さなかった・消せなかった項目の理由と、一部を消したか(全部消せたら nil)を同じ順で返す。写しには触らない ――
    /// 途中まで消えた元の、ただ 1 つの完全な写しかもしれない(2026-09-14 の監査で実測: 写した側を片付けて 6 ファイルを失った)。
    private nonisolated static func eraseSources(
        _ copies: [(receipt: TransferReceipt, check: SourceChangeCheck)], using carrier: Carrier, access: borrowing FileAccess
    ) -> [(reason: String, erasedSome: Bool)?] {
        func reason(_ receipt: TransferReceipt, _ error: any Error) -> String {
            FileOperationError.sourceRemainsAfterMove(item: receipt.source, reason: failureReason(error)).localizedDescription
        }
        do {
            try settleBeforeErasing(inVolumeOf: copies[0].receipt.destination, environment: carrier.environment, access: access)
        } catch {
            return copies.map { (reason($0.receipt, error), false) }
        }
        return copies.map { copy in
            var erasedSome = false
            do {
                try removeTransferredSource(
                    copy.receipt.source, copiedTo: copy.receipt.destination, changeCheck: copy.check, unlocking: carrier.unlocking,
                    onErase: { erasedSome = true }, access: access
                )
                return nil
            } catch {
                return (reason(copy.receipt, error), erasedSome)
            }
        }
    }

    /// 結合できるフォルダか(シンボリックリンク・パッケージは 1 つの項目として扱う ―― Finder も .app を結合しない)。
    nonisolated static func isMergeableFolder(_ url: URL, access: borrowing FileAccess) -> Bool {
        guard let info = try? access.info(url, followingLinks: false, [.kind, .package]).get() else { return false }
        return info.kind == .folder && info.isPackage != true
    }

    /// 結合の結果。
    nonisolated struct MergeOutcome: Sendable {
        var receipts: [TransferReceipt] = []
        /// 止まった原因(最初の失敗で止まる)。
        var failure: FailedItem?
        var wasCancelled = false
    }

    /// 結合で、運ぶ側の 1 項目をどうするか。
    enum MergeStep {
        /// 宛先に無いので写す。
        case new
        /// 両方にあるフォルダ同士なので、その中を先にまとめる。
        case descend
        /// 運ぶ側が新しいので置き換える。
        case replace
        /// 宛先の方が新しい(か同じ)ので残す。
        case keep
    }

    /// 結合の決め方(`transfer` と、尋ねる前に残る項目を数える `ConflictFacts.keptItems`)。
    nonisolated static func mergeStep(_ source: URL, onto target: URL, access: borrowing FileAccess) -> MergeStep {
        if !itemExists(at: target, access: access) { return .new }
        if isMergeableFolder(source, access: access), isMergeableFolder(target, access: access) { return .descend }
        // `a` の変更日が `b` より新しいか(結合で残す方を決める。読めなければ新しくないとみなす ―― 既存を残す側に倒す)。途中で止まった書きかけは、
        // 更新日に関わらず古い方(もう一度結合すれば、完全なものになる)。
        let isNewer: Bool
        if let first = try? access.info(source, followingLinks: false, [.timestamps]).get(), !first.isUnfinished(at: source),
           let second = try? access.info(target, followingLinks: false, [.timestamps]).get() {
            if second.isUnfinished(at: target) {
                isNewer = true
            } else {
                if let time = first.modifiedStamp, let reference = second.modifiedStamp {
                    isNewer = isLater(time, than: reference)
                } else {
                    isNewer = false
                }
            }
        } else {
            isNewer = false
        }
        return isNewer ? .replace : .keep
    }

    // MARK: - 削除まわり(ブロッキング側)

    /// 別ボリュームへ写し終えた元を消す。**フォルダは、写した先にもある項目だけを下から 1 つずつ消す**(2026-09-14 の 2 回目の監査 7)。
    ///
    /// 以前は `removeItem` で木ごと消していたので、写し終えてから消し終えるまでの間に元のフォルダへ作られた項目(ダウンロードの続き、
    /// 他のアプリの書き出し)も消え、どこにも残らなかった。写した先に無い項目が残れば、その親は空でないので消えず、元は残り
    /// 「元を消せなかった」として伝わる(両方に残る側に倒れる)。種類が入れ替わった項目にも触らない。**リンクは辿らない**(lstat・unlink)。
    /// 最初の失敗で止める(`removeItem` と同じ。消した分は写した先にある)。
    ///
    /// **名前は `readdir` で取る**(2026-09-15 の 3 回目の監査)。`FileManager.contentsOfDirectory` は APFS の上でも `._*` を返さない(実測)ので、
    /// 以前は元の `._` ファイルが消す対象に入らず、`._` だけが残ったフォルダへ `rmdir` を呼んでいた(カーネルが孤立した AppleDouble を
    /// 片付ける経路。exFAT の使い捨てボリュームでその `rmdir` が戻らなくなり、Finder ごと固まった ―― 原因は未確定)。
    /// **フォルダは中が空だと確かめてから `rmdir` する**(`FileAccess.remove` の `.emptyFolderOnly`)。`._` は同じフォルダの中で最後に消す
    /// (本体を消すと対の `._` もカーネルが消すので、先に `._` だけを消して本体の拡張属性を失う形を作らない)。
    ///
    /// - Parameter changeCheck: **写した後に変わった元のファイル・リンクは消さずに止める**(3 回目の監査。`MoveVerification` は置く前に
    ///   1 回見るだけなので、その後の保存・ダウンロードの完了を消していた)。確かめ方はボリュームで変わる(`SourceChangeCheck`)。
    ///   フォルダは見ない(自分が中を消すと ctime が変わる)。同じ木の中のハードリンクの兄弟は、片方を消すと残りの ctime も変わるので
    ///   失敗として残る(残す側に倒れるだけ)。
    /// - Parameter onErase: 1 つ消すたびに呼ぶ。
    nonisolated static func removeTransferredSource(
        _ source: URL, copiedTo copy: URL, changeCheck: SourceChangeCheck = .matchesContents, unlocking: Bool = false,
        onErase: () -> Void = {}, access: borrowing FileAccess
    ) throws {
        let fields: ItemFields = [.kind, .size, .timestamps, .flags]
        // ロックは消す直前にその項目だけ外し、消せずに残ったら掛け直す(消えたものには何もしない)。
        var unlocked: [URL] = []
        defer { for url in unlocked { setLocked(url, true, access: access) } }
        func unlock(_ url: URL, _ info: ItemInfo, _ access: borrowing FileAccess) throws {
            guard info.flags?.contains(.immutable) == true else { return }
            guard unlocking, setLocked(url, false, access: access) else { throw FileOperationError.itemLocked(url) }
            unlocked.append(url)
        }
        // (相対パス, 子を積み終えたか)。子を積んだフォルダは帰りがけにもう一度出てきて、そこで消す。
        var pending: [(relative: String, expanded: Bool)] = [("", false)]
        while let (relative, expanded) = pending.popLast() {
            // パスから URL を作るだけ(ファイルに触らない ―― 向きは下の lstat の答えで見る)。
            let sourceURL = relative.isEmpty ? source : URL(filePath: source.path + "/" + relative, directoryHint: .notDirectory)
            let copyURL = relative.isEmpty ? copy : URL(filePath: copy.path + "/" + relative, directoryHint: .notDirectory)
            let original: ItemInfo
            switch access.info(sourceURL, followingLinks: false, fields) {
            case .success(let info): original = info
            case .failure(.notFound): continue
            case .failure(let problem): throw problem
            }
            // 写しが無い・読めない・種類が違うなら、元が唯一の実体かもしれない。消さずに止める(2026-12-26)。
            let copied = try access.info(copyURL, followingLinks: false, fields).get()
            let isDirectory = original.kind == .folder
            guard original.kind == copied.kind else { throw FileOperationError.sourceChangedDuringOperation(source) }
            if isDirectory, !expanded {
                try unlock(sourceURL, original, access)
                pending.append((relative, true))
                // 積む順の逆に取り出されるので、`._` を先に積んで後に消す。
                let names = try directoryEntryNames(copyURL, access: access).sorted { $0.hasPrefix("._") && !$1.hasPrefix("._") }
                pending.append(contentsOf: names.map { (relative.isEmpty ? $0 : relative + "/" + $0, false) })
                continue
            }
            if !isDirectory {
                // 元の 1 項目(フォルダ以外)が、写した後に変わったとみなすか。`copied` は写した側の同じ項目。大きさはどの確かめ方でも比べる(写しが欠けていれば、元が唯一の完全な実体)。
                let sourceChanged: Bool
                if original.kind == .file, original.size != copied.size {
                    sourceChanged = true
                } else {
                    switch changeCheck {
                    case .matchesContents:
                        sourceChanged = false
                    case let .changedSince(reference):
                        if let changed = original.statusChangedStamp {
                            sourceChanged = isLater(changed, than: reference)
                        } else {
                            sourceChanged = false
                        }
                    case .matchesCopy:
                        // FAT・exFAT にリンクは無いので普通のファイルだけを比べる。
                        if original.kind == .file {
                            if let a = original.modifiedStamp, let b = copied.modifiedStamp {
                                let difference = nanoseconds(a) - nanoseconds(b)
                                sourceChanged = abs(difference) > modificationDateToleranceNanoseconds
                            } else {
                                sourceChanged = true
                            }
                        } else {
                            sourceChanged = false
                        }
                    }
                }
                if sourceChanged
                    || (changeCheck == .matchesContents && original.kind == .file
                        && MoveVerification.looksIdentical(source: sourceURL, destination: copyURL, access: access) != true) {
                    throw FileOperationError.sourceChangedDuringOperation(FileSystem.fileURL(path: sourceURL.path, isFolder: false))
                }
                try unlock(sourceURL, original, access)
            }
            // フォルダは、空でなければ消さずに `.inUse`(「使用中」)で止まる。
            try access.remove(sourceURL, isDirectory ? .emptyFolderOnly : .fileOnly)
            onErase()
        }
    }

    /// フォルダの中の名前(`.` と `..` を除き、**`._*` も含めて** ―― 窓口の一覧の `includesSystemCompanions`、`readdir`)。開けなければ投げる。
    nonisolated static func directoryEntryNames(_ folder: URL, access: borrowing FileAccess) throws -> [String] {
        try access.list(folder, ListOptions(includesHidden: true, includesSystemCompanions: true)).map(\.name)
    }

    /// 別ボリュームへ写した元を消す前に、写した後に元が変わっていないかをどう確かめるか(`removeTransferredSource`)。
    nonisolated enum SourceChangeCheck: Equatable {
        /// 大きさと中身の 3 か所を写しと比べる(元がネットワークにあり、日時はサーバの都合で差し替わる。`MoveVerification`)。
        case matchesContents
        /// この時刻(写し始める前)より後に ctime が変わった元を残す。ctime を利用者やアプリが書き換えられないボリューム(APFS・HFS+ など)。
        /// 更新日時を保つ書き込み(Finder のコピー、`cp -p`)も ctime は今になるので捕まえる。
        case changedSince(ItemTimestamp)
        /// 大きさと更新日時を写しと比べる。**FAT・exFAT は ctime が更新日時そのもの**(2026-09-15 の 4 回目の監査で実測: `touch -t` で
        /// 更新日時を 1 時間前・3 時間後に動かすと ctime も同じだけ動く。Apple の msdosfs も `va_change_time = va_modify_time`)なので
        /// 時刻と比べられない。比べると、未来の日時のファイル(カメラの時計のずれ、ローカル時刻で書く FAT32 を持って西へ移動した)は
        /// 毎回「変わった」になって移動が 1 件目で止まり、過去の日時を保つ上書きは見逃して新しい中身ごと消していた。
        /// copyfile は更新日時を写すので、写した後に変わっていなければ一致する(宛先の粒度で切り捨てられる分は許す)。
        case matchesCopy
    }

    /// 写しの更新日時が元とずれてよい幅。FAT32 の粒度(2 秒、切り捨て)。exFAT は 10ms、HFS+ は 1 秒。
    nonisolated static let modificationDateToleranceNanoseconds: Int64 = 2_000_000_000

    /// `source` を別ボリュームへ運ぶときの確かめ方。**時刻を使う場合は写し始める前に呼ぶ**(その時点の時刻を控える)。
    nonisolated static func sourceChangeCheck(for source: URL, mounts: VolumeTable) -> SourceChangeCheck {
        // ctime が時刻として比べられないファイルシステム(FAT・exFAT)は窓口の表が知っている(`VolumeTraits.tracksStatusChange`)。
        let traits = mounts.traits(of: source)
        guard traits.trustsModificationDate else { return .matchesContents }
        if !traits.tracksStatusChange { return .matchesCopy }
        return .changedSince(currentRealTime())
    }

    /// 今の時刻(ファイルシステムの ctime と比べる)。
    nonisolated static func currentRealTime() -> ItemTimestamp {
        var now = timespec()
        clock_gettime(CLOCK_REALTIME, &now)
        return ItemTimestamp(now)
    }

    private nonisolated static func isLater(_ time: ItemTimestamp, than reference: ItemTimestamp) -> Bool {
        time.seconds != reference.seconds ? time.seconds > reference.seconds : time.nanoseconds > reference.nanoseconds
    }

    private nonisolated static func nanoseconds(_ time: ItemTimestamp) -> Int64 {
        Int64(time.seconds) * 1_000_000_000 + Int64(time.nanoseconds)
    }

    /// 失敗を利用者に見せる短い文へ(表 2 の 21: 窓口の答え `ItemProblem` は表示言語の短い文、ほかは今までどおりその説明)。
    nonisolated static func failureReason(_ error: any Error) -> String {
        PosixFailure.reason(error)
    }

    /// OS と窓口の失敗を、`item` についての操作の失敗へ揃える(同じ失敗は、どの操作でも同じ文になる)。中止・書庫の失敗などはそのまま。
    nonisolated static func failure(_ error: any Error, item: URL) -> any Error {
        guard error is ItemProblem || [NSPOSIXErrorDomain, NSCocoaErrorDomain].contains((error as NSError).domain) else { return error }
        let problem = ItemProblem(foundationError: error)
        return switch problem {
        case .changedWhileCopying: FileOperationError.sourceChangedDuringOperation(item)
        case .timedOut(let seconds): FileOperationError.timedOut(seconds: seconds)
        case .other(let message): FileOperationError.failedWithReason(item: item, reason: message)
        default: FileOperationError.posixFailure(item: item, errnoCode: problem.representativeErrno)
        }
    }

    // MARK: - 消してよいか(ブロッキング側)

    /// `item`(フォルダなら中のフォルダも)のうち、中身を消せない最初のフォルダ(読めない・書けない・入れない)。無ければ nil。
    /// **リンクの先へは入らない**(lstat。`removeItem` はリンク自体しか消さない)。名前は `readdir` で取る(`._*` も。`directoryEntryNames`)。
    /// 自分のスタックで歩く(深い木でスレッドのスタックを使い切らない)。
    ///
    /// 積むのは**フォルダ(と種類の分からないもの)だけ**(`readdir` の `d_type`。2026-10-05 の監査 A1-4)。以前はファイルも全部積んで 1 つずつ
    /// lstat していたので、100 万項目の平らなフォルダでは全部のパスを一度に抱えた(100〜200 MB)。種類の分からないボリュームでは今までどおり
    /// lstat で見分ける。
    nonisolated static func firstUnremovableFolder(under item: URL, access: borrowing FileAccess) -> URL? {
        var pending = [item]
        while let url = pending.popLast() {
            guard let info = try? access.info(url, followingLinks: false, [.kind, .accessibility]).get(), info.kind == .folder else { continue }
            guard info.isReadable == true, info.isWritable == true, info.isTraversable == true,
                  let entries = try? access.list(url, ListOptions(includesHidden: true, includesSystemCompanions: true), [.kind])
            else {
                return FileSystem.fileURL(path: url.path, isFolder: true)  // lstat でフォルダと確かめた
            }
            // 積むのはフォルダだけ(種類は一覧が `d_type` で読む。分からないボリュームでは一覧が lstat で見分ける)。
            for entry in entries where entry.info.kind == .folder {
                pending.append(entry.url)
            }
        }
        return nil
    }

    /// macOS が要るフォルダか: ホームフォルダ・その標準のフォルダ(書類・デスクトップ・ダウンロード・ライブラリ・ムービー・ミュージック・
    /// ピクチャ・パブリック・アプリケーション)と、`/Users` `/Applications` `/Library` `/System`(2026-10-04 の監査 FBA-11)。Finder も
    /// これらをゴミ箱へ入れない。ツリーでは根の行(ホーム)を淡色にしていたが、`/` や `/Users` を許可して右ペインに出すと同じフォルダが
    /// ふつうの行として並び、ゴミ箱・すぐに削除・名前の変更が効いた。**パスの文字列だけで見る**(ファイルに触らない。画面の淡色にも使う)。
    /// 起動ボリュームのデータ側の書き方(`FileBrowserState.dataVolumePrefix` を頭に付けたもの)も同じものとして扱う。
    ///
    /// **綴りの違い(大文字小文字・NFC/NFD)は畳んで比べる**(「同じかもしれない」の鍵 `PlaceKey.Candidate`。2026-10-04 のレビュー R3-2)。「置き換える」の宛先は運ぶ元の
    /// 綴りのまま届き(`movies` を写すと `~/movies`)、移動の打ち込み(「フォルダへ移動」)で開いたフォルダの一覧は打ち込んだ綴りで並ぶ
    /// (`/users/…/Movies`)。どちらも大文字小文字を区別しないボリューム(APFS の既定)では同じ項目なので、綴りどおりに比べると守りを
    /// 素通りした。区別するボリュームでは別の項目を断りうるが、ホームの標準のフォルダと同じ綴りの名前に限られ、断る側へ倒れるだけ。
    nonisolated static func isProtectedLocation(_ url: URL) -> Bool {
        isProtectedLocation(path: url.path)
    }

    /// パスの文字列版(`URL(fileURLWithPath:)` は向きを知らないとパスへ stat するので、文字列で持っている所はこちら。自動リネームの走査)。
    nonisolated static func isProtectedLocation(path: String) -> Bool {
        protectedLocationKeys.contains(PlaceKey.Candidate(path: path))
    }

    /// `isProtectedLocation` の一覧(`PlaceKey.Candidate` の形)。実際のホームから組み立てる(サンドボックスの `homeDirectoryForCurrentUser` はコンテナ)。
    nonisolated static let protectedLocationKeys: Set<PlaceKey.Candidate> = {
        let home = PlaceKey.trimmingTrailingSlashes(FileBrowserListing.realHomeDirectory().path)
        let standard = ["Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
        return Set(([home] + standard.map { home + "/" + $0 } + ["/Users", "/Applications", "/Library", "/System"]).map { PlaceKey.Candidate(path: $0) })
    }()

    // MARK: - ロック(ブロッキング側)

    /// Finder の「ロック」(`uchg`)が掛かっているか。**リンクを辿らない**(lstat)。
    nonisolated static func isLocked(_ url: URL, access: borrowing FileAccess) -> Bool {
        (try? access.info(url, followingLinks: false, [.flags]).get())?.flags?.contains(.immutable) == true
    }

    /// ロックを掛ける・外す。**リンクを辿らない**(窓口の `setInfo` の `locked` ―― lchflags。リンク先のロックを外してしまわない)。成功なら true。
    @discardableResult
    nonisolated static func setLocked(_ url: URL, _ locked: Bool, access: borrowing FileAccess) -> Bool {
        (try? access.setInfo(url, ItemInfoChange(locked: locked))) != nil
    }

    /// 外したロックを、まだそこにあるものだけ掛け直す。
    private nonisolated static func relock(_ urls: some Sequence<URL>, access: borrowing FileAccess) {
        for url in urls where itemExists(at: url, access: access) { setLocked(url, true, access: access) }
    }

    /// その項目自身か、フォルダなら中のどれかがロックされているか(見つけた時点で打ち切る)。
    nonisolated static func containsLockedItem(_ url: URL, access: borrowing FileAccess) -> Bool {
        isLocked(url, access: access) || !lockedItems(atOrUnder: url, stopAtFirst: true, access: access).isEmpty
    }

    /// その項目自身と、フォルダなら中のロックされた項目。**シンボリックリンクの先へは入らない**
    /// (`removeItem` はリンク自体しか消さないので、リンク先のロックを外す理由が無い。qooLibrary でレビューにより発見)。
    nonisolated static func lockedItems(atOrUnder url: URL, stopAtFirst: Bool = false, access: borrowing FileAccess) -> [URL] {
        var result: [URL] = isLocked(url, access: access) ? [url] : []
        if stopAtFirst, !result.isEmpty { return result }
        guard access.kind(of: url, followingLinks: false) == .folder else { return result }
        // 隠し項目・パッケージの中も(今までの `enumerator(options: [])` と同じ)。
        try? access.forEachItem(
            in: url, .wholeTree, [.flags]
        ) { child in
            guard child.info.flags?.contains(.immutable) == true else { return .continue }
            result.append(child.url)
            return stopAtFirst ? .stop : .continue
        }
        return result
    }

    /// `url` が `paths` のどれかそのもの・その祖先・その中か(ビューアで開いている本との照合。`FileBrowserOperations.openBookConflict` と
    /// 自動リネームの「元の名前に戻す」の共通の規則)。パスの文字列だけで見る(ファイルに触らない。メインから呼ばれる)。
    ///
    /// **綴りの違いは畳んで比べる**(`PlaceKey.Candidate`。2026-10-04 のレビュー R3-1)。以前は綴りどおりの前方一致だったので、「フォルダへ移動」で
    /// 打ち込んだ綴り(`~/books`)で開いた一覧の項目と、ディスクの綴り(`~/Books/…`)で開いている本が別のものに見え、名前の変更・移動・
    /// ゴミ箱が開いている本を通した。大文字小文字を区別するボリュームでは別の項目を断りうるが、断る側へ倒れるだけ(メインでは実体を確かめ
    /// られない)。実体で確かめられる「置き換える」の守りは `replacedItemOverlaps`。
    nonisolated static func overlaps(_ url: URL, anyOf paths: [String]) -> Bool {
        guard !paths.isEmpty else { return false }
        return overlaps(PlaceKey.Candidate(path: url.path), anyOf: paths.map { PlaceKey.Candidate(path: $0) })
    }

    /// `overlaps` の鍵どうしの版(同じ一覧を何度も比べる所は先に鍵にしておく)。
    nonisolated static func overlaps(_ key: PlaceKey.Candidate, anyOf keys: [PlaceKey.Candidate]) -> Bool {
        keys.contains { $0.mayOverlap(key) }
    }

    // パスを照合するときの鍵(末尾のスラッシュ・データ側の頭・大文字小文字の畳み。2026-10-04 のレビュー R3-1・R3-2)は、共通部品の
    // `PlaceKey.Candidate` が引き取った(2026-12-13)。ここにあった `comparisonKey` は `/private` の var・tmp・etc を外さなかったが、
    // `PlaceKey` は外す ―― 候補が本当に同じ場所の組で増えるだけで、答えは実体(`FileIdentity`)で確かめるので変わらない。
    // 大文字小文字を `folding(.caseInsensitive)` で `lowercased()` より広く畳む理由(`ß` と `ss`)と、広すぎて当たったぶんの扱い
    // (メインの照合では断る側へ倒れ、ファイルに触れる照合は実体で確かめ直す)は今のまま。NFC/NFD は鍵の側で NFC にそろえる。

    /// 「置き換える」の相手 `target` が `paths`(ビューアで開いている本)のどれかそのもの・その祖先・その中か。**ファイルに触る**ので FileSystem の
    /// 上で呼ぶ(`checkConflict`)。
    ///
    /// 2026-10-04 のレビュー R3-1。宛先は運ぶ元の綴りのまま(`folder + item.lastPathComponent`)で、衝突は lstat で見るので、大文字小文字を
    /// 区別しないボリューム(APFS の既定)では `BOOK.zip` を写しても `book.zip` との衝突になる。以前の守りは綴りどおりの文字列の比べ
    /// (`overlaps` の旧版)だったので、開いている本(ディスクの綴り)と別の項目に見え、開いている本をゴミ箱(ゴミ箱の無い場所では
    /// 完全削除)へ送った ―― FBA-1 で防ぎたかった結果そのもの。綴りが畳んで一致したら実体(`FileIdentity`)で確かめるので、区別する
    /// ボリュームの別の項目(`a.zip` と `A.zip`)は断らない。
    ///
    /// **親のシンボリックリンクを解いた綴りでも比べる**(2026-10-05 の監査 A1-2)。本を Finder から開き(実在のパス)、ファイルブラウザでは
    /// リンクを経たフォルダ(「フォルダへ移動」で打ったリンク、`/tmp` と `/private/tmp`)に居ると、同じ項目が別の綴りで届き、上の畳みでは
    /// 当たらなかった。解くのは親だけ(項目そのものがリンクなら、置き換えで消えるのはリンクで本ではない)。開いている本の親は同じものが
    /// 多い(画像を直接開いた本は最大 1000 枚が同じフォルダ)ので、解くのは親ごとに 1 回。
    ///
    /// 比べる前に綴りと畳んだ鍵を 1 度だけ作る(A1-1。以前は組ごとに 6 回の正規化と 2 回の畳みを繰り返し、衝突 1 件あたり開いているページ
    /// 1000 枚ごとに約 2.4 ms かかった)。鍵で当たった組だけ `isSameItemOrInside` で実体を確かめる。
    nonisolated static func replacedItemOverlaps(_ target: URL, anyOf paths: [String], access: borrowing FileAccess) -> Bool {
        guard !paths.isEmpty else { return false }
        var resolvedParents: [String: String] = [:]
        let targetForms = comparisonForms(of: target, resolvedParents: &resolvedParents, access: access)
        for other in paths {
            let open = URL(fileURLWithPath: other, isDirectory: false)
            for openForm in comparisonForms(of: open, resolvedParents: &resolvedParents, access: access) {
                // どちらかがもう一方そのもの・その中でありうるか(畳んだ鍵で。外れなら確かめるまでもなく重ならない)。
                for targetForm in targetForms where openForm.key.mayOverlap(targetForm.key) {
                    if isSameItemOrInside(openForm.url, targetForm.url, access: access) || isSameItemOrInside(targetForm.url, openForm.url, access: access) {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// `replacedItemOverlaps` が比べる 1 つの綴り(書いてあるとおり / 親のリンクを解いたもの)と、その比べるための形。
    private nonisolated struct ComparisonForm {
        let url: URL
        let key: PlaceKey.Candidate

        init(_ url: URL) {
            self.url = url
            key = PlaceKey.Candidate(PlaceKey(url))
        }
    }

    /// `url` の綴り: 書いてあるとおりと、親のシンボリックリンクを解いたもの(違うときだけ)。**ファイルに触る**(親の realpath)。
    private nonisolated static func comparisonForms(
        of url: URL, resolvedParents: inout [String: String], access: borrowing FileAccess
    ) -> [ComparisonForm] {
        let written = ComparisonForm(url)
        let parent = url.deletingLastPathComponent().path
        let resolvedParent: String
        if let cached = resolvedParents[parent] {
            resolvedParent = cached
        } else {
            resolvedParent = ItemFacts.resolvingLinks(URL(filePath: parent, directoryHint: .isDirectory), access: access).reached.path(percentEncoded: false)
            resolvedParents[parent] = resolvedParent
        }
        let resolved = URL(fileURLWithPath: resolvedParent, isDirectory: true).appendingPathComponent(url.lastPathComponent)
        guard PlaceKey(resolved) != PlaceKey(url) else { return [written] }
        return [written, ComparisonForm(resolved)]
    }

    /// `inner` が `outer` そのものかその中か。**ファイルに触る**(FileSystem の上で)。場所の鍵(`PlaceKey`)で当たれば真。大文字小文字を畳んで
    /// 当たったら(`PlaceKey.Candidate`)、`inner` を `outer` の深さで切ったパスと `outer` が同じ実体かを lstat で確かめる(リンクは辿らない)。
    /// **確かめられなければ真**(断る側。ここに来るのは綴りが畳んで一致したときだけ)。
    nonisolated static func isSameItemOrInside(_ inner: URL, _ outer: URL, access: borrowing FileAccess) -> Bool {
        let innerKey = PlaceKey(inner)
        let outerKey = PlaceKey(outer)
        if innerKey.isAtOrUnder(outerKey) { return true }
        guard PlaceKey.Candidate(innerKey).isAtOrUnder(PlaceKey.Candidate(outerKey)) else { return false }
        // 大文字小文字の畳みは区切りの `/` を変えないので、成分の数で切れる。lstat には**元の書き方**を使う(鍵の形は、データ側の頭や
        // `/private` を外してあり、ファームリンクの無い場所では実在しない)。外した頭の成分の数だけ、元の書き方の側で先へずらして切る。
        let depth = outerKey.depth
        let written = inner.path.split(separator: "/")
        // `.`・`..` を含む書き方は鍵の側で畳まれて成分の数が合わない(ファイル操作の URL には現れない)。確かめられないので断る側へ。
        guard !written.contains(where: { $0 == "." || $0 == ".." }) else { return true }
        let dropped = written.count - PlaceKey.spelling(of: inner.path).split(separator: "/").count
        guard dropped >= 0 else { return true }
        let cut = URL(fileURLWithPath: "/" + written.prefix(dropped + depth).joined(separator: "/"), isDirectory: false)
        guard let cutIdentity = FileIdentity.of(cut, access: access), let outerIdentity = FileIdentity.of(outer, access: access) else { return true }
        return cutIdentity == outerIdentity
    }

    /// `a` と `b` が同じ項目か(運ぶ元と宛先が同じ場所か)。**ファイルに触る**(FileSystem の上で)。場所の鍵が等しければ真。大文字小文字を畳んで
    /// 等しければ(`PlaceKey.Candidate`)同じ実体かで決める。**確かめられなければ偽**(同じ場所として何もしないのは、確かなときだけ)。
    nonisolated static func isSameEntry(_ a: URL, _ b: URL, access: borrowing FileAccess) -> Bool {
        if PlaceKey(a) == PlaceKey(b) { return true }
        return PlaceKey.Candidate(path: a.path) == PlaceKey.Candidate(path: b.path) && ItemFacts.isSameEntry(a, b, access: access)  // 同じ実体か(デバイスとファイル番号)は窓口 B(2026-12-13 まで自前の lstat)
    }

    /// `path` の文字列だけで、マウントポイントそのものか配下にマウントポイントを含むかを答える(ファイルに触らない。画面の淡色用)。
    nonisolated static func containsMountPoint(path: String, mounts: VolumeTable) -> Bool {
        mounts.containsMountPoint(atOrUnder: path)
    }

    /// シンボリックリンク自体も「ある」と数える(fileExists はリンクを辿るので、リンク切れを「無い」と誤る)。
    nonisolated static func itemExists(at url: URL, access: borrowing FileAccess) -> Bool {
        access.exists(url, followingLinks: false)
    }

    /// 名前の違いが大文字小文字と Unicode の正規化(NFC / NFD)だけか(改名の「自分自身」の判定)。
    ///
    /// **同じ実体を指すだけでは足りない**(2026-09-14 の監査)。同じフォルダの中のハードリンクの兄弟も同じ inode なので、
    /// 以前は `a.txt` → `b.txt`(b が a のハードリンク)を「自分自身」として素の rename(2) に回し、rename(2) は同じ実体への
    /// 改名を**何もせずに成功**として返す(POSIX)ので、名前は変わらないまま「変えた」と報告し、取り消しの記録も積んでいた。
    /// Swift の `==` は正規化の違いを同じと見るので、大文字小文字をそろえて比べれば足りる。
    ///
    /// そろえ方はパスの照合の鍵(`PlaceKey.Candidate`)と同じ `folding(.caseInsensitive)`(2026-10-04 のレビューの R3-4 でそろえた。以前は
    /// `lowercased()`)。大文字小文字を区別しない APFS は `straße` と `strasse` を同じ名前として扱う(lstat が同じ実体を返し、rename(2) で
    /// 名前が変わる ―― 2026-10-04 に実測)ので、「自分自身への改名」もこれと同じ畳み方で見る。`lowercased()` のときはこの改名を排他の
    /// 改名(RENAME_EXCL)へ回していたが、APFS はそれでも通した(実測。結果は変わらない ―― テスト `sharpSToDoubleSRenameSucceeds`)。
    /// 呼び出し側は先に同じ実体か(`ItemFacts.isSameEntry`)を確かめるので、畳み方が広くなっても別の項目を素の rename(2) へ回すのは、
    /// 区別するボリュームで `ß`/`ss` だけが違うハードリンクの兄弟どうしのときだけ(`a`/`A` で既にあった形)。
    nonisolated static func namesDifferOnlyInCaseOrNormalization(_ a: String, _ b: String) -> Bool {
        FileNameValidation.foldedForComparison(a) == FileNameValidation.foldedForComparison(b)
    }
}

// MARK: - 起動時の復旧

extension FileItems {
    /// 「置き換える」の途中で見失った項目を元の場所へ戻し、戻した結果を返す(表 3 の recoverAtLaunch。以前の
    /// `ReplaceBackupRecovery.runAtLaunch()` の戻す手順)。メインの外で ―― 退避先が応答しない共有のことがある。知らせ(アラートと
    /// 文言)は機能の側の `ReplaceBackupRecovery`。
    nonisolated static func recoverAtLaunch(journal: ReplaceBackupJournal = .shared) async -> [ReplaceBackupJournal.Outcome] {
        await FileSystem.run { access in journal.recoverAll(access: access) }
    }
}
