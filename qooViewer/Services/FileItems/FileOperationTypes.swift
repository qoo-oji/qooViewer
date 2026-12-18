import Foundation

// ファイル操作エンジン(FileItems)の入出力の型(改善要望7 段階 2、2026-09-13)。
// 型と決めごとは qooLibrary の実装を写し、qooViewer の計画(docs/plans/file-browser-plan.md §2)に
// 合わせて次を変えている:
// - 一括の移動・コピーは失敗を例外で投げ切らず、**動いた分の受領書と失敗を 1 つの結果に入れて返す**
//   (TransferOutcome)。1 件も動かなかったときだけ投げる。
// - 衝突の「以降すべてに適用」は、呼び出し側ではなく 1 回の操作の中でエンジンが覚える(ConflictDecision)。
// - 中止は `Cancellation` を Options で渡す(進捗の帯の中止ボタンが持つ)。

/// 宛先に同じ名前があったときの扱い。
nonisolated enum ConflictPolicy: Sendable, Equatable {
    /// `conflictResolver` に尋ねる。
    case ask
    /// 既存を**同じフォルダへ退避してから**書き、成功したら退避をゴミ箱へ(直後の Undo で戻せる)。
    /// 中断・失敗したら退避を元へ戻す。
    case replace
    /// `name 2.ext` の名前で置く(FileNameValidation.nextAvailableName)。
    case keepBoth
    case skip
    /// フォルダ同士の衝突で、運ぶフォルダの中身を既存のフォルダへまとめる(Finder の「結合」。2026-10-24)。
    /// **コピーのときだけ**(Finder も移動では出さない ―― 実測)。中身は 1 件ずつ、宛先に無ければ置き、両方にあるフォルダは
    /// さらにまとめ、両方にあるファイル・型の違う項目は**新しい方を残す**(運ぶ側が新しければ `.replace` と同じく退避してから
    /// 置き換え、古ければ飛ばす)。フォルダ同士でない衝突では尋ね直す(「すべてに適用」で覚えた答えがファイルに当たったとき)。
    case merge
}

/// 尋ねるときに渡す 1 件ぶんの衝突。
nonisolated struct FileConflict: Sendable, Equatable {
    let source: URL
    let destination: URL
    /// 移動の衝突か(文面と、フォルダ同士で「結合」を出すかが変わる)。
    var isMove = false
    /// この後にも運ぶ項目が残っているか(「すべてに適用」を出すか)。
    var hasMoreItems = false
    /// 1 項目だけを運ぶ操作か。Finder は 1 項目のときだけ「新しい項目が…」「古い項目が…」と書き分け、複数のときは
    /// どれも「という項目がすでに…」と書く(2026-10-24 に実測)。
    var isSingleItem = true

    init(source: URL, destination: URL, isMove: Bool = false, hasMoreItems: Bool = false, isSingleItem: Bool = true) {
        self.source = source
        self.destination = destination
        self.isMove = isMove
        self.hasMoreItems = hasMoreItems
        self.isSingleItem = isSingleItem
    }
}

/// 衝突への答え。`applyToRemaining` なら同じ操作の残りの衝突にも同じ答えを使う(もう尋ねない)。
nonisolated struct ConflictDecision: Sendable, Equatable {
    /// `.ask` は受け付けない(もう一度尋ねる無限ループになるので、エンジンは失敗として扱う)。
    var policy: ConflictPolicy
    var applyToRemaining: Bool
    /// `.replace` で、置き換えられる既存の項目(自身か、すぐに消すときは中の項目)がロックされていても外して置き換える
    /// (利用者が確認で「続ける」と答えた)。false ならロックされた既存の項目は触る前に「ロックされています」で断る。
    var unlockingLocked: Bool

    init(_ policy: ConflictPolicy, applyToRemaining: Bool = false, unlockingLocked: Bool = false) {
        self.policy = policy
        self.applyToRemaining = applyToRemaining
        self.unlockingLocked = unlockingLocked
    }
}

/// 長い操作の進み具合。件数とバイト数の両方を持つ(件数だけだと巨大な 1 ファイルが 0/1 のまま
/// 止まって見え、バイトだけだと残りの件数が分からない)。
nonisolated struct FileOperationProgress: Sendable, Equatable {
    var completedBytes: Int64 = 0
    /// 0 は「総量が分からない」(数えていない ―― 同一ボリュームの移動・クローンで済むコピー)。
    var totalBytes: Int64 = 0
    var completedItems = 0
    var totalItems = 0
    /// いま運んでいる項目の名前(パスではない)。
    var currentItemName: String?

    /// 0...1。総量が分からなければ nil(不定の進捗にする)。
    var fraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, Double(completedBytes) / Double(totalBytes))
    }
}

