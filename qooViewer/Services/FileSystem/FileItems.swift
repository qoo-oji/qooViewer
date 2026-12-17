import Foundation

/// **ファイルブラウザのファイル操作はすべてここを通る**(改善要望7 段階 2、2026-09-13。
/// qooLibrary の `FileItems` を、qooViewer の計画 §2.3 に合わせて写したもの)。
///
/// ■ 状態を持たない actor
/// 各メソッドの本体は「段取り」だけで、ブロッキングする仕事(FileManager・stat・copyfile)は
/// **必ず `FileSystem.run` の中**で行う(`FileSystem` の型コメント: 協調プールを塞ぐとアプリの async 処理が
/// 全部止まる)。`FileSystem.run` は呼び出し元を必ず中断させるので、I/O のあいだこの actor も
/// 手放される。状態を 1 つも持たないので手放しても正しさは損なわれず、**1 件のハング(応答しない共有)が
/// 他の操作を巻き添えにしない**。代わりに同時に走る操作が交錯しうるが、`RENAME_EXCL` / `COPYFILE_EXCL` が
/// 「取りこぼした衝突で健康なファイルを書き潰す」ことを構造的に防ぐので、最悪でも EEXIST で済む。
///
/// 見分け方: `@Sendable` なクロージャ(FileSystem.run の中)から呼べるのは static / nonisolated だけなので、
/// **この型の static メンバは「ブロッキング側」、素のメソッドは「段取り側」**と読める。
///
/// ■ 決めごとの出典
/// 実測の根拠はすべて qooLibrary(docs/plans/file-browser-study.md §4.2 の表)。個々の理由は各所のコメント。
actor FileItems {
    private let environment: FileOperationEnvironment
    /// false で必ず実コピーにする。**テストのための逃げ道**(進捗・中止・元の検証は、クローンできない
    /// 経路でしか通らない)。本番は既定のまま。
    private let allowsCloning: Bool
    /// 変えたことの知らせ先(`FileSystemChange` の型コメント)。**操作が済むたびに、済んだ分だけ**を渡す(一部だけ済んだ操作も)。
    /// 書き換えない値なので「状態を持たない」は変わらない。アプリの `shared` だけが `FileSystemChangeCenter.shared` へ繋ぎ、
    /// テストの作るインスタンスは繋がない(nil)。
    let changeObserver: (@Sendable (FileSystemChange) -> Void)?

    init(
        environment: FileOperationEnvironment = .live, allowsCloning: Bool = true,
        changeObserver: (@Sendable (FileSystemChange) -> Void)? = nil
    ) {
        self.environment = environment
        self.allowsCloning = allowsCloning
        self.changeObserver = changeObserver
    }

    /// ゴミ箱へ送る操作の期限。UI の文脈が無いプロセスでは `NSWorkspace.recycle` の完了ハンドラが
    /// 永久に来ない(qooLibrary 実測)ので、待つのをやめられるようにする。
    nonisolated static let trashTimeout: Duration = .seconds(120)

    // MARK: - 書き上げたファイルを置く

    /// 窓口の一時の場所(`TemporaryKind.forPlacing`)で書き上げたファイルを、`destination` の名前で置く(2026-10-11 の規約監査で書き出しの
    /// 置き方をここへ。段 5 で表紙の書き出し・画像の保存・保存データと規則の書き出しも ―― 計画 fs-commonization の表 2 の 8・14)。
    /// 同名のファイルがあれば置き換える(置き換えるかは呼び出し側が利用者に尋ね済み ―― 保存パネル・書き出しの確認)。**消してから移さない**:
    /// `replaceItemAt` は差し替えに失敗したら元のファイルを残す(表紙の書き出しの 2026-09-13 の監査。以前は先に消していて、移せないと
    /// 前の控えだけが消えた)。置けなかったら投げ、一時の項目は持ち主が手放したときに消える。
    ///
    /// 以前は書き出し側が `FileManager` で直に置き換えていて、`FileSystemChange` が出なかった ―― 開いているファイルブラウザ・
    /// サイドパネルの一覧が、FSEvents の届かないネットワークボリュームでは新しいファイルを出さなかった。
    ///
    /// 知らせは `created` だけ(`replaced` にしない)。`replaced` は「そこにあった本の保存データは新しい項目のものではない」として
    /// 付け替え役が保存データを消す合図だが、書き出しの置き換えは同じ本を作り直す使い方(cbz を開いて同じ場所へ cbz で書き出す)が
    /// 普通にあり、以前もここで保存データを消していなかった(中身が変わったことは、次に開いたときに指紋で分かる ―― ContentFingerprint)。
    func place(_ finished: TemporaryFile, at destination: URL) async throws {
        let temporaryURL = finished.url
        try await FileSystem.run { access in
            do {
                if access.exists(destination, followingLinks: true) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporaryURL)
                } else {
                    try FileManager.default.moveItem(at: temporaryURL, to: destination)
                }
            } catch {
                // 置けなかったら、失敗を伝える前に書き上げたものを消し終える(手放すのを待つと、結果が出た後も少しの間残る)。
                finished.discard(using: access)
                throw error
            }
        }
        finished.didPlace()
        changeObserver?(FileSystemChange(created: [destination]))
    }

    /// `data` を窓口の一時の場所(`TemporaryKind.forPlacing`)で書き上げてから `destination` へ置く(表 2 の 14: ビューアの画像の保存・
    /// 保存データと規則の書き出し。以前は保存パネルで選んだ場所へ `Data.write(.atomic)` で直に書き、置いたことを知らせなかった)。
    /// 同じ名前があれば置き換える(保存パネルで「置き換える」を選んだ後)。失敗したら書きかけを消し終えてから投げる。
    func place(_ data: Data, at destination: URL) async throws {
        let temporary = try await FileSystem.run { access in
            let temporary = try access.temporaryFile(.forPlacing(at: destination), extension: destination.pathExtension)
            do {
                try access.write(data, to: .temporary(temporary))
            } catch {
                temporary.discard(using: access)
                throw error
            }
            return temporary
        }
        try await place(temporary, at: destination)
    }

    // MARK: - ゴミ箱へ送れるか

    /// `items` をゴミ箱へ送れるか(1 つでもゴミ箱の無い場所にあれば false ―― `TrashAvailability.hasTrash(forAll:)`)。
    /// 「ゴミ箱に入れる」で、ゴミ箱が無いので完全に削除すると尋ねるか、衝突の確認で「置き換えると元はすぐ消える」と書くかを機能が決める材料
    /// (計画 fs-commonization の表 3「canTrash」。以前は `FileBrowserOperations.hasTrash` と `FileOperationEnvironment.hasTrash` の
    /// 2 つの差し替え口に分かれていた ―― テストでゴミ箱を無しにすると、確認の文と実際の動きが同じ答えになる)。
    func canTrash(_ items: [URL]) async -> Bool {
        let environment = environment
        return await FileSystem.run { _ in TrashAvailability.hasTrash(forAll: items, using: environment.hasTrash) }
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
            let parent = url.deletingLastPathComponent()
            guard Self.itemExists(at: parent) else { throw FileOperationError.itemMissing(parent) }
            try FileOperationPreflight.checkWritable(parent, access: access)
            guard !Self.itemExists(at: url) else { throw FileOperationError.alreadyExists(url) }
            do {
                try access.createFolder(url, intermediate: false, failsIfExists: true)
            } catch {
                // 確かめてから作るまでの間に誰かが作った場合も、ここで「既にある」として断る。
                if Self.itemExists(at: url) { throw FileOperationError.alreadyExists(url) }
                throw error
            }
            return url
        }
        changeObserver?(FileSystemChange(created: [created]))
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
        let outcome = await FileSystem.run { (access: borrowing FileAccess) -> TransferOutcome in
            var outcome = TransferOutcome()
            for item in items {
                do {
                    let placed = try Self.makeAlias(of: item, naming: naming, access: access)
                    outcome.receipts.append(TransferReceipt(
                        source: item, destination: placed, replacedItemInTrash: nil, identity: FileIdentity.of(placed, access: access)
                    ))
                } catch {
                    outcome.failures.append(FailedItem(url: item, reason: error.localizedDescription))
                }
            }
            return outcome
        }
        if !outcome.receipts.isEmpty {
            changeObserver?(FileSystemChange(created: outcome.receipts.map(\.destination)))
        }
        return outcome
    }

    /// エイリアスを書く途中の一時ファイルの名前の頭(`FileBrowserListing.appWorkingItemPrefix` で始まるので一覧に出ない)。
    nonisolated static let aliasTemporaryFilePrefix = ".qooViewer-alias-"

    /// 1 つぶん(`makeAliases`)。**名前を決めてから書かない**: `URL.writeBookmarkData` は宛先にあるファイルを黙って置き換えるので、
    /// 決めてから書くまでの間に誰かが同じ名前を作ると上書きする。隠した一時ファイルへ書いてから、宛先があれば失敗する改名
    /// (`exclusiveRename`)で置き、塞がっていれば次の番号で試す(圧縮の `ZipCompressor.compress` と同じ)。
    nonisolated static func makeAlias(
        of item: URL, naming: (_ shownName: String, _ isTaken: (String) -> Bool) -> String, access: borrowing FileAccess
    ) throws -> URL {
        let folder = item.deletingLastPathComponent()
        guard itemExists(at: item) else { throw FileOperationError.itemMissing(item) }
        try FileOperationPreflight.checkWritable(folder, access: access)
        let data = try access.bookmark(for: item, use: .aliasFileContents)
        // 基は Finder に見えている名前(拡張子を隠していれば無し。FinderAliasName の型コメント)。
        let shownName = (try? item.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
        let displayName = shownName.flatMap { $0.isEmpty ? nil : $0 } ?? item.lastPathComponent
        let temporary = folder.appendingPathComponent("\(aliasTemporaryFilePrefix)\(UUID().uuidString)")
        do {
            try URL.writeBookmarkData(data, to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        var tried: Set<String> = []
        while true {
            let name = naming(displayName) { candidate in
                tried.contains(candidate) || itemExists(at: folder.appendingPathComponent(candidate))
            }
            let target = folder.appendingPathComponent(name)
            let code = exclusiveRename(from: temporary, to: target)
            if code == 0 { return target }
            guard code == EEXIST else {
                try? FileManager.default.removeItem(at: temporary)
                throw FileOperationError.posixFailure(item: target, errnoCode: code)
            }
            tried.insert(name)
        }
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
        let allowsCloning = allowsCloning
        switch mode {
        case .copy:
            let outcome = try await transfer(items, to: folder, options: options, isMove: false) { source, target, onBytes, _ in
                try FileCopyEngine.copy(from: source, to: target, allowsCloning: allowsCloning, onBytesCopied: onBytes)
            }
            changeObserver?(FileSystemChange(created: outcome.receipts.map(\.destination),
                                             replaced: outcome.receipts.filter(\.didReplace).map(\.destination),
                                             replacedIntoTrash: Self.replacedIntoTrash(outcome.receipts)))
            return outcome
        case .move:
            let unlocking = options.unlockingLocked
            let outcome = try await transfer(items, to: folder, options: options, isMove: true) { source, target, onBytes, access in
                try Self.withLocksLifted(from: source, to: target, allowed: unlocking, access: access) {
                    try Self.moveItem(from: source, to: target, allowsCloning: allowsCloning, onBytesCopied: onBytes)
                }
            }
            changeObserver?(FileSystemChange(relocations: outcome.receipts.map { .init(from: $0.source, to: $0.destination) },
                                             replaced: outcome.receipts.filter(\.didReplace).map(\.destination),
                                             replacedIntoTrash: Self.replacedIntoTrash(outcome.receipts)))
            return outcome
        }
    }

    /// 移動でロックが邪魔をするか(2026-09-14)。同じボリュームなら rename(2) なので項目自身のロックだけが断り(EPERM)、
    /// 別のボリュームはコピーしてから元を消すので、中のロックされた子で元の削除が止まる。
    nonisolated static func movingIsBlockedByLock(
        _ item: URL, to folder: URL, mounts: VolumeTable, access: borrowing FileAccess
    ) -> Bool {
        isOnSameVolume(item, folder, mounts: mounts, access: access) ? isLocked(item) : containsLockedItem(item)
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

    /// ロックを外して `body` を走らせ、運べたら運んだ先の同じ場所で、運べなかったら元の場所で掛け直す。
    /// `allowed` が false でロックが邪魔をするなら、触る前に「ロックされています」で断る(以前は OS の EPERM が
    /// 「権限がありません」と出るだけで、何が邪魔なのか分からなかった ―― 計画 §4.11)。
    private nonisolated static func withLocksLifted(
        from source: URL, to target: URL, allowed: Bool, access: borrowing FileAccess, _ body: () throws -> FileCopyEngine.Outcome
    ) throws -> FileCopyEngine.Outcome {
        // 同じボリュームなら邪魔をするのは項目自身のロックだけなので、**木を歩かない**(2026-09-14 の監査。以前は同じボリュームの
        // 移動でも中を全部列挙してから、項目自身以外を捨てていた)。
        let sameVolume = isOnSameVolume(source, target.deletingLastPathComponent(), mounts: FileSystem.volumes(), access: access)
        let blocking = sameVolume ? (isLocked(source) ? [source] : []) : lockedItems(atOrUnder: source)
        guard !blocking.isEmpty else { return try body() }
        guard allowed else { throw FileOperationError.itemLocked(source) }
        // 外すのは邪魔をするものだけ(同じボリュームなら中のロックはそのまま一緒に動く)。
        // 相対パスは、リンクを解いた親の後ろに名前を付けて比べる(列挙が返す子の URL は /var と /private/var のように
        // 頭の書き方が元の URL と揃うとは限らない。項目そのものはリンクでもリンク先へ行かないよう、名前は解かない)。
        func resolved(_ url: URL) -> String {
            PlaceKey.spelling(of: ItemFacts.resolvingParentLinks(url, access: access))
        }
        let base = resolved(source)
        let relative = blocking.map { String(resolved($0).dropFirst(base.count)) }
        let lifted = zip(blocking, relative).filter { setLocked($0.0, false) }.map(\.1)
        func relock(under root: URL) {
            for path in lifted { setLocked(access.fileURL(path: root.path + path), true) }
        }
        do {
            let outcome = try body()
            switch outcome {
            case .completed: relock(under: target)
            case .cancelled: relock(under: source)
            // 写し終えたが元が途中まで残った。両方の同じ場所で掛け直す(無くなった側は setLocked が何もしない)。
            case .copiedButSourceRemains: relock(under: target); relock(under: source)
            }
            return outcome
        } catch {
            relock(under: itemExists(at: source) ? source : target)
            throw error
        }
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
        let receipt = try await FileSystem.run { access in
            guard Self.itemExists(at: item) else { throw FileOperationError.itemMissing(item) }
            let parent = item.deletingLastPathComponent()
            try FileOperationPreflight.checkWritable(parent, access: access)
            try FileOperationPreflight.checkNameFits(validName, at: parent, mounts: FileSystem.volumes())
            let wasLocked = Self.isLocked(item)
            if wasLocked {
                guard unlockingLocked, Self.setLocked(item, false) else { throw FileOperationError.itemLocked(item) }
            }
            let code: Int32
            if ItemFacts.isSameEntry(item, target, access: access), Self.namesDifferOnlyInCaseOrNormalization(item.lastPathComponent, validName) {
                // **書き換え先がその項目自身なら衝突ではない。** 大文字小文字を区別しないボリューム
                // (APFS の既定)で `comic.cbz` → `Comic.cbz`、どの形式でも NFD → NFC だけの改名は、
                // 宛先の存在確認が「自分自身」を見つける。ここで衝突と判定すると Finder でできる改名が
                // できない(qooLibrary で監査により発見)。RENAME_EXCL も自分自身に EEXIST を返しうるので素の rename(2)。
                code = Darwin.rename(item.path, target.path) == 0 ? 0 : errno
            } else {
                code = Self.exclusiveRename(from: item, to: target)
            }
            if wasLocked { Self.setLocked(code == 0 ? target : item, true) }
            if code == EEXIST { throw FileOperationError.alreadyExists(target) }
            guard code == 0 else { throw FileOperationError.posixFailure(item: item, errnoCode: code) }
            return RenameReceipt(original: item, renamed: target, identity: FileIdentity.of(target, access: access))
        }
        changeObserver?(FileSystemChange(relocations: [.init(from: receipt.original, to: receipt.renamed)]))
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
        let hasTrash = await FileSystem.run { _ in TrashAvailability.hasTrash(forAll: items, using: environment.hasTrash) }
        guard hasTrash else { throw FileOperationError.trashUnavailable(first) }

        var outcome = TrashOutcome()
        // macOS が要るフォルダ(ホームとその標準のフォルダなど)は送らない(2026-10-04 の監査 FBA-11。画面は淡色にし、入口 ――
        // FileBrowserOperations.remove ―― でも断るが、ここが最後の砦)。**親を変える許可は見ない**: ゴミ箱へ送るのは改名なので、
        // 許可が無ければ何も動かずに失敗する(完全削除のように中身だけが消えることは無い)。判定を足すと、ペーストボード・履歴越しに
        // 項目だけの許可で送れていたものまで断りかねない(`removalRefusal` のコメント)。
        // 同じ URL が 2 度来ても落ちない(2026-10-05 の監査 A1-3。`uniqueKeysWithValues` は重なりで止まる。今は入口が先に断るので届かない)。
        let refusals = Dictionary(items.compactMap { item in
            Self.isProtectedLocation(item) ? (item, FileOperationError.protectedLocation(item)) : nil
        }, uniquingKeysWith: { first, _ in first })
        for item in items {
            if let refusal = refusals[item] { outcome.failures.append(FailedItem(url: item, reason: refusal.localizedDescription)) }
        }
        let candidates = items.filter { refusals[$0] == nil }
        guard let firstCandidate = candidates.first else { throw refusals[first] ?? FileOperationError.itemMissing(first) }
        let locked = await FileSystem.run { _ in Set(candidates.filter { Self.isLocked($0) }) }
        let refusesLocked = !locked.isEmpty && !unlockingLocked
        let sending = refusesLocked ? candidates.filter { !locked.contains($0) } : candidates
        let unlocked: Set<URL> = !locked.isEmpty && unlockingLocked
            ? await FileSystem.run { _ in Set(locked.filter { Self.setLocked($0, false) }) }
            : []
        if refusesLocked {
            for item in candidates where locked.contains(item) {
                outcome.failures.append(FailedItem(url: item, reason: FileOperationError.itemLocked(item).localizedDescription))
            }
        }
        guard !sending.isEmpty else { throw FileOperationError.itemLocked(firstCandidate) }

        // recycle は完了ハンドラの非同期 API なので FileSystem.run には載せない(待っているスレッドが無い)。
        // 代わりに期限を付ける。
        let result: (mapping: [URL: URL], error: (any Error)?)
        do {
            result = try await FileSystem.withDeadline(Self.trashTimeout) { await environment.recycle(sending) }
        } catch {
            // 待つのをやめた。外したロックは、まだ元の場所にあるものだけ戻す。
            _ = await FileSystem.run { _ in unlocked.filter { Self.itemExists(at: $0) }.map { Self.setLocked($0, true) } }
            throw error
        }
        if !unlocked.isEmpty {
            await FileSystem.run { _ in
                for item in unlocked {
                    // ゴミ箱へ行ったならその中で、行かなかったなら元の場所で掛け直す。
                    _ = Self.setLocked(result.mapping[item] ?? item, true)
                }
            }
        }
        let mapping = result.mapping
        let identities = await FileSystem.run { access in mapping.compactMapValues { FileIdentity.of($0, access: access) } }
        for item in sending {
            if let trashed = result.mapping[item] {
                outcome.receipts.append(TrashReceipt(originalURL: item, trashURL: trashed, identity: identities[item]))
            } else if let error = result.error {
                outcome.failures.append(FailedItem(url: item, reason: error.localizedDescription))
            } else {
                // 失敗の報告も対応表も無い(ゴミ箱の無い場所で OS の確認を経て消えた、など)。
                // 送れたかもしれないが戻す手段が無いので、Undo の対象にしない受領書として残す。
                outcome.receipts.append(TrashReceipt(originalURL: item, trashURL: nil))
            }
        }
        if outcome.receipts.isEmpty, let error = result.error { throw error }
        changeObserver?(FileSystemChange(removed: outcome.receipts.map(\.originalURL)))
        return outcome
    }

    /// 「置き換える」で置き換えた項目のうちゴミ箱へ送ったもの(行き先 → ゴミ箱の中。`FileSystemChange.replacedIntoTrash`)。
    private nonisolated static func replacedIntoTrash(_ receipts: [TransferReceipt]) -> [FileSystemChange.Relocation] {
        receipts.compactMap { receipt in
            receipt.replacedItemInTrash.map { FileSystemChange.Relocation(from: receipt.destination, to: $0) }
        }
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
        var outcome = DeletionOutcome()
        for item in items {
            let failure: String? = await FileSystem.run { access in
                guard Self.itemExists(at: item) else {
                    return String(localized: "The item could not be found.", language: AppLanguage.currentLocale)
                }
                // **ボリュームそのもの・ボリュームがマウントされているフォルダは消さない**(2026-09-23 の 3 回目の監査の高 1)。
                // `removeItem` はマウントの境界を越えて中へ降りるので、マウントポイントを渡すとボリュームの中身を全部消してから
                // 最後の rmdir だけが EBUSY で失敗する(使い捨てのディスクイメージで実測)。画面は淡色にし入口でも断るが、最後の砦はここ。
                if Self.containsMountPoint(item, access: access) {
                    return FileOperationError.volumeCannotBeDeleted(item).localizedDescription
                }
                // **消せないと分かっているものは、1 つも消さずに断る**(2026-10-04 の監査 FBA-11、実測)。`removeItem` は子から消し進めるので、
                // 親フォルダに書けない項目(`chmod 555` の親の中のフォルダ、/Users に並んだホームフォルダ)は中身を全部消した後で、
                // 最後に親から外すところで「アクセス権がありません」になっていた ―― フォルダ自体だけが空で残る。macOS が要るフォルダ
                // (ホームの標準のフォルダなど)もここで断る(画面は淡色。入口でも断る)。
                if let refusal = Self.removalRefusal(for: item, access: access) {
                    return refusal.localizedDescription
                }
                // ロックの確かめ・外す・消すを**1 つのかたまり**にする(往復を分けると、その隙間で止まったときに
                // ロックだけ外れた状態が残る)。
                var cleared: [URL] = []
                if Self.containsLockedItem(item) {
                    guard unlockingLocked else { return FileOperationError.itemLocked(item).localizedDescription }
                    cleared = Self.lockedItems(atOrUnder: item).filter { Self.setLocked($0, false) }
                }
                // 中のフォルダも同じ(書けない・読めないフォルダがあると、そこまでの子だけが消えた木が残る)。ロックを外した**後で**見る
                // (ロックされたフォルダは書けないと答えるが、利用者が「続ける」と答えたなら外してから消してよい)。
                if let blocking = Self.firstUnremovableFolder(under: item) {
                    for url in cleared where Self.itemExists(at: url) { _ = Self.setLocked(url, true) }
                    return FileOperationError.removalNotPermitted(item: item, folder: blocking).localizedDescription
                }
                do {
                    try Self.removeAbsorbingTransientFailure(at: item)
                    return nil
                } catch {
                    for url in cleared where Self.itemExists(at: url) { _ = Self.setLocked(url, true) }
                    return error.localizedDescription
                }
            }
            if let failure {
                outcome.failures.append(FailedItem(url: item, reason: failure))
            } else {
                outcome.deleted.append(item)
            }
        }
        changeObserver?(FileSystemChange(removed: outcome.deleted))
        return outcome
    }

    /// ゴミ箱から元の場所へ戻す(TrashCommand の Undo)。**元の場所に何かあれば上書きしない**(失敗として返す)。
    func restoreFromTrash(_ receipts: [TrashReceipt]) async -> RestoreOutcome {
        var outcome = RestoreOutcome()
        var returned: [FileSystemChange.Relocation] = []
        for receipt in receipts {
            guard let trashURL = receipt.trashURL else {
                outcome.failures.append(FailedItem(
                    url: receipt.originalURL,
                    reason: String(localized: "The item’s location in the Trash is unknown.", language: AppLanguage.currentLocale)
                ))
                continue
            }
            let failure: String? = await FileSystem.run { access in
                // 送ったそのものがまだゴミ箱にあるか(TrashReceipt.identity)。
                guard FileIdentity.matches(trashURL, receipt.identity, access: access) else {
                    return String(localized: "The item is no longer in the Trash.", language: AppLanguage.currentLocale)
                }
                guard Self.itemExists(at: receipt.originalURL.deletingLastPathComponent()) else {
                    return String(localized: "The original folder no longer exists.", language: AppLanguage.currentLocale)
                }
                // ロックしたまま送った項目(trash の unlockingLocked)は、ゴミ箱の中でもロックされていて rename できない。
                // 外して戻し、戻した先で掛け直す。戻せなければゴミ箱の中で掛け直す。
                let wasLocked = Self.isLocked(trashURL) && Self.setLocked(trashURL, false)
                var code = Self.exclusiveRename(from: trashURL, to: receipt.originalURL)
                if code == EXDEV {
                    // ゴミ箱が元と別のボリューム(実ホームの ~/.Trash とボリュームの .Trashes は通常同じ
                    // ボリュームだが、ネットワークホーム等の例外に備える)。
                    if Self.itemExists(at: receipt.originalURL) {
                        code = EEXIST
                    } else {
                        code = (try? FileManager.default.moveItem(at: trashURL, to: receipt.originalURL)) != nil ? 0 : EIO
                    }
                }
                if wasLocked { _ = Self.setLocked(code == 0 ? receipt.originalURL : trashURL, true) }
                return code == 0 ? nil : PosixFailure.reason(code)
            }
            if let failure {
                outcome.failures.append(FailedItem(url: receipt.originalURL, reason: failure))
            } else {
                outcome.restored.append(receipt.originalURL)
                returned.append(.init(from: trashURL, to: receipt.originalURL))
            }
        }
        changeObserver?(FileSystemChange(created: outcome.restored, returnedFromTrash: returned))
        return outcome
    }

    // MARK: - 一括転送の骨組み

    /// 移動・コピーの共通の段取り。**ブロッキングする仕事は preflight / resolve / carry の 3 つに追い出してあり、
    /// どれも FileSystem.run の中で走る。** 1 項目あたりの往復は通常 2 回(衝突の判定、運ぶ処理)。
    private func transfer(
        _ items: [URL],
        to folder: URL,
        options: TransferOptions,
        isMove: Bool,
        perform: @escaping @Sendable (URL, URL, @escaping (Int64) -> Void, borrowing FileAccess) throws -> FileCopyEngine.Outcome
    ) async throws -> TransferOutcome {
        guard !items.isEmpty else { return TransferOutcome() }
        // **名前が宛先の上限を超える項目は、事前検査の前に尋ねる**(Finder と同じく「スキップして続ける」か「中止」。2026-10-24)。
        // 尋ねる口が無ければ尋ねず、事前検査が以前どおり断る。
        var remaining = items
        var skippedForLongNames: [URL] = []
        if let resolver = options.longNameResolver {
            let candidates = items
            let tooLong = await FileSystem.run { _ in FileOperationPreflight.itemsWithNamesTooLong(candidates, destination: folder, mounts: FileSystem.volumes()) }
            if !tooLong.isEmpty {
                guard await resolver(tooLong) else {
                    options.cancellation.request()
                    var outcome = TransferOutcome()
                    outcome.wasCancelled = true
                    outcome.unprocessed = items
                    return outcome
                }
                let skipping = Set(tooLong)
                remaining.removeAll { skipping.contains($0) }
                skippedForLongNames = tooLong
                if remaining.isEmpty {
                    var outcome = TransferOutcome()
                    outcome.skipped = tooLong
                    return outcome
                }
            }
        }
        // 閉包へは変えない値で渡す(`var` を捕まえると、CI の Xcode 26.6 が Swift 6 で誤りになる警告を出す)。
        let items = remaining
        let allowsCloning = allowsCloning
        let tracker = try await FileSystem.run(cancellation: options.cancellation) { access in
            try Self.preflight(
                items: items, destination: folder, sink: options.progress, isMove: isMove, allowsCloning: allowsCloning, access: access
            )
        }
        tracker.begin()

        let environment = environment
        var outcome = TransferOutcome()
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
                let resolution = try await resolveDestination(
                    item, target, decision: blanketDecision ?? ConflictDecision(options.conflictPolicy), options: options,
                    isMove: isMove, hasMoreItems: index < items.count - 1, isSingleItem: items.count == 1,
                    placedByThisOperation: placed, environment: environment
                )
                if let remembered = resolution.rememberedDecision { blanketDecision = remembered }
                if let mergeTarget = resolution.mergeInto {
                    // フォルダ同士の「結合」。中身を 1 件ずつ運び、置いたもの・置き換えたものの受領書を返す(取り消しはそれらだけを
                    // ゴミ箱へ送り、置き換えた元を戻す ―― コピーの取り消しのまま)。
                    let protected = await options.protectedFromReplacing?() ?? []
                    let merged = await FileSystem.run(cancellation: options.cancellation) { access in
                        Self.merge(
                            item, into: mergeTarget, protectedPaths: protected, using: perform, tracker: tracker, environment: environment,
                            access: access
                        )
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
                    // 置き換える相手がビューアで開いている本だった(TransferOptions.protectedFromReplacing)。この項目は飛ばして
                    // 理由を残し、**残りは続ける**(2026-10-04 の監査 FBA-1・決定 17(a)。名前の変更・移動・ゴミ箱が開いている本を
                    // 断るのと同じ扱い。1 件のために全体を止めると、同じ確認でほかの項目を選んだ利用者の意図まで捨てる)。
                    outcome.failures.append(FailedItem(url: item, reason: refusal.localizedDescription))
                    tracker.finishItem()
                    continue
                }
                guard let resolved = resolution.destination else {
                    outcome.skipped.append(item)
                    tracker.finishItem()
                    continue
                }
                let expectedIdentity = options.expectedIdentities[item]
                let carried = try await FileSystem.run(cancellation: options.cancellation) { access in
                    try Self.carry(
                        item, to: resolved, expectedIdentity: expectedIdentity, using: perform, tracker: tracker, environment: environment,
                        access: access
                    )
                }
                guard let carried else {
                    outcome.wasCancelled = true
                    outcome.unprocessed = Array(items[index...])
                    break
                }
                outcome.receipts.append(carried.receipt)
                if let identity = carried.receipt.identity { placed.insert(identity) }
                tracker.finishItem()
                if let problem = carried.problem {
                    // 写しは宛先に揃っている(受領書は返した)が、元を消せなかった・置き換えた元をゴミ箱へ送れなかった。
                    // 失敗として止める ―― 利用者は「移動した」「置き換えた」つもりで、元に同じ名前が(一部だけ)残っている・
                    // 隠れた退避が残っていることを知らないと、後で混乱する。
                    outcome.failures.append(FailedItem(url: item, reason: problem))
                    outcome.unprocessed = Array(items[(index + 1)...])
                    break
                }
            } catch {
                firstError = error
                outcome.failures.append(FailedItem(url: item, reason: error.localizedDescription))
                outcome.unprocessed = Array(items[(index + 1)...])
                break
            }
        }
        // 最後の項目の衝突で「中止」を選ぶと、次の区切りが来ないまま終わる。そのままだと「スキップ」と同じ結果になり、
        // まとめた操作(CompositeFileCommand)が済んだ子を巻き戻さなかったので、中止として返す(2026-09-14)。
        if !outcome.wasCancelled, options.cancellation.isRequested { outcome.wasCancelled = true }
        outcome.skipped += skippedForLongNames
        // 1 件も動かずに失敗したなら、受け取るべき受領書が無いので素の失敗として投げる
        // (呼び出し側は理由をそのまま見せればよい)。
        if outcome.receipts.isEmpty, outcome.skipped.isEmpty, let firstError { throw firstError }
        return outcome
    }

    /// **1 バイトも書く前に、分かる失敗はここで全部断る。** 一括処理の途中で失敗すると、そこまでの分と
    /// それ以降の分で状態が割れる。そもそも始めないのがいちばん安全。
    ///
    /// 総量の走査は 5 万件なら数秒かかるので、この関数全体がブロッキング。
    private nonisolated static func preflight(
        items: [URL], destination: URL, sink: ProgressSink?, isMove: Bool, allowsCloning: Bool, access: borrowing FileAccess
    ) throws -> ProgressTracker {
        guard itemExists(at: destination) else { throw FileOperationError.itemMissing(destination) }
        try FileOperationPreflight.checkWritable(destination, access: access)
        // 宛先への問い合わせ(pathconf)は 1 回だけ。ネットワークでは 1 回ごとに往復しうるので項目ごとに尋ねない。
        let pathLimit = FileOperationPreflight.maxPathBytes(at: destination)
        let mounts = FileSystem.volumes()
        for item in items {
            guard itemExists(at: item) else { throw FileOperationError.itemMissing(item) }
            // **ボリュームそのもの(マウントポイント)は移動しない**(2026-09-14 の 2 回目の監査 9)。Finder でボリュームを ⌘C して ⌥⌘V、
            // ⌘ を押してドロップすると、全部写してから元を空にしていた(マウントポイントの removeItem は中身を全部消してから EBUSY)。
            // 画面の側でもボリュームの行は外しているが、ペーストボードや他のアプリからのドロップはここでしか止まらない。
            if isMove, mounts.isMountPoint(PlaceKey.trimmingTrailingSlashes(item.standardizedFileURL.path)) {
                throw FileOperationError.volumeCannotBeMoved(item)
            }
            try FileOperationPreflight.checkNotInsideSource(item, destination: destination, access: access)
            // 書くときは一時名(FileCopyEngine.stagingPrefix)で書くので、その名前でも入るか。1 バイトも書かない同じボリュームの移動は除く。
            let writes = !(isMove && isOnSameVolume(item, destination, mounts: mounts, access: access))
            try checkPathFits(destination: destination, relativePath: item.lastPathComponent, item: item, limit: pathLimit, staged: writes)
        }
        // **同一ボリューム内の移動は 1 バイトも書かない**(rename)ので、走査も空き容量の検査もしない。
        // 判定はマウント表で(volumeUUID は SMB で nil になり、クローン非対応の exFAT では「一瞬で終わる」判定が
        // 偽になる ―― それで空きの少ないボリューム内の正当な移動を「空き容量不足」で断っていた。qooLibrary で発見)。
        let writesNoBytes = isMove && items.allSatisfy { isOnSameVolume($0, destination, mounts: mounts, access: access) }
        let tracker = ProgressTracker(
            sink: sink, items: items, destination: destination, writesNoBytes: writesNoBytes, mayClone: allowsCloning,
            access: access
        )
        if let deepest = tracker.deepestRelativePath {
            try checkPathFits(destination: destination, relativePath: deepest.path, item: deepest.item, limit: pathLimit, staged: true)
        }
        if let largest = tracker.largestFile, let limit = FileOperationPreflight.maximumFileSize(at: destination, access: access), largest.size > limit {
            throw FileOperationError.fileTooLargeForDestination(item: largest.item, size: largest.size, limit: limit)
        }
        if let longest = tracker.longestName {
            try FileOperationPreflight.checkNameFits(longest.name, at: destination, mounts: mounts)
        }
        // 足りないと分かっているなら書かずに断る(4GB を空き 2.8GB へ運んで 2.91GB 書いてから失敗していた。qooLibrary)。
        // 見せる「必要な量」は余裕を足した値(比べた値と同じ)。足さずに見せると「1.5 GB 必要ですが、空きは 1.5 GB です」と
        // 足りているように読めた(2026-09-14、圧縮の実機検証)。
        if let required = tracker.requiredBytes, let available = FileOperationPreflight.availableCapacity(at: destination, access: access) {
            let needed = required + FileOperationPreflight.freeSpaceMargin(at: destination, access: access)
            if available < needed {
                throw FileOperationError.insufficientFreeSpace(required: needed, available: available, destination: destination)
            }
        }
        return tracker
    }

    /// - Parameter staged: 一時名で書く(先頭の要素が一時名に置き換わっても入るか)。見せる上限は一時名のぶんを引いた値
    ///   (「1020 バイト、上限は 1023」のように、入りそうに読める数字を見せない)。
    private nonisolated static func checkPathFits(destination: URL, relativePath: String, item: URL, limit: Int, staged: Bool = false) throws {
        let resulting = FileOperationPreflight.resultingPathBytes(destination: destination, relativePath: relativePath)
        let topNameBytes = relativePath.prefix { $0 != "/" }.utf8.count
        let extra = staged ? max(0, FileCopyEngine.stagingNameBytes - topNameBytes) : 0
        guard resulting + extra > limit else { return }
        throw FileOperationError.pathTooLong(item: item, resultingBytes: resulting, limitBytes: limit - extra)
    }

    // MARK: - 衝突

    /// 衝突を解いた結果。`.replace` なら、失敗したときに戻せるよう退避先も持つ。
    private nonisolated struct ResolvedDestination: Sendable {
        let target: URL
        let backupOfReplaced: URL?
        /// 置き換える項目のロックを外して退避した(片付けでゴミ箱の中・戻した先で掛け直す)。
        var unlockedReplaced = false
        /// 退避を消すことになったら、中のロックも外してよい(利用者が確認で「続ける」と答えた)。
        var mayUnlockInsideReplaced = false
    }

    private nonisolated struct Resolution: Sendable {
        /// nil = スキップ。
        let destination: ResolvedDestination?
        /// 「以降すべてに適用」で答えが決まったなら、その答え。
        let rememberedDecision: ConflictDecision?
        /// 置き換えを断った理由(相手がビューアで開いている本)。あれば `destination` は nil で、失敗として数える。
        var refusal: FileOperationError?
        /// フォルダ同士の「結合」で、まとめる先(既存のフォルダ)。あれば `destination` は nil。
        var mergeInto: URL?
    }

    private nonisolated enum ConflictCheck: Sendable {
        case decided(ResolvedDestination)
        case skip
        case needsUserDecision
        /// 置き換えてはいけない相手だった(`TransferOptions.protectedFromReplacing`)。何にも触っていない。
        case refused(FileOperationError)
        /// フォルダ同士を結合する(何にも触っていない)。
        case merge(URL)
    }

    /// **ブロッキングする部分(存在確認・退避・名前探し)とユーザーを待つ部分を分けてある。** 前者は
    /// FileSystem の上、後者(conflictResolver の await)はこの actor の上。尋ねたあとにもう一度調べるのは、
    /// 考えている間に宛先が変わっているかもしれないため。
    private func resolveDestination(
        _ source: URL, _ target: URL, decision: ConflictDecision, options: TransferOptions, isMove: Bool, hasMoreItems: Bool,
        isSingleItem: Bool, placedByThisOperation placed: Set<FileIdentity>, environment: FileOperationEnvironment
    ) async throws -> Resolution {
        // 置き換えてはいけない場所(開いている本)は、**置き換えると決まった答えで調べる直前に**毎回尋ねる(TransferOptions.
        // protectedFromReplacing のコメント。確認に答えている間に別のウインドウで開いた本も当たる)。置き換えない答えでは尋ねない。
        func protectedPaths(for decision: ConflictDecision) async -> [String] {
            guard decision.policy == .replace, let protected = options.protectedFromReplacing else { return [] }
            return await protected()
        }
        let initialProtected = await protectedPaths(for: decision)
        var check = try await FileSystem.run { access in
            try Self.checkConflict(
                source, target, decision: decision, isMove: isMove, placed: placed, protectedPaths: initialProtected, environment: environment,
                access: access
            )
        }
        var remembered: ConflictDecision?
        if case .needsUserDecision = check {
            guard let resolver = options.conflictResolver else {
                throw FileOperationError.conflictResolutionRequired(destination: target)
            }
            let answer = await resolver(FileConflict(
                source: source, destination: target, isMove: isMove, hasMoreItems: hasMoreItems, isSingleItem: isSingleItem
            ))
            guard answer.policy != .ask else { throw FileOperationError.conflictResolutionRequired(destination: target) }
            if answer.applyToRemaining { remembered = answer }
            let answeredProtected = await protectedPaths(for: answer)
            check = try await FileSystem.run { access in
                try Self.checkConflict(
                    source, target, decision: answer, isMove: isMove, placed: placed, protectedPaths: answeredProtected, environment: environment,
                    access: access
                )
            }
        }
        switch check {
        case .decided(let resolved): return Resolution(destination: resolved, rememberedDecision: remembered)
        case .skip: return Resolution(destination: nil, rememberedDecision: remembered)
        case .refused(let error): return Resolution(destination: nil, rememberedDecision: remembered, refusal: error)
        case .merge(let folder): return Resolution(destination: nil, rememberedDecision: remembered, mergeInto: folder)
        case .needsUserDecision: throw FileOperationError.conflictResolutionRequired(destination: target)
        }
    }

    /// 「置き換える」で既存の項目のロックが邪魔をするか。**触る前に**確かめる(FileBrowserOperations が確認に使う)。
    /// 退避(rename)は項目自身のロックだけが断る。ゴミ箱の無い場所では退避を消すので、中のロックも途中で止める
    /// (`removeItem` はロックされた子で止まり、そこまでの子だけが消えた木を残す)。
    nonisolated static func replacingIsBlockedByLock(_ target: URL, deletesImmediately: Bool) -> Bool {
        deletesImmediately ? containsLockedItem(target) : isLocked(target)
    }

    /// 「置き換える」で既存の項目(`target`)を退避してはいけない理由。無ければ nil。**ファイルに触る**(開いている本との照合。FileSystem の上で)。
    /// 何にも触る前に断るので、戻すものも無い。`checkConflict` の `.replace` だけが呼ぶ ―― 「すべてに適用」の 2 件目以降とやり直しも
    /// 通る唯一の場所。
    ///
    /// - macOS が要るフォルダ(`isProtectedLocation`。2026-10-04 のレビュー R3-2)。移動・名前の変更・ゴミ箱・完全削除は断っていたのに、
    ///   「置き換える」の相手だけは素通しで、`movies` という名前のフォルダをホームへ写して置き換えると `~/Movies` が退避のうえゴミ箱へ
    ///   送られた(`~/Movies` と `~/Applications` には削除を断る ACL が無い)。宛先は運ぶ元の綴りのまま(`movies`)なので、文字列の
    ///   照合は綴りの違いを畳んで見る(`isProtectedLocation` のコメント)。
    /// - ビューアで開いている本(それを含むフォルダ・その中の項目も。2026-10-04 の監査 FBA-1・決定 17(a))。照合は `replacedItemOverlaps`
    ///   (綴りだけ違う同じ項目も当てる。R3-1)。
    nonisolated static func replaceRefusal(
        for target: URL, protectedPaths: [String], access: borrowing FileAccess
    ) -> FileOperationError? {
        if isProtectedLocation(target) { return .protectedLocation(target) }
        if replacedItemOverlaps(target, anyOf: protectedPaths, access: access) { return .replacingOpenBook(target) }
        return nil
    }

    /// 「置き換える」の退避用の隠しフォルダの名前の頭。
    nonisolated static let replaceHolderPrefix = ".qooViewer-replace-"

    /// - Parameter protectedPaths: 置き換えてはいけない場所(`TransferOptions.protectedFromReplacing` の答え)。`.replace` のときだけ見る。
    private nonisolated static func checkConflict(
        _ source: URL, _ target: URL, decision: ConflictDecision, isMove: Bool, placed: Set<FileIdentity>,
        protectedPaths: [String] = [], environment: FileOperationEnvironment, access: borrowing FileAccess
    ) throws -> ConflictCheck {
        let policy = decision.policy
        let journal = environment.replaceJournal
        // 存在は**リンクを辿らずに**見る。fileExists はリンクを辿るので、リンク切れのシンボリックリンクが
        // 名前を占めていると「空いている」と誤判定し、直後の EXCL が EEXIST で失敗する。
        guard itemExists(at: target) else { return .decided(ResolvedDestination(target: target, backupOfReplaced: nil)) }
        // 同じ場所へ運ぼうとしている(自分のフォルダへのドロップ)。移動なら方針によらず何もしない
        // (「両方残す」で `name 2` へ改名してしまわない)。コピーは「両方残す」なら複製、それ以外は何もしない
        // (「置き換える」で自分自身を退避すると、運ぶ元ごと消える)。
        // 綴りだけ違う同じ項目(大文字小文字を区別しないボリュームで、別の綴りで開いたフォルダからのドロップ)も同じ場所として扱う
        // (2026-10-04 のレビュー R3-1 と同じ根。以前は文字列だけで比べ、「置き換える」で運ぶ元そのものを退避していた)。
        if Self.isSameEntry(source.standardizedFileURL, target.standardizedFileURL, access: access), isMove || policy != .keepBoth { return .skip }
        func keepingBoth() -> ConflictCheck {
            let folder = target.deletingLastPathComponent()
            let isDirectory = (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let name = FileNameValidation.nextAvailableName(for: target.lastPathComponent, isDirectory: isDirectory) {
                itemExists(at: folder.appendingPathComponent($0))
            }
            return .decided(ResolvedDestination(target: folder.appendingPathComponent(name), backupOfReplaced: nil))
        }
        // **この操作で置いたばかりの項目とぶつかったら、尋ねずに両方残す**(2026-09-14 の 2 回目の監査)。別々のフォルダの同じ名前の
        // 項目(大文字小文字を区別するボリュームの `a` と `A` も)を 1 回で運ぶと、2 件目の衝突の相手は 1 件目そのもので、以前は
        // 「置き換える」(確認の答えでも、先の本物の衝突で選んだ「すべてに適用」でも)で 1 件目を退避し、ゴミ箱の無い宛先では
        // 移動してきた唯一の実体を確認なしに消していた。比べるのは実体なので、ファイルシステムの名前の畳み方(`ß`/`ss` など)に左右されない。
        if !placed.isEmpty, let existing = FileIdentity.of(target, access: access), placed.contains(existing) {
            return keepingBoth()
        }
        switch policy {
        case .ask:
            return .needsUserDecision
        case .skip:
            return .skip
        case .keepBoth:
            return keepingBoth()
        case .merge:
            // 結合はコピーのフォルダ同士だけ。それ以外(「すべてに適用」で覚えた結合がファイルに当たった)は尋ね直す。
            guard !isMove, isMergeableFolder(source), isMergeableFolder(target) else { return .needsUserDecision }
            // 結合する相手が運ぶ項目を中に含む(`x/a/a` を `x` へ運んで `x/a` と結合)。中身を書き足すと、運んでいる最中の元の
            // フォルダ(の子)に書き込むことになる。置き換えと同じく断る(2026-10-24 のレビュー)。
            if isSameItemOrInside(source.standardizedFileURL, target.standardizedFileURL, access: access) {
                throw FileOperationError.alreadyExists(target)
            }
            return .merge(target)
        case .replace:
            // 置き換える相手が、運ぶ項目を中に含んでいる(`a/b/b` を `a` へ置き換えで運ぶ)。退避すると
            // 運ぶ項目ごと退避されてしまうので断る。綴りだけ違う同じフォルダ(`A/a` を `a` へ)も実体で見る(R3-1 と同じ根)。
            if isSameItemOrInside(source.standardizedFileURL, target.standardizedFileURL, access: access) {
                throw FileOperationError.alreadyExists(target)
            }
            if let refusal = replaceRefusal(for: target, protectedPaths: protectedPaths, access: access) {
                return .refused(refusal)
            }
            // **既存を消さずに同じフォルダへ退避してから書く。** 書き込みが失敗・中断したら退避を戻す
            // (壊れたコピーで健康なファイルを書き潰さない。qooLibrary でのユーザー指摘)。同じフォルダ内の
            // 移動なので rename で一瞬。
            //
            // 退避してから片付けるまでの間にアプリが落ちると、元の項目は先頭がドットの名前のまま残る
            // (Finder にも見えない)。**退避を作る前に記録し**(ReplaceBackupJournal)、次の起動で戻す
            // (段階 4b、2026-09-14)。記録が後だと、その間に落ちたときに見失う。
            //
            // 退避先は `.qooViewer-replace-<UUID>/<元の名前>`(隠しフォルダの中に元の名前のまま)。フォルダごと
            // 名前を変えて退避すると、ゴミ箱へ送ったときに「.qooViewer-replace-…」という名前で入り、利用者が
            // 何を置き換えたのか分からない。
            //
            // ロックされた項目は rename できない(EPERM)。「権限がありません」ではなく「ロックされています」と伝える。
            // ゴミ箱の無い場所では退避をすぐに消すので、中のロックも**退避する前に**見る(2026-09-14。以前は退避を消す
            // 途中でロックされた子に当たって止まり、記録が残って次の起動で警告された ―― 計画 §4.11)。
            // 利用者が確認で「続ける」と答えていれば(unlockingLocked)、項目自身のロックを外して退避する。
            let deletesImmediately = !environment.hasTrash(target.deletingLastPathComponent())
            var unlockedReplaced = false
            if replacingIsBlockedByLock(target, deletesImmediately: deletesImmediately) {
                guard decision.unlockingLocked else { throw FileOperationError.itemLocked(target) }
                if isLocked(target) {
                    guard setLocked(target, false) else { throw FileOperationError.itemLocked(target) }
                    unlockedReplaced = true
                }
            }
            let holder = target.deletingLastPathComponent().appendingPathComponent("\(replaceHolderPrefix)\(UUID().uuidString)", isDirectory: true)
            let backup = holder.appendingPathComponent(target.lastPathComponent)
            journal.record(backup: backup, target: target, access: access)
            guard mkdir(holder.path, 0o700) == 0 else {
                let code = errno
                journal.forget(backup: backup, access: access)
                if unlockedReplaced { setLocked(target, true) }
                throw FileOperationError.posixFailure(item: target, errnoCode: code)
            }
            let code = exclusiveRename(from: target, to: backup)
            guard code == 0 else {
                rmdir(holder.path)
                // 退避を作れなかったのだから記録も要らない(残すと、無い退避を次の起動で探す)。
                journal.forget(backup: backup, access: access)
                if unlockedReplaced { setLocked(target, true) }
                throw FileOperationError.posixFailure(item: target, errnoCode: code)
            }
            return .decided(ResolvedDestination(
                target: target, backupOfReplaced: backup, unlockedReplaced: unlockedReplaced, mayUnlockInsideReplaced: decision.unlockingLocked
            ))
        }
    }

    // MARK: - 1 項目を運ぶ(ブロッキング側)

    /// 1 項目を運んだ結果。
    private nonisolated struct Carried: Sendable {
        let receipt: TransferReceipt
        /// 運べたが、片付けの一部ができなかった(表示言語の理由)。別ボリュームへの移動で元を消せなかった、
        /// 「置き換える」で置き換えられた元をゴミ箱へ送れなかった(隠れた退避として残した)。
        let problem: String?
    }

    /// 1 項目を運ぶ。中止されたら nil(書きかけは片付け、`.replace` の退避は戻してある)。
    private nonisolated static func carry(
        _ item: URL,
        to resolved: ResolvedDestination,
        expectedIdentity: FileIdentity? = nil,
        using perform: (URL, URL, @escaping (Int64) -> Void, borrowing FileAccess) throws -> FileCopyEngine.Outcome,
        tracker: ProgressTracker,
        environment: FileOperationEnvironment,
        access: borrowing FileAccess
    ) throws -> Carried? {
        let outcome: FileCopyEngine.Outcome
        do {
            // 取り消しが戻す項目は、運ぶ直前にまだ自分が運んだそのものかを見る(`TransferOptions.expectedIdentities`)。
            // 失敗は下の catch を通るので、`.replace` の退避があれば戻る。
            if let expectedIdentity, !FileIdentity.matches(item, expectedIdentity, access: access) {
                throw FileOperationError.itemReplacedSinceOperation(item)
            }
            // **元が変わっていないかの検証は、退避を片付ける前に済んでいる**(FileCopyEngine.copy が置く前に確かめる)。
            // 片付けたあとで失敗させると、置き換えられた元と新しいコピーの両方を失う(qooLibrary で監査により発見)。
            outcome = try perform(item, resolved.target, { tracker.addBytes($0) }, access)
        } catch {
            try restoreReplacedItem(resolved, journal: environment.replaceJournal, access: access)
            throw error
        }

        guard outcome.hasCompleteCopy else {
            // 中止。書きかけは FileCopyEngine が一時名ごと消してある(宛先の名前には何も置いていない)。
            try restoreReplacedItem(resolved, journal: environment.replaceJournal, access: access)
            return nil
        }

        var replacedInTrash: URL?
        var replacedItemKept: String?
        if let backup = resolved.backupOfReplaced {
            // 退避は**消さずにゴミ箱へ**(「置き換える」の直後の Undo で、置き換えられた元を手で戻せる)。
            // ゴミ箱へ送れない場所(SMB)では消すしかない ―― そこで「置き換える」を選ぶ前の確認は段階 4 の UI の仕事。
            let hasTrash = environment.hasTrash(backup.deletingLastPathComponent())
            if hasTrash {
                replacedInTrash = environment.trashItemSynchronously(backup)
            }
            if let replacedInTrash, resolved.unlockedReplaced {
                // ゴミ箱の中でロックを掛け直す(trash の unlockingLocked と同じ。戻したときにロックも戻る)。
                setLocked(replacedInTrash, true)
            }
            if hasTrash, replacedInTrash == nil {
                // **ゴミ箱のある場所で送れなかったら、消さずに残す**(2026-09-14 の監査 8)。以前はここから完全削除へ落ちていて、
                // 利用者は「ゴミ箱に入る」と確認したつもりの元の項目を、確認なしに失っていた。退避と記録はそのまま残し
                // (次の起動の復旧が「隠れた項目が残っている」と知らせる)、いまも失敗として伝える。
                // 実測では新品の exFAT / FAT32 / APFS でも `trashItem` は通り、項目自身が `uchg` のとき(-5000)くらいしか失敗しない。
                replacedItemKept = FileOperationError.replacedItemKept(
                    backup: backup.deletingLastPathComponent(), target: resolved.target
                ).localizedDescription
                // 外したロックは残す退避の上で掛け直す(2026-09-15 の 3 回目の監査。起動時の復旧はロックを知らない)。
                if resolved.unlockedReplaced { setLocked(backup, true) }
            } else if replacedInTrash == nil {
                // 消す。**中にロックされた項目があれば、許しがあるときだけ外してから**(無ければ消し始めない ――
                // 途中で止まって半分だけ消えた木を残すより、記録ごと残して次の起動で知らせるほうがよい)。
                let locked = lockedItems(atOrUnder: backup)
                if locked.isEmpty || resolved.mayUnlockInsideReplaced {
                    for url in locked { setLocked(url, false) }
                    try? removeAbsorbingTransientFailure(at: backup)
                }
            }
            // 片付いたときだけ記録を落とす。**消せなければ残す**(次の起動の復旧が、元の場所が埋まっているので
            // 「隠れた項目が残っている」と知らせる)。
            if !itemExists(at: backup) { environment.replaceJournal.forget(backup: backup, access: access) }
            rmdir(backup.deletingLastPathComponent().path)
        }
        var receipt = TransferReceipt(
            source: item, destination: resolved.target, replacedItemInTrash: replacedInTrash, identity: FileIdentity.of(resolved.target, access: access),
            replacedItemIdentity: replacedInTrash.flatMap { FileIdentity.of($0, access: access) }
        )
        receipt.didReplace = resolved.backupOfReplaced != nil
        if case let .copiedButSourceRemains(_, reason) = outcome {
            return Carried(receipt: receipt, problem: [reason, replacedItemKept].compactMap(\.self).joined(separator: " "))
        }
        return Carried(receipt: receipt, problem: replacedItemKept)
    }

    /// 結合できるフォルダか(シンボリックリンク・パッケージは 1 つの項目として扱う ―― Finder も .app を結合しない)。
    nonisolated static func isMergeableFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true
    }

    /// 結合の結果。
    nonisolated struct MergeOutcome: Sendable {
        var receipts: [TransferReceipt] = []
        /// 止まった原因(最初の失敗で止まる)。
        var failure: FailedItem?
        var wasCancelled = false
    }

    /// フォルダ同士の結合(`ConflictPolicy.merge`)。`source` の中身を `target` の中へ 1 件ずつ運ぶ。
    ///
    /// - 宛先に無い項目はそのまま写す(フォルダならフォルダごと 1 件)。
    /// - 両方にあるフォルダ同士は、さらにその中をまとめる(受領書は中で置いたものだけ)。
    /// - 両方にあるファイル・型の違う項目は**新しい方を残す**(Finder の「新しい方の項目がすべて保持されます」)。運ぶ側が新しければ
    ///   `.replace` と同じ手順(退避 → 書く → 退避をゴミ箱へ。開いている本・macOS が要るフォルダ・ロックは断る)、古いか同じなら残す。
    ///
    /// 写すのは `carry` なので、書きかけの片付け・元の変化の確かめ・中止は普通のコピーと同じ。ブロッキングするので FileSystem の上で呼ぶ。
    ///
    /// **再帰しない**(2026-10-25 のハング・クラッシュの監査 A3-3)。以前は両方にあるフォルダごとに自分を呼び直していて、深い木の
    /// 結合で FileSystem のスレッドのスタック(512KB)を使い切りえた。明示の積み上げで、同じ順(各フォルダの中は名前の順、両方にある
    /// フォルダはその場で中へ)に辿る。
    nonisolated static func merge(
        _ source: URL, into target: URL, protectedPaths: [String],
        using perform: (URL, URL, @escaping (Int64) -> Void, borrowing FileAccess) throws -> FileCopyEngine.Outcome,
        tracker: ProgressTracker, environment: FileOperationEnvironment, access: borrowing FileAccess
    ) -> MergeOutcome {
        struct Frame {
            let source: URL
            let target: URL
            let names: [String]
            var next = 0
        }
        var outcome = MergeOutcome()
        let rootNames: [String]
        do {
            rootNames = try directoryEntryNames(atPath: source.path).sorted()
        } catch {
            outcome.failure = FailedItem(url: source, reason: error.localizedDescription)
            return outcome
        }
        var stack = [Frame(source: source, target: target, names: rootNames)]
        while var frame = stack.popLast() {
            guard frame.next < frame.names.count else { continue }
            let name = frame.names[frame.next]
            frame.next += 1
            stack.append(frame)
            if Cancellation.isRequestedInCurrentScope {
                outcome.wasCancelled = true
                return outcome
            }
            let childSource = frame.source.appendingPathComponent(name)
            let childTarget = frame.target.appendingPathComponent(name)
            do {
                let resolved: ResolvedDestination
                if !itemExists(at: childTarget) {
                    resolved = ResolvedDestination(target: childTarget, backupOfReplaced: nil)
                } else if isMergeableFolder(childSource), isMergeableFolder(childTarget) {
                    // 両方にあるフォルダ同士: その中を先に(名前の順に)まとめる。
                    let innerNames: [String]
                    do {
                        innerNames = try directoryEntryNames(atPath: childSource.path).sorted()
                    } catch {
                        outcome.failure = FailedItem(url: childSource, reason: error.localizedDescription)
                        return outcome
                    }
                    stack.append(Frame(source: childSource, target: childTarget, names: innerNames))
                    continue
                } else if isNewer(childSource, than: childTarget) {
                    switch try checkConflict(
                        childSource, childTarget, decision: ConflictDecision(.replace), isMove: false, placed: [],
                        protectedPaths: protectedPaths, environment: environment, access: access
                    ) {
                    case .decided(let replacing):
                        resolved = replacing
                    case .refused(let error):
                        outcome.failure = FailedItem(url: childSource, reason: error.localizedDescription)
                        return outcome
                    case .skip, .needsUserDecision, .merge:
                        if tracker.countsBytes { tracker.excludeBytes(byteCount(of: childSource)) }
                        continue
                    }
                } else {
                    // 宛先の方が新しい(か同じ)。残す。前段で数えた全体のバイト数にこの項目も入っているので、運ばなかった分は
                    // 総量から外す(2026-10-24 のレビュー: 外さないと、宛先の方が新しい項目が多い結合で帯が途中で止まって見え、
                    // 最後に一気に終わった)。総量を数えていない(クローンで済む)ときは数えない ―― 使わない走査になる。
                    if tracker.countsBytes { tracker.excludeBytes(byteCount(of: childSource)) }
                    continue
                }
                guard let carried = try carry(
                    childSource, to: resolved, using: perform, tracker: tracker, environment: environment, access: access
                ) else {
                    outcome.wasCancelled = true
                    return outcome
                }
                outcome.receipts.append(carried.receipt)
                if let problem = carried.problem {
                    outcome.failure = FailedItem(url: childSource, reason: problem)
                    return outcome
                }
            } catch {
                outcome.failure = FailedItem(url: childSource, reason: error.localizedDescription)
                return outcome
            }
        }
        return outcome
    }

    /// 項目のバイト数(フォルダは中のファイルの合計。リンクはたどらない)。結合で運ばなかった項目を進み具合の総量から外すため
    /// (前段の `FileOperationPreflight.walk` と同じ数え方)。
    nonisolated static func byteCount(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { return 0 }
        guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) else { return 0 }
        var total: Int64 = 0
        while let child = enumerator.nextObject() as? URL {
            // 中止されたら数えるのをやめる(進み具合の総量を直すためだけの走査で、中止を待たせない)。
            if Cancellation.isRequestedInCurrentScope { return total }
            if let v = try? child.resourceValues(forKeys: keys), v.isRegularFile == true { total += Int64(v.fileSize ?? 0) }
        }
        return total
    }

    /// `a` の変更日が `b` より新しいか(結合で残す方を決める。読めなければ新しくないとみなす ―― 既存を残す側に倒す)。
    nonisolated static func isNewer(_ a: URL, than b: URL) -> Bool {
        var first = stat()
        var second = stat()
        guard lstat(a.path, &first) == 0, lstat(b.path, &second) == 0 else { return false }
        return isLater(first.st_mtimespec, than: second.st_mtimespec)
    }

    /// 書き終えなかったときに、退避した元の項目を戻す。戻せなければ `replaceBackupOrphaned` を投げる
    /// (元の失敗より「元の項目が見えない名前で残っている」ほうが伝えるべき事実)。
    /// 戻せなかったときは記録を残す(次の起動の復旧がもう一度試す。相手がネットワークなら、次は繋がっているかもしれない)。
    ///
    /// **宛先の名前にあるものは消さない**(2026-09-14 の 2 回目の監査 8)。以前はそこにあるものを書きかけとみなして消してから戻していたが、
    /// 書きかけは FileCopyEngine が一時名で片付けるので、ここに何かあるならそれは他人が置いた項目。消さずに退避を残し、
    /// `replaceBackupOrphaned` で伝える。
    private nonisolated static func restoreReplacedItem(
        _ resolved: ResolvedDestination, journal: ReplaceBackupJournal, access: borrowing FileAccess
    ) throws {
        guard let backup = resolved.backupOfReplaced else { return }
        if exclusiveRename(from: backup, to: resolved.target) != 0 {
            // 戻せずに退避を残すなら、外したロックはそこで掛け直す(3 回目の監査)。
            if resolved.unlockedReplaced { setLocked(backup, true) }
            throw FileOperationError.replaceBackupOrphaned(backup: backup.deletingLastPathComponent(), target: resolved.target)
        }
        if resolved.unlockedReplaced { setLocked(resolved.target, true) }
        journal.forget(backup: backup, access: access)
        rmdir(backup.deletingLastPathComponent().path)
    }

    /// 移動の実体。**同一ボリュームなら rename(2) で一瞬**。別ボリュームは「コピーしてから元を消す」しかなく、
    /// そこは FileCopyEngine に任せて進捗と中止を効かせる。中止されたら元を消さない。
    nonisolated static func moveItem(
        from source: URL, to target: URL, allowsCloning: Bool = true, onBytesCopied: @escaping (Int64) -> Void
    ) throws -> FileCopyEngine.Outcome {
        let renameCode = exclusiveRename(from: source, to: target)
        if renameCode == 0 { return .completed(bytes: 0) }
        guard renameCode == EXDEV else { throw FileOperationError.posixFailure(item: source, errnoCode: renameCode) }

        // **運ぶ前後で元が変わっていないことは FileCopyEngine.copy が置く前に確かめる。** 書き込み中のファイル(ダウンロード中など)を
        // 運ぶと copyfile はその時点の姿を写して成功を返し、元を消すと書き足された分が永久に失われる
        // (72.3MB を写したあと元は 84.9MB まで伸びた。qooLibrary 実測)。
        // 元の削除で、写した後に変わった元の項目を消さないための確かめ方(`SourceChangeCheck`。時刻を使うなら写し始める前に取る)。
        let changeCheck = sourceChangeCheck(for: source, mounts: FileSystem.volumes())
        let outcome = try FileCopyEngine.copy(from: source, to: target, allowsCloning: allowsCloning, onBytesCopied: onBytesCopied)
        guard case .completed = outcome else { return outcome }
        do {
            try removeTransferredSource(source, copiedTo: target, changeCheck: changeCheck)
        } catch {
            // **元を消し始めたあとは、写した側を絶対に消さない。** `removeItem` は木の削除が途中で失敗しても消した分を
            // 戻さないので、ここで宛先を片付けると元からも宛先からも兄弟が消える(2026-09-14 の監査で実測: `uappnd` の
            // ファイルを含むフォルダの移動で、元も宛先もそのファイルだけになり 6 ファイルが消失。以前はここで宛先を消していた)。
            // 引き金は他のクライアントやこのアプリが掴んでいる SMB 上のファイル(EBUSY / ENOTEMPTY)、途中で現れた
            // `.DS_Store`、`uappnd`・ACL の付いた子。写しを残して「元を消せなかった」と伝える(受領書は返す)。
            guard case let .completed(bytes) = outcome else { return outcome }
            return .copiedButSourceRemains(
                bytes: bytes,
                reason: FileOperationError.sourceRemainsAfterMove(item: source, reason: removalFailureReason(error)).localizedDescription
            )
        }
        return outcome
    }

    /// **宛先があれば失敗する改名。** 成功なら 0、失敗ならその errno。
    ///
    /// 素の rename(2) は宛先を黙って上書きする。`renamex_np(RENAME_EXCL)` を使い、**SMB では宛先が無いときに
    /// ENOTSUP が返る**(宛先があるときは EEXIST なので、衝突のケースしか測らないと「動く」と誤認する ――
    /// qooLibrary では共有の中の移動がすべて壊れていた)ので、そのときだけ lstat で確かめてから rename(2)。
    /// 縮退で失うのはアトミック性だけ(lstat と rename の間のマイクロ秒の窓)。
    nonisolated static func exclusiveRename(from source: URL, to target: URL) -> Int32 {
        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let code = errno
        guard code == ENOTSUP || code == EOPNOTSUPP else { return code }
        return renameCheckingDestinationFirst(from: source, to: target)
    }

    /// `exclusiveRename` の縮退経路。**この経路だけを切り離して確かめられるよう internal**
    /// (非対応のボリュームは衝突時に EEXIST を返すので、exclusiveRename 越しの衝突テストは縮退経路へ入らない)。
    nonisolated static func renameCheckingDestinationFirst(from source: URL, to target: URL) -> Int32 {
        var existing = stat()
        if lstat(target.path, &existing) == 0 { return EEXIST }
        return Darwin.rename(source.path, target.path) == 0 ? 0 : errno
    }

    // MARK: - 削除まわり(ブロッキング側)

    /// **一過性の削除失敗だけを吸収して消す。** SMB では中身のあるフォルダの削除が 5 回に 1 回 EPERM で
    /// 失敗し、100ms 後には必ず通る(自分で消した子がサーバ側で片付くまでの隙間。qooLibrary 実測 6/6)。
    /// **ENOTEMPTY は試し直さない** ―― 外のアプリが中のファイルを開いたままのときに出て、待っても直らない。
    nonisolated static func removeAbsorbingTransientFailure(at item: URL) throws {
        var attempt = 0
        while true {
            do {
                try FileManager.default.removeItem(at: item)
                return
            } catch {
                guard itemExists(at: item) else { return }
                attempt += 1
                guard attempt <= 3, isTransientRemovalFailure(error), !Cancellation.isRequestedInCurrentScope else { throw error }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    /// 別ボリュームへ写し終えた元を消す。**フォルダは、写した先にもある項目だけを下から 1 つずつ消す**(2026-09-14 の 2 回目の監査 7)。
    ///
    /// 以前は `removeItem` で木ごと消していたので、写し終えてから消し終えるまでの間に元のフォルダへ作られた項目(ダウンロードの続き、
    /// 他のアプリの書き出し)も消え、どこにも残らなかった。写した先に無い項目が残れば、その親の rmdir が ENOTEMPTY で断るので、元は残り
    /// 「元を消せなかった」として伝わる(両方に残る側に倒れる)。種類が入れ替わった項目にも触らない。**リンクは辿らない**(lstat・unlink)。
    /// 最初の失敗で止める(`removeItem` と同じ。消した分は写した先にある)。
    ///
    /// **名前は `readdir` で取る**(2026-09-15 の 3 回目の監査)。`FileManager.contentsOfDirectory` は APFS の上でも `._*` を返さない(実測)ので、
    /// 以前は元の `._` ファイルが消す対象に入らず、`._` だけが残ったフォルダへ `rmdir` を呼んでいた(カーネルが孤立した AppleDouble を
    /// 片付ける経路。exFAT の使い捨てボリュームでその `rmdir` が戻らなくなり、Finder ごと固まった ―― 原因は未確定)。
    /// **フォルダは中が空だと確かめてから `rmdir` する**(空でなければ呼ばずに ENOTEMPTY で止める)。`._` は同じフォルダの中で最後に消す
    /// (本体を消すと対の `._` もカーネルが消すので、先に `._` だけを消して本体の拡張属性を失う形を作らない)。
    ///
    /// - Parameter changeCheck: **写した後に変わった元のファイル・リンクは消さずに止める**(3 回目の監査。`MoveVerification` は置く前に
    ///   1 回見るだけなので、その後の保存・ダウンロードの完了を消していた)。確かめ方はボリュームで変わる(`SourceChangeCheck`)。
    ///   フォルダは見ない(自分が中を消すと ctime が変わる)。同じ木の中のハードリンクの兄弟は、片方を消すと残りの ctime も変わるので
    ///   失敗として残る(残す側に倒れるだけ)。
    nonisolated static func removeTransferredSource(_ source: URL, copiedTo copy: URL, changeCheck: SourceChangeCheck = .none) throws {
        var info = stat()
        guard lstat(source.path, &info) == 0 else { return }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            var copied = stat()
            let copyExists = lstat(copy.path, &copied) == 0
            if sourceChanged(info, copied: copyExists ? copied : nil, check: changeCheck) {
                throw FileOperationError.sourceChangedDuringOperation(source)
            }
            try removeAbsorbingTransientFailure(at: source)
            return
        }
        // (相対パス, 子を積み終えたか)。子を積んだフォルダは帰りがけにもう一度出てきて、そこで消す。
        var pending: [(relative: String, expanded: Bool)] = [("", false)]
        while let (relative, expanded) = pending.popLast() {
            let sourcePath = relative.isEmpty ? source.path : source.path + "/" + relative
            let copyPath = relative.isEmpty ? copy.path : copy.path + "/" + relative
            var copied = stat()
            var original = stat()
            guard lstat(copyPath, &copied) == 0, lstat(sourcePath, &original) == 0 else { continue }
            let isDirectory = original.st_mode & S_IFMT == S_IFDIR
            guard isDirectory == (copied.st_mode & S_IFMT == S_IFDIR) else { continue }
            if isDirectory, !expanded {
                pending.append((relative, true))
                // 積む順の逆に取り出されるので、`._` を先に積んで後に消す。
                let names = try directoryEntryNames(atPath: copyPath).sorted { $0.hasPrefix("._") && !$1.hasPrefix("._") }
                pending.append(contentsOf: names.map { (relative.isEmpty ? $0 : relative + "/" + $0, false) })
                continue
            }
            if isDirectory {
                guard try directoryEntryNames(atPath: sourcePath).isEmpty else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTEMPTY), userInfo: [NSFilePathErrorKey: sourcePath])
                }
            } else if sourceChanged(original, copied: copied, check: changeCheck) {
                throw FileOperationError.sourceChangedDuringOperation(FileSystem.fileURL(path: sourcePath, isFolder: false))
            }
            try removeEntryAbsorbingTransientFailure(sourcePath, isDirectory: isDirectory)
        }
    }

    /// フォルダの中の名前を `readdir` で(`.` と `..` を除き、**`._*` も含めて**)。開けなければ errno で投げる。
    nonisolated static func directoryEntryNames(atPath path: String) throws -> [String] {
        try directoryEntries(atPath: path).map(\.name)
    }

    /// `directoryEntryNames` に `readdir` の種類(`d_type`: `DT_DIR`・`DT_REG`・`DT_LNK`… 分からないボリュームでは `DT_UNKNOWN`)を添えたもの。
    nonisolated static func directoryEntries(atPath path: String) throws -> [(name: String, type: UInt8)] {
        guard let directory = opendir(path) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
        }
        defer { closedir(directory) }
        var entries: [(name: String, type: UInt8)] = []
        while let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { entries.append((name, entry.pointee.d_type)) }
        }
        return entries
    }

    /// 別ボリュームへ写した元を消す前に、写した後に元が変わっていないかをどう確かめるか(`removeTransferredSource`)。
    nonisolated enum SourceChangeCheck {
        /// 確かめない(元がネットワークにあり、日時はサーバの都合で差し替わる)。
        case none
        /// この時刻(写し始める前)より後に ctime が変わった元を残す。ctime を利用者やアプリが書き換えられないボリューム(APFS・HFS+ など)。
        /// 更新日時を保つ書き込み(Finder のコピー、`cp -p`)も ctime は今になるので捕まえる。
        case changedSince(timespec)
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
        guard traits.trustsModificationDate else { return .none }
        if !traits.tracksStatusChange { return .matchesCopy }
        return .changedSince(currentRealTime())
    }

    /// 元の 1 項目(フォルダ以外)が、写した後に変わったとみなすか。`copied` は写した側の同じ項目(無ければ nil)。
    nonisolated static func sourceChanged(_ original: stat, copied: stat?, check: SourceChangeCheck) -> Bool {
        switch check {
        case .none:
            return false
        case let .changedSince(reference):
            return isLater(original.st_ctimespec, than: reference)
        case .matchesCopy:
            // 写した側が無い・種類が違うなら、写しと同じとは言えない(残す側に倒す)。FAT・exFAT にリンクは無いので普通のファイルだけを比べる。
            guard let copied else { return true }
            guard original.st_mode & S_IFMT == S_IFREG else { return false }
            guard copied.st_mode & S_IFMT == S_IFREG, original.st_size == copied.st_size else { return true }
            let difference = nanoseconds(original.st_mtimespec) - nanoseconds(copied.st_mtimespec)
            return abs(difference) > modificationDateToleranceNanoseconds
        }
    }

    /// 今の時刻(ファイルシステムの ctime と比べる)。
    nonisolated static func currentRealTime() -> timespec {
        var now = timespec()
        clock_gettime(CLOCK_REALTIME, &now)
        return now
    }

    private nonisolated static func isLater(_ time: timespec, than reference: timespec) -> Bool {
        time.tv_sec != reference.tv_sec ? time.tv_sec > reference.tv_sec : time.tv_nsec > reference.tv_nsec
    }

    private nonisolated static func nanoseconds(_ time: timespec) -> Int64 {
        Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec)
    }

    /// 1 項目だけを消す(フォルダは空のときだけ)。一過性の失敗の扱いは `removeAbsorbingTransientFailure` と同じ。
    private nonisolated static func removeEntryAbsorbingTransientFailure(_ path: String, isDirectory: Bool) throws {
        var attempt = 0
        while (isDirectory ? rmdir(path) : unlink(path)) != 0 {
            let code = errno
            if code == ENOENT { return }
            attempt += 1
            guard attempt <= 3, code == EPERM || code == EBUSY, !Cancellation.isRequestedInCurrentScope else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// 削除の失敗を表示言語の短い文へ(Foundation の説明は OS の言語なので、errno が分かればそちらを使う)。
    nonisolated static func removalFailureReason(_ error: any Error) -> String {
        let nsError = error as NSError
        let underlying = nsError.domain == NSPOSIXErrorDomain ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        if let underlying, underlying.domain == NSPOSIXErrorDomain { return PosixFailure.reason(Int32(underlying.code)) }
        return nsError.localizedDescription
    }

    nonisolated static func isTransientRemovalFailure(_ error: any Error) -> Bool {
        let nsError = error as NSError
        let underlying = nsError.domain == NSPOSIXErrorDomain ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return false }
        return underlying.code == Int(EPERM) || underlying.code == Int(EBUSY)
    }

    /// 書きかけを片付ける。失敗しても投げない(呼び出し側は既に別の失敗・中止を伝えている)。
    /// **自分が書いたものにだけ使う**(FileCopyEngine の失敗時の片付けもここを通る)。
    ///
    /// **書きかけに写った保護を外してから消し直す**(2026-09-14 の 2 回目の監査で実測)。copyfile はフォルダを写し終えるたびに
    /// そのフォルダの権限(0555 など)を掛け、ロック(`uchg`)も写すので、途中で止めた木は `removeItem` が EACCES / EPERM で
    /// 途中までしか消せず、宛先の名前のまま中途半端な木が残っていた(受領書が無いので取り消しでも誰も片付けない。
    /// 「置き換える」なら宛先を空けられず、元の項目が隠しフォルダに残ったままになった)。
    /// 保護を外すのは自分が書いた木だからできること ―― 他人の項目には使わない。
    nonisolated static func removePartialWrite(at url: URL) {
        try? removeAbsorbingTransientFailure(at: url)
        guard itemExists(at: url) else { return }
        liftWriteProtection(under: url)
        try? removeAbsorbingTransientFailure(at: url)
    }

    /// `root` と中の項目から、削除を断るもの(ロック・追記のみのフラグ、持ち主の書き込み・読み取り・実行権の無いフォルダ)を外す。
    /// **リンクを辿らない**(lstat / lchflags、chmod はフォルダにだけ)。フォルダは外してから中を読む(0000 のフォルダも開ける)。
    /// 再帰せずに自分のスタックで歩く(深い木でスレッドのスタックを使い切らない)。
    nonisolated static func liftWriteProtection(under root: URL) {
        let blockingFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
        var pending = [root.path]
        while let path = pending.popLast() {
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if info.st_flags & blockingFlags != 0 {
                lchflags(path, info.st_flags & ~blockingFlags)
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { continue }
            if info.st_mode & S_IRWXU != S_IRWXU {
                chmod(path, (info.st_mode & 0o7777) | S_IRWXU)
            }
            // `._*` も拾う(`directoryEntryNames`。FileManager は返さない)。
            guard let children = try? directoryEntryNames(atPath: path) else { continue }
            pending.append(contentsOf: children.map { (path as NSString).appendingPathComponent($0) })
        }
    }

    // MARK: - 消してよいか(ブロッキング側)

    /// ゴミ箱へ送る・完全に削除する前に、**何にも触らずに断る**理由(2026-10-04 の監査 FBA-11)。macOS が要るフォルダ
    /// (`isProtectedLocation`)と、親フォルダを変える許可が無い項目(読み取り専用のボリュームも)。無ければ nil。
    ///
    /// 親への許可は `access(W_OK)`(`FileOperationPreflight.checkWritable`。モードビットは SMB で嘘をつく)。完全削除(`deletePermanently`)と
    /// 入口の「すぐに削除…」だけが使う ―― ゴミ箱へ送るのは改名なので、許可が無ければ何も動かずに失敗する。`access` がサンドボックスの
    /// 許可まで答えるかは確かめていない(項目そのものへの許可だけで親から外すこと自体は通る ―― ペーストボード越しの ⌥⌘V の移動で実測、
    /// `FileBrowserOperations.paste` のコメント)。答えるとしても、取り消せない削除を断る側に倒れるだけ。
    nonisolated static func removalRefusal(for item: URL, access: borrowing FileAccess) -> FileOperationError? {
        if isProtectedLocation(item) { return .protectedLocation(item) }
        let parent = item.deletingLastPathComponent()
        do {
            try FileOperationPreflight.checkWritable(parent, access: access)
        } catch {
            return .removalNotPermitted(item: item, folder: parent)
        }
        return nil
    }

    /// `item`(フォルダなら中のフォルダも)のうち、中身を消せない最初のフォルダ(読めない・書けない・入れない)。無ければ nil。
    /// **リンクの先へは入らない**(lstat。`removeItem` はリンク自体しか消さない)。名前は `readdir` で取る(`._*` も。`directoryEntryNames`)。
    /// 自分のスタックで歩く(深い木でスレッドのスタックを使い切らない)。
    ///
    /// 積むのは**フォルダ(と種類の分からないもの)だけ**(`readdir` の `d_type`。2026-10-05 の監査 A1-4)。以前はファイルも全部積んで 1 つずつ
    /// lstat していたので、100 万項目の平らなフォルダでは全部のパスを一度に抱えた(100〜200 MB)。種類の分からないボリュームでは今までどおり
    /// lstat で見分ける。
    nonisolated static func firstUnremovableFolder(under item: URL) -> URL? {
        var pending = [item.path]
        while let path = pending.popLast() {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            guard access(path, R_OK | W_OK | X_OK) == 0, let entries = try? directoryEntries(atPath: path) else {
                return FileSystem.fileURL(path: path, isFolder: true)  // lstat でフォルダと確かめた
            }
            for entry in entries where entry.type == UInt8(DT_DIR) || entry.type == UInt8(DT_UNKNOWN) {
                pending.append((path as NSString).appendingPathComponent(entry.name))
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
    nonisolated static func isLocked(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    /// ロックを掛ける・外す。**リンクを辿らない**(lchflags。リンク先のロックを外してしまわない)。成功なら true。
    @discardableResult
    nonisolated static func setLocked(_ url: URL, _ locked: Bool) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        let flags = locked ? info.st_flags | UInt32(UF_IMMUTABLE) : info.st_flags & ~UInt32(UF_IMMUTABLE)
        return flags == info.st_flags || lchflags(url.path, flags) == 0
    }

    /// その項目自身か、フォルダなら中のどれかがロックされているか(見つけた時点で打ち切る)。
    nonisolated static func containsLockedItem(_ url: URL) -> Bool {
        isLocked(url) || !lockedItems(atOrUnder: url, stopAtFirst: true).isEmpty
    }

    /// その項目自身と、フォルダなら中のロックされた項目。**シンボリックリンクの先へは入らない**
    /// (`removeItem` はリンク自体しか消さないので、リンク先のロックを外す理由が無い。qooLibrary でレビューにより発見)。
    nonisolated static func lockedItems(atOrUnder url: URL, stopAtFirst: Bool = false) -> [URL] {
        var result: [URL] = isLocked(url) ? [url] : []
        if stopAtFirst, !result.isEmpty { return result }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [])
        else { return result }
        for case let child as URL in enumerator where isLocked(child) {
            result.append(child)
            if stopAtFirst { break }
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
    /// (`overlaps` の旧版)だったので、開いている本(ディスクの綴り)と別の項目に見え、開いている本を退避のうえゴミ箱(ゴミ箱の無い場所では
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
                for targetForm in targetForms where openForm.mayOverlap(targetForm) {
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

        /// どちらかがもう一方そのもの・その中でありうるか(畳んだ鍵で。外れなら確かめるまでもなく重ならない)。
        func mayOverlap(_ other: ComparisonForm) -> Bool {
            key.mayOverlap(other.key)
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
        let depth = outerKey.value.split(separator: "/").count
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

    /// `item` がマウントポイントそのものか、配下にマウントポイントを含むか(完全削除が断る。`deletePermanently`)。
    ///
    /// マウント表のパスは実在のパス(`/private/tmp/…`)なので、親フォルダだけシンボリックリンクを解いて比べる(項目自身は解かない ――
    /// ボリュームを指すシンボリックリンクを消すのはリンクだけで、中へは降りない)。**ファイルに触る**ので `FileSystem` の上で呼ぶ。
    nonisolated static func containsMountPoint(
        _ item: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
    ) -> Bool {
        let resolved = ItemFacts.resolvingParentLinks(item, access: access)
        return containsMountPoint(path: resolved.path, mounts: mounts) || containsMountPoint(path: item.path, mounts: mounts)
    }

    /// `path` の文字列だけで、マウントポイントそのものか配下にマウントポイントを含むかを答える(ファイルに触らない。画面の淡色用)。
    nonisolated static func containsMountPoint(path: String, mounts: VolumeTable) -> Bool {
        mounts.containsMountPoint(atOrUnder: path)
    }

    /// シンボリックリンク自体も「ある」と数える(fileExists はリンクを辿るので、リンク切れを「無い」と誤る)。
    nonisolated static func itemExists(at url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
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
        a.folding(options: .caseInsensitive, locale: nil) == b.folding(options: .caseInsensitive, locale: nil)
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

// MARK: - 始める前の問い合わせ(取っ手のメソッド)

/// 機能が断る・淡色にするを決める材料のうち、**項目へ触るもの**(計画 fs-commonization の表 3「removalRefusal」の行。段 5)。
/// 閉包の外からは呼べない(表 1 の 6)。名前と答えは以前の `FileOperationService` の static と同じ ―― 中身もそれを呼ぶ。
/// パスとマウントの表だけで決まるもの(`isProtectedLocation`・`overlaps`・`containsMountPoint(path:)`)は `FileItems` の static のまま。
nonisolated extension FileAccess {
    /// Finder の「ロック」(`uchg`)が掛かっているか。リンクを辿らない。
    func isLocked(_ url: URL) -> Bool { FileItems.isLocked(url) }

    /// その項目自身か、フォルダなら中のどれかがロックされているか。
    func containsLockedItem(_ url: URL) -> Bool { FileItems.containsLockedItem(url) }

    /// 移動でロックが邪魔をするか(`FileItems.movingIsBlockedByLock`)。
    func movingIsBlockedByLock(_ item: URL, to folder: URL, mounts: VolumeTable) -> Bool {
        FileItems.movingIsBlockedByLock(item, to: folder, mounts: mounts, access: self)
    }

    /// 「置き換える」で既存の項目のロックが邪魔をするか(`FileItems.replacingIsBlockedByLock`)。
    func replacingIsBlockedByLock(_ target: URL, deletesImmediately: Bool) -> Bool {
        FileItems.replacingIsBlockedByLock(target, deletesImmediately: deletesImmediately)
    }

    /// ゴミ箱へ送る・完全に削除する前に、何にも触らずに断る理由(`FileItems.removalRefusal`)。
    func removalRefusal(for item: URL) -> FileOperationError? {
        FileItems.removalRefusal(for: item, access: self)
    }

    /// `item` がマウントポイントそのものか、配下にマウントポイントを含むか(親のリンクを解いて見る)。
    func containsMountPoint(_ item: URL, mounts: VolumeTable = FileSystem.volumes()) -> Bool {
        FileItems.containsMountPoint(item, mounts: mounts, access: self)
    }

    /// `a` と `b` が同じ項目か(運ぶ元と宛先が同じ場所か。`FileItems.isSameEntry`)。
    func isSameEntry(_ a: URL, _ b: URL) -> Bool {
        FileItems.isSameEntry(a, b, access: self)
    }

    /// 結合できるフォルダか(リンク・パッケージは 1 つの項目)。
    func isMergeableFolder(_ url: URL) -> Bool { FileItems.isMergeableFolder(url) }

    /// `a` の変更日が `b` より新しいか(結合で残す方。読めなければ偽)。
    func isNewer(_ a: URL, than b: URL) -> Bool { FileItems.isNewer(a, than: b) }

    /// フォルダの中の名前(`._*` も含む ―― `readdir`)。開けなければ投げる。
    func directoryEntryNames(_ folder: URL) throws -> [String] {
        try FileItems.directoryEntryNames(atPath: folder.path)
    }
}