/// 進捗の受け取り口。**どのスレッドから呼ばれるか分からない**(copyfile の status callback は
/// FileSystem のスレッドの上)ので、受け取った側がメインアクターへ移すこと。間引きは送る側
/// (ProgressTracker)が 100ms で行う。
nonisolated struct ProgressSink: Sendable {
    private let handler: @Sendable (FileOperationProgress) -> Void

    init(_ handler: @escaping @Sendable (FileOperationProgress) -> Void) {
        self.handler = handler
    }

    func report(_ progress: FileOperationProgress) {
        handler(progress)
    }
}

nonisolated struct TransferOptions: Sendable {
    var conflictPolicy: ConflictPolicy
    /// `.ask` のときに衝突 1 件ごとに呼ばれる。メインアクターで尋ねる(シート・アラート)。
    var conflictResolver: (@MainActor @Sendable (FileConflict) async -> ConflictDecision)?
    var progress: ProgressSink?
    /// 中止ボタンの旗。立てると次の区切り(項目の境目・copyfile の callback)で止まり、
    /// そこまでに運び終えた分の受領書を返す。
    var cancellation: Cancellation
    /// 移動で、ロックされた項目(同じボリュームなら項目自身、別のボリュームなら中の項目も)のロックを外して運び、
    /// 運んだ先で掛け直す(利用者が確認で「続ける」と答えた、または取り消しで自分が運んだものを戻す)。
    /// false ならロックされた項目は「ロックされています」で断る。コピーには関係しない(ロックごと写る)。
    var unlockingLocked: Bool
    /// 運ぶ直前に、項目がこの実体のままかを確かめる(`FileIdentity`。キーは渡した項目の URL)。違えば運ばずに
    /// `itemReplacedSinceOperation` の失敗にする。取り消しが「自分が運んだそのもの」だけを戻すため(2026-09-15 の 4 回目の監査。
    /// 取り消しは元のフォルダごとにまとめて運ぶので、始める前の 1 回の確認では、長い取り消しの間に置き換わった項目を運んでいた)。
    var expectedIdentities: [URL: FileIdentity]
    /// 「置き換える」で退避してはいけない場所(ビューアで開いている本のパス。`MangaBook.pathsInUse`)。宛先にある同じ名前の項目が
    /// このどれかそのもの・その祖先・その中なら、**置き換えずにその項目だけを飛ばし、失敗として返す**(残りは続ける)。
    ///
    /// 2026-10-04 の監査 FBA-1・決定 17(a)。以前は開いている本の照合が運ぶ元(`FileBrowserOperations.refusesBecauseOpenInViewer`)
    /// だけで、宛先で置き換えられる側は見ていなかったので、開いている本が退避のうえゴミ箱(ゴミ箱の無い場所では完全削除)へ送られた。
    /// 衝突の確認(`conflictResolver`)で照合するだけでは塞がらない ―― 「すべてに適用」で決まった 2 件目以降と、やり直し(実行時の
    /// Options をそのまま使う)は確認を通らない。だからエンジンが**答えの後・退避の直前に**毎回問い合わせる(その間に別のウインドウで
    /// 開かれた本も当たる)。nil なら照合しない(テスト・取り消しの `.keepBoth` は置き換えない)。照合は綴りの違い(大文字小文字・NFC/NFD)を
    /// 畳み、実体で確かめる(`FileItems.replacedItemOverlaps`。2026-10-04 のレビュー R3-1)。
    var protectedFromReplacing: (@MainActor @Sendable () -> [String])?
    /// 運ぶ項目そのものの名前が宛先の上限(SMB の 255 バイト ―― `FileOperationPreflight.nameByteLimit`)を超えていたときに尋ねる口
    /// (Finder の「コピーできない項目をスキップして、ほかの項目のコピーを続行しますか?」。2026-10-24)。true ならその項目を飛ばして
    /// 残りを運び(`TransferOutcome.skipped`)、false なら何も運ばずに中止として返す。nil なら尋ねずに、事前検査が
    /// `nameTooLongForDestination` で断る(以前どおり)。フォルダの**中の**項目の名前は尋ねずに断る(中だけを飛ばしては写せない)。
    var longNameResolver: (@MainActor @Sendable ([URL]) async -> Bool)?

    init(
        conflictPolicy: ConflictPolicy = .ask,
        conflictResolver: (@MainActor @Sendable (FileConflict) async -> ConflictDecision)? = nil,
        progress: ProgressSink? = nil,
        cancellation: Cancellation = Cancellation(),
        unlockingLocked: Bool = false,
        expectedIdentities: [URL: FileIdentity] = [:],
        protectedFromReplacing: (@MainActor @Sendable () -> [String])? = nil,
        longNameResolver: (@MainActor @Sendable ([URL]) async -> Bool)? = nil
    ) {
        self.conflictPolicy = conflictPolicy
        self.conflictResolver = conflictResolver
        self.progress = progress
        self.cancellation = cancellation
        self.unlockingLocked = unlockingLocked
        self.expectedIdentities = expectedIdentities
        self.protectedFromReplacing = protectedFromReplacing
        self.longNameResolver = longNameResolver
    }
}

// MARK: - 結果

/// 項目の実体の見分け(取り消しの前に「操作で作った・運んだそのもの」かを確かめる。2026-09-14)。
///
/// ■ なぜ要るか
/// 受領書はパスで持つので、操作のあとで同じパスに**別の項目**が来ると、取り消しがそれを自分のものと取り違える
/// (取り消せない移動は履歴に積まないので、前の操作が作った場所へ同じ名前の項目を移動してくると、⌘Z が
/// **移動してきた項目を**ゴミ箱へ送った ―― 計画 §4.14。Finder など外での置き換えでも同じ)。
///
/// ■ 何で見分けるか
/// デバイス番号 + inode + 作成日時。**履歴はメモリの中だけ**(アプリを閉じれば消える)なので、同じセッションの中で
/// 比べられればよい。デバイス番号はマウントし直すと変わる(メモ st-dev-changes-with-mount-order)が、そのときは
/// 「別の項目」と見なして断る側に倒れるだけ。inode だけにしないのは、exFAT/FAT の inode が場所から作られ、
/// 同じ場所に置き直した別のファイルが同じ番号になるため。
nonisolated struct FileIdentity: Sendable, Hashable, Codable {
    let device: Int32
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int

    /// **リンクを辿らない**(lstat)。無ければ nil。ブロッキングするので FileSystem の上で呼ぶ。
    static func of(_ url: URL, access: borrowing FileAccess) -> FileIdentity? {
        guard let facts = ItemFacts.read(url, followsLink: false, access: access) else { return nil }
        return FileIdentity(
            device: facts.device, inode: facts.inode,
            birthSeconds: facts.birthSeconds, birthNanoseconds: facts.birthNanoseconds
        )
    }

    /// `url` にあるのが `expected` の項目か。`expected` が nil(記録できなかった)なら、あるかどうかだけで判断する
    /// (記録できないのは作った直後に lstat が失敗したときだけで、以前の動作に戻るだけ)。
    static func matches(_ url: URL, _ expected: FileIdentity?, access: borrowing FileAccess) -> Bool {
        guard let current = of(url, access: access) else { return false }
        return expected.map { $0 == current } ?? true
    }
}

/// 1 件の移動・コピーで実際に起きたこと。**Undo はこれだけを頼りに組み立てる。**
nonisolated struct TransferReceipt: Sendable, Equatable {
    let source: URL
    /// 実際に置いた場所(`.keepBoth` なら `name 2.ext`)。
    let destination: URL
    /// `.replace` で置き換えた既存の項目を送ったゴミ箱の中の場所(送れなかった・置き換えていないなら nil)。
    let replacedItemInTrash: URL?
    /// 置いた直後の `destination` の実体(FileIdentity)。取り消しはこれと一致するときだけ手を付ける。
    var identity: FileIdentity?
    /// ゴミ箱へ送った直後の、置き換えた項目の実体(`TrashReceipt.identity` と同じ役目)。
    var replacedItemIdentity: FileIdentity?
    /// `.replace` で既存の項目を置き換えたか(ゴミ箱へ送れず消した場合も true)。保存データの付け替え役が、置き換えられた本の
    /// 保存データを新しい項目に残さないために使う(`FileSystemChange.replaced`)。
    var didReplace = false

    init(
        source: URL, destination: URL, replacedItemInTrash: URL?, identity: FileIdentity? = nil,
        replacedItemIdentity: FileIdentity? = nil
    ) {
        self.source = source
        self.destination = destination
        self.replacedItemInTrash = replacedItemInTrash
        self.identity = identity
        self.replacedItemIdentity = replacedItemIdentity
    }
}

/// 失敗した 1 件と、その理由(表示言語の文)。
nonisolated struct FailedItem: Sendable, Equatable {
    /// 見せる名前(ファイルなら lastPathComponent、まとめた操作なら操作の名前)。
    let name: String
    /// 対象のファイル。ファイルを指さない失敗(まとめた操作の子の取り消し)では nil。
    let url: URL?
    let reason: String

    init(url: URL, reason: String) {
        name = url.lastPathComponent
        self.url = url
        self.reason = reason
    }

    init(name: String, reason: String) {
        self.name = name
        url = nil
        self.reason = reason
    }
}

/// 一括の移動・コピーの結果。**部分失敗は捨てない**: 30 件目で失敗しても、動いた 29 件の受領書は
/// ここに残る(捨てると、動いたファイルを Undo で戻す手段が無くなる。qooLibrary で監査により発見)。
nonisolated struct TransferOutcome: Sendable, Equatable {
    var receipts: [TransferReceipt] = []
    /// 止まった原因の項目(最初の失敗で止まるので多くて 1 件)と、**止めずに飛ばした項目**(置き換える相手がビューアで開いている本 ――
    /// `TransferOptions.protectedFromReplacing`。2026-10-04 の監査 FBA-1)。
    var failures: [FailedItem] = []
    /// 衝突で `.skip` を選んだ項目。
    var skipped: [URL] = []
    /// 失敗・中止のあと手を付けなかった項目。
    var unprocessed: [URL] = []
    var wasCancelled = false

    var isCompleteSuccess: Bool { failures.isEmpty && unprocessed.isEmpty && !wasCancelled }
}

nonisolated struct RenameReceipt: Sendable, Equatable {
    let original: URL
    let renamed: URL
    /// 名前を変えた直後の実体(TransferReceipt.identity と同じ役目)。
    var identity: FileIdentity?

    init(original: URL, renamed: URL, identity: FileIdentity? = nil) {
        self.original = original
        self.renamed = renamed
        self.identity = identity
    }
}

nonisolated struct TrashReceipt: Sendable, Equatable {
    let originalURL: URL
    /// `NSWorkspace.recycle` が返したゴミ箱の中の場所。返らなかった(送れたのに場所が分からない)なら nil ――
    /// その項目は Undo で戻せない。
    let trashURL: URL?
    /// 送った直後のゴミ箱の中の実体。**戻すのはこれと一致するときだけ**(2026-09-14 の 2 回目の監査。ゴミ箱を空にした後で同じ名前の
    /// 項目を捨てると、以前は ⌘Z がその別の項目を元の場所へ戻した)。nil なら場所だけで判断する(以前の動作)。
    var identity: FileIdentity?

    init(originalURL: URL, trashURL: URL?, identity: FileIdentity? = nil) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.identity = identity
    }
}

nonisolated struct TrashOutcome: Sendable, Equatable {
    var receipts: [TrashReceipt] = []
    var failures: [FailedItem] = []
}

nonisolated struct DeletionOutcome: Sendable, Equatable {
    var deleted: [URL] = []
    var failures: [FailedItem] = []
}

nonisolated struct RestoreOutcome: Sendable, Equatable {
    /// 戻せた項目(元の場所)。
    var restored: [URL] = []
    var failures: [FailedItem] = []
}

// MARK: - エラー

/// ファイル操作の失敗。**書き始める前に分かるものは書き始める前に投げる**(1 バイトも書かない)。
nonisolated enum FileOperationError: Error, Sendable, Equatable {
    /// `.ask` なのに `conflictResolver` が無い、または答えが `.ask` だった。
    case conflictResolutionRequired(destination: URL)
    /// その名前の項目が既にある(新規フォルダ・名前の変更)。
    case alreadyExists(URL)
    /// 対象の項目が無い。
    case itemMissing(URL)
    /// POSIX の失敗で止まった。errno を畳まずに持つ(容量不足か権限かを言い分けるため)。
    case posixFailure(item: URL, errnoCode: Int32)
    /// 窓口が名前の無い失敗(`ItemProblem.other`)を返した。理由は OS の説明のまま(表 2 の 21。段 6)。
    case failedWithReason(item: URL, reason: String)
    /// 始める前に空きが足りないと分かった。`required` は書く量に余裕(FileOperationPreflight.freeSpaceMargin)を足した値。
    case insufficientFreeSpace(required: Int64, available: Int64, destination: URL)
    /// フォルダをそれ自身かその配下へ運ぼうとした。copyfile は 332 階層まで自己増殖してから
    /// ENAMETOOLONG で止まり、ゴミの木を残した(qooLibrary 実測)。
    case destinationInsideSource(source: URL, destination: URL)
    case destinationIsReadOnly(URL)
    /// `access(W_OK)` が通らない。モードビットも `volumeIsReadOnly` も SMB では嘘をつくので別に持つ。
    case destinationNotWritable(URL, errnoCode: Int32)
    /// その場所にゴミ箱が無い。呼び出し側が先に `TrashAvailability` で見て完全削除へ振り分けるのが
    /// 本筋で、これは取りこぼしの最後の砦。
    case trashUnavailable(URL)
    /// 待つのをやめた(I/O が止まったのではない)。
    case timedOut(seconds: Double)
    case invalidName(String, reason: FileNameValidation.Failure)
    /// 出来上がるパスが上限(全形式で 1024 バイト = PATH_MAX)を超える。
    case pathTooLong(item: URL, resultingBytes: Int, limitBytes: Int)
    /// 運んでいる間に元が書き換えられた。移動なら元を消さず、写した側を片付けてある。
    case sourceChangedDuringOperation(URL)
    /// 取り消しで戻そうとした項目が、操作の後で別の項目に置き換わっていた(`TransferOptions.expectedIdentities`)。運んでいない。
    case itemReplacedSinceOperation(URL)
    /// 名前が宛先の上限を超える(SMB は UTF-8 で 255 バイト。数えるのは NFC に直した形 ―― `FileOperationPreflight.nameBytesAtDestination`)。
    case nameTooLongForDestination(name: String, lengthBytes: Int, limitBytes: Int)
    /// 1 ファイルが宛先の上限を超える(FAT32 は 4GB 弱)。
    case fileTooLargeForDestination(item: URL, size: Int64, limit: Int64)
    /// 「置き換える」で退避した元の項目を戻せなかった。元の項目は `backup` の名前(先頭がドット)で残っている。
    case replaceBackupOrphaned(backup: URL, target: URL)
    /// 項目がロックされている(Finder の「ロック」)。ゴミ箱へ送る・完全に削除する・置き換えるのどれもできない。
    case itemLocked(URL)
    /// 別ボリュームへの移動で、写し終えたが元を消せなかった。**写しは宛先に残してある**(元は途中まで消えているかもしれない)。
    /// 投げずに `TransferOutcome.failures` の理由の文として使う(FileCopyEngine.Outcome.copiedButSourceRemains)。
    case sourceRemainsAfterMove(item: URL, reason: String)
    /// 「置き換える」で書き終えたが、置き換えられた元の項目をゴミ箱へ送れなかった。**消さずに `backup`(先頭がドットの隠しフォルダ)に
    /// 残してある**。投げずに `TransferOutcome.failures` の理由の文として使う。
    case replacedItemKept(backup: URL, target: URL)
    /// ボリュームそのもの(マウントポイント)を移動しようとした。
    case volumeCannotBeMoved(URL)
    /// ボリュームそのもの、またはボリュームがマウントされているフォルダを完全に削除しようとした(2026-09-23 の 3 回目の監査の高 1)。
    case volumeCannotBeDeleted(URL)
    /// 「置き換える」の相手がビューアで開いている本(またはそれを含む・その中にある)なので、置き換えずに飛ばした
    /// (`TransferOptions.protectedFromReplacing`。2026-10-04 の監査 FBA-1)。投げずに `TransferOutcome.failures` の理由の文として使う。
    case replacingOpenBook(URL)
    /// 親フォルダ(または中のフォルダ)を変える許可が無いので、**何も消さずに**断った(完全削除・ゴミ箱。2026-10-04 の監査 FBA-11:
    /// 以前は中身を消し進めてから、最後に親から外すところで失敗していた)。`folder` は許可の無いフォルダ。
    case removalNotPermitted(item: URL, folder: URL)
    /// macOS が要るフォルダ(ホームとその標準のフォルダ・/Users など。`FileItems.isProtectedLocation`)なので、移動・名前の変更・
    /// 削除を断った(2026-10-04 の監査 FBA-11。ツリーの根の行と揃える)。
    case protectedLocation(URL)
    /// 圧縮で、同じ名前(大文字小文字を区別しない)の項目が 2 つ最上位に並んだ(エイリアスの先の実体と同じ名前の項目。
    /// `ZipCompressor.collect`、2026-09-29 の監査)。何も書いていない。
    case duplicateArchiveEntryName(name: String, item: URL)
}

// 失敗の文言(Finder と同じ言い回しの説明・errno の短い文・守る場所の名前)は機能の側の
// Services/FileOperations/FileOperationErrorText.swift(表 1 の 2)。
