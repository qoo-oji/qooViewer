import AppKit
import Combine
import Foundation
import Synchronization

// MARK: - ボリュームの表

/// 利用者に見せる区分(画面の文言が「ネットワークボリューム」と名指している所と、その文言で説明している決まり ―― 自動リネームの
/// 対象 ―― と、ゴミ箱の有無だけが使う)。振る舞いの分岐は `VolumeTraits` で行う(ファイルシステムの種類を足し・外しても機能は変わらない)。
nonisolated enum VolumeLocation: Sendable, Equatable {
    case thisMac
    case network
}

/// ボリュームの性質。種類との対応は `VolumeTable.traits(fileSystemType:isLocal:)` の 1 つの表だけにある。
nonisolated struct VolumeTraits: Sendable, Equatable {
    /// 触ると止まりうる(応答しない共有では SMB 30 秒、NFS hard は無限に戻らない)。メインで触らない・裏でも控えめに触る所が見る。
    var mayStall: Bool
    /// 名前のバイト数の上限(ファイルシステムが 255 文字ではなく 255 バイトで断るもの)。nil は上限を見ない。
    var maxNameLength: Int?
    /// 更新日時を信じて比べてよい(写した後の確かめ)。
    var trustsModificationDate: Bool
    /// 状態変更日時(ctime)が時刻として比べられる。FAT・exFAT では更新日時そのもの。
    var tracksStatusChange: Bool

    /// 載っているボリュームが表に無いとき(マウントの表が読めなかった)の答え。以前の `MountTable` と同じく、止まりうるとはせず
    /// (`isRemote` は false)、更新日時も信じない(`isLocal` は false)。
    static let unknown = VolumeTraits(mayStall: false, maxNameLength: nil, trustsModificationDate: false, tracksStatusChange: true)
}

/// マウントされている 1 つのボリューム。マウントの表だけで決まる欄と、窓口がメインの外で読んで持つ表示名 `name`。
nonisolated struct VolumeInfo: Sendable, Equatable {
    /// マウント先のパス(`/`、`/Volumes/Backup`)。
    let rootPath: String
    /// 表示名(「Macintosh HD」)。窓口がメインの外で読んで持つ ―― 読む前・読めなかったら nil(綴りの名前を使う)。
    fileprivate(set) var name: String?
    /// Finder に出さないマウント(`MNT_DONTBROWSE`。Time Machine のスナップショット・データ側のボリュームなど)。
    let isHiddenFromBrowsing: Bool
    let location: VolumeLocation
    /// 共有のホスト(SMB のマウント元 `//[利用者@]ホスト/共有` から。取れない種類では nil)。
    let server: String?
    let traits: VolumeTraits
    /// マウント元(`f_mntfromname`)。ボリュームの同定(`volumeIdentifier`)だけが使う。
    fileprivate let mountedFrom: String

    var root: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }
}

/// ボリュームへ**問い合わせて**分かる値(`FileAccess.volumeDetails`)。表示名はここに持たない(`VolumeInfo.name`)。
/// 空き容量はここに持たない(`FileAccess.availableCapacity` ―― 問い合わせが重いので、読み取り専用か・上限などだけを見る所に払わせない)。
nonisolated struct VolumeDetails: Sendable, Equatable {
    /// 全体の容量。取れなければ nil。
    let totalCapacity: Int64?
    let isReadOnly: Bool
    let isRemovable: Bool
    let isEjectable: Bool
    /// 内蔵か。答えないボリュームでは nil(取り外しのボタンは「内蔵でない」と答えたものにだけ付ける)。
    let isInternal: Bool?
    /// 1 ファイルの上限(FAT32 は 4 GB 弱)。答えない形式では nil。
    let maximumFileSize: Int64?
    /// クローン(APFS の複製)で写せるか(`volumeSupportsFileCloning`)。利用者の項目の操作の下調べが「バイトを運ばない」と見るのに使う
    /// (段 6 まで `FileOperationPreflight.willBeCloned` が resourceValues を直に読んでいた)。
    let supportsCloning: Bool
}

nonisolated extension FileAccess {
    /// `url` のあるボリュームへ問い合わせる(**止まりうる** ―― 応答しない共有では返ってこない。呼ぶ所は今までと同じく、ネットワーク越しで
    /// 問い合わせたくない所は `VolumeTable` の値で先に避ける)。`url` が無ければ nil(在る祖先を渡すのは呼び出し側)。
    func volumeDetails(of url: URL) -> VolumeDetails? {
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeIsReadOnlyKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeMaximumFileSizeKey,
            .volumeSupportsFileCloningKey,
        ]) else { return nil }
        return VolumeDetails(
            totalCapacity: values.volumeTotalCapacity.map(Int64.init),
            isReadOnly: values.volumeIsReadOnly == true,
            isRemovable: values.volumeIsRemovable == true,
            isEjectable: values.volumeIsEjectable == true,
            isInternal: values.volumeIsInternal,
            maximumFileSize: values.volumeMaximumFileSize.flatMap { $0 > 0 ? Int64($0) : nil },
            supportsCloning: values.volumeSupportsFileCloning == true
        )
    }

    /// `url` のあるボリュームの空き容量(バイト)。`volumeAvailableCapacity` と `volumeAvailableCapacityForImportantUsage` の**大きい方**
    /// (計画の表 2 の 12、2026-12-17 に依頼者が了承)。どちらも小さすぎる値を返す実測がある ―― ForImportantUsage は 2.52 TB 空いている
    /// ボリュームで数十 MB を返して書き出しが誤って「空き容量不足」を出した(利用者の報告)、小さなボリューム(200 MB のイメージ)では 0 を
    /// 返した(qooLibrary)。どちらも取れなければ nil。**重い**(ForImportantUsage は 1 回 約 15 ms ―― 2026-12-18 の実測。素の値は 0.04 ms)
    /// ので `volumeDetails` と分けてある。
    func availableCapacity(of url: URL) -> Int64? {
        Self.availableCapacity(of: url)
    }

    /// 上と同じ。取っ手を持たない窓口の中の口(`FileSystem.openForReading` の読み込み層の確かめ)だけが使う。
    static func availableCapacity(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]) else { return nil }
        return [values.volumeAvailableCapacity.map(Int64.init), values.volumeAvailableCapacityForImportantUsage].compactMap { $0 }.max()
    }
}

/// **いまマウントされているボリュームの表**。ファイルシステムに触れずに答える(`FileSystem.volumes()` が作る)。
///
/// 改善要望7 段階 2(2026-09-13)に qooLibrary から写した `MountTable` を、ファイルシステムの窓口へ移したもの(計画の段 2、2026-12-17)。
///
/// 「この場所はネットワークか」「同じボリュームか」を素直に書くと `resourceValues` や `statfs(path)` になり、どちらも**その場所の
/// ファイルシステムへ問い合わせる**。相手が応答しなければ戻ってこない(SMB 30 秒、NFS hard は無限)。`getmntinfo_r_np(MNT_NOWAIT)` は
/// カーネルが控えているマウント表を写すだけで、どこにも問い合わせない。**`MNT_WAIT` を渡してはならない**(各ファイルシステムに statfs を
/// 要求する)。`getmntinfo` ではなく `_r_np` 版: 前者はプロセス共有の静的バッファを返すので、別スレッドが同時に呼ぶと互いの結果を壊す。
///
/// 作るのは 1 回 0.13〜0.5 ms(マウントの数による。qooLibrary の 97 件で 0.13 ms、2026-12-17 の 110 件の機で 0.47 ms)。マウントの表が
/// 前と同じなら、作らずに前の表を返す(`reading`)。
nonisolated struct VolumeTable: Sendable, Equatable {
    /// マウントの表の 1 行(テストが作り物の表を組むのにも使う)。
    struct Mount: Sendable, Equatable {
        /// マウント先(`f_mntonname`)。
        let mountPoint: String
        /// マウント元(`f_mntfromname`)。例: `/dev/disk3s1`、`//user@server/share`。
        let mountedFrom: String
        /// ファイルシステム種別(`f_fstypename`)。例: `apfs`、`smbfs`、`exfat`。窓口の外へは出さない(`VolumeTraits` へ写す)。
        let fileSystemType: String
        /// `MNT_LOCAL` が立っているか(qooLibrary が 9 種のボリュームで `volumeIsLocalKey` と一致することを実測済み)。
        let isLocal: Bool
        /// `MNT_DONTBROWSE`。
        let isHiddenFromBrowsing: Bool
    }

    /// マウントの表の並びのまま。
    let all: [VolumeInfo]
    /// `all` のマウント先の場所の鍵(同じ並び)。パスとマウント先は鍵で比べる(同定の共通部品の窓口 A。`/private/tmp/…` に
    /// 付けたボリュームの上のパスを `/tmp/…` と書いても、データ側の頭の付いた綴りでも、同じマウントに当たる)。
    private let keys: [PlaceKey]

    init(mounts: [Mount], names: [String: String] = [:]) {
        all = mounts.map { mount in
            VolumeInfo(
                rootPath: mount.mountPoint, name: names[mount.mountPoint], isHiddenFromBrowsing: mount.isHiddenFromBrowsing,
                location: mount.isLocal ? .thisMac : .network,
                server: mount.fileSystemType == "smbfs" ? Self.host(ofMountedFrom: mount.mountedFrom) : nil,
                traits: Self.traits(fileSystemType: mount.fileSystemType, isLocal: mount.isLocal),
                mountedFrom: mount.mountedFrom)
        }
        keys = mounts.map { PlaceKey(path: $0.mountPoint) }
    }

    /// いまのマウント表を写し取る。**ファイルシステムには触れない**(メインから呼んでよい)。表示名は `names` か、窓口が読んで持つもの。
    static func reading(names: [String: String]? = nil) -> VolumeTable {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return VolumeTable(mounts: []) }
        defer { free(buffer) }
        var mounts: [Mount] = []
        mounts.reserveCapacity(Int(count))
        for index in 0..<Int(count) {
            var raw = buffer[index]
            mounts.append(Mount(
                mountPoint: string(from: &raw.f_mntonname),
                mountedFrom: string(from: &raw.f_mntfromname),
                fileSystemType: string(from: &raw.f_fstypename),
                isLocal: raw.f_flags & UInt32(MNT_LOCAL) != 0,
                isHiddenFromBrowsing: raw.f_flags & UInt32(MNT_DONTBROWSE) != 0
            ))
        }
        let names = names ?? FileSystem.volumeNames.withLock { $0 }
        return last.withLock { last in
            if last.mounts != mounts || last.names != names {
                last = (mounts, names, VolumeTable(mounts: mounts, names: names))
            }
            return last.table
        }
    }

    /// 前に作った表。マウントの表と表示名が同じなら使い回す(費用のほとんどは、マウント先ごとに場所の鍵を作る所。2026-12-26 の実測)。
    private static let last = Mutex<(mounts: [Mount], names: [String: String], table: VolumeTable)>(([], [:], VolumeTable(mounts: [])))

    // MARK: - 問い合わせ

    /// 一覧に並べる顔ぶれ(Finder に出すもの ―― `MNT_DONTBROWSE` でない)。
    var browsable: [VolumeInfo] { all.filter { !$0.isHiddenFromBrowsing } }

    /// `path` を含むボリュームのうち**いちばん深いもの**。マウントは入れ子になる(`/` の中に `/Volumes/…`)ので、最長一致でなければ
    /// 何もかもが起動ボリューム扱いになる。
    ///
    /// - Note: 外れたボリューム上のパスは `/` まで後退する(`/` は常にある)。「そのボリュームがまだあるか」はこれで判定せず、
    ///   `isOnDisconnectedVolume` を使う。
    func volume(containing path: String) -> VolumeInfo? {
        let target = PlaceKey(path: path)
        var best: (volume: VolumeInfo, depth: Int)?
        for (volume, key) in zip(all, keys) where target.isAtOrUnder(key) {
            let depth = key.value.count
            if best == nil || depth > best!.depth {
                best = (volume, depth)
            }
        }
        return best?.volume
    }

    /// URL 版。綴りは窓口 A の `PlaceKey.spelling`(文字列だけ。2026-12-13 まで `standardizedFileURL` で、`/private` で始まるパスでは実在を見に行った)。
    func volume(containing url: URL) -> VolumeInfo? {
        volume(containing: PlaceKey.spelling(of: url))
    }

    /// `url` が載っているボリュームの性質(表に無ければ `VolumeTraits.unknown`)。
    func traits(of url: URL) -> VolumeTraits {
        volume(containing: url)?.traits ?? .unknown
    }

    /// パスの文字列版(URL の綴りを通さず、文字列だけで決まる)。
    func traits(ofPath path: String) -> VolumeTraits {
        volume(containing: path)?.traits ?? .unknown
    }

    /// 2 つの場所が同じマウントの上にあるか(同一ボリューム内の移動はバイトを運ばない、の判定)。
    func areOnSameVolume(_ a: URL, _ b: URL) -> Bool {
        guard let left = volume(containing: a), let right = volume(containing: b) else { return false }
        return left.rootPath == right.rootPath
    }

    /// そのパスがいまのマウント先そのものか。
    func isMountPoint(_ path: String) -> Bool {
        keys.contains(PlaceKey(path: path))
    }

    /// `path` がマウント先そのものか、配下にマウント先を含むか(文字列だけ。鍵で比べる)。
    func containsMountPoint(atOrUnder path: String) -> Bool {
        let target = PlaceKey(path: path)
        return keys.contains { $0.isAtOrUnder(target) }
    }

    /// `url` がいま繋がっていないボリューム上を指しているか。
    ///
    /// **`volume(containing:)` で判定してはいけない**: 外れたボリューム配下のパスは最長一致が `/` まで後退し、「繋がっている」と
    /// 答えてしまう。`/Volumes/<名前>` を取り出して表に居るかを見る。パスの実体は見ない(ブロックしうるうえ、外れても空のフォルダが
    /// 残ることがある)。
    func isOnDisconnectedVolume(_ url: URL) -> Bool {
        // 綴りは窓口 A(`PlaceKey.spelling`。データ側の頭 `/System/Volumes/Data` も外すので、その綴りの `/Volumes/…` も見分ける ――
        // 2026-12-13 まで `standardizedFileURL` で、頭が残って「繋がっている」と答え、`/private` のパスでは実在を見に行った)。
        let path = PlaceKey.spelling(of: url)
        if let volume = volume(containing: path), volume.rootPath != "/" { return false }
        guard let volumeRoot = PlaceKey.volumeRoot(of: path) else { return false }
        return !isMountPoint(volumeRoot)
    }

    /// ボリュームを同定する文字列。止まりえないボリュームは `volumeUUIDString`(マウント順で変わらない ―― FileNodeIdentifier の
    /// 型コメント)、UUID を持たないボリューム(SMB など)はマウント元のハッシュ。
    ///
    /// - Note: UUID の読み取りは**そのボリュームへの問い合わせ**なので、止まりえないボリュームのときだけ行う。`FileSystem` の上から
    ///   呼ぶこと。UUID の読み方は窓口 B(`ItemFacts.volumeUUID`。記録が書く値と同じ読み方)。
    func volumeIdentifier(of url: URL, access: borrowing FileAccess) -> String? {
        guard let volume = volume(containing: url) else { return nil }
        if !volume.traits.mayStall, let uuid = ItemFacts.volumeUUID(of: volume.root, access: access) {
            return uuid
        }
        return "mount:" + String(volume.mountedFrom.hashValueStable, radix: 16)
    }

    // MARK: - 種類の表

    /// ファイルシステムの種類と性質の対応(窓口の中の 1 つの表)。分からない種類は MNT_LOCAL だけで決める。
    private static func traits(fileSystemType: String, isLocal: Bool) -> VolumeTraits {
        let type = fileSystemType.lowercased()
        return VolumeTraits(
            mayStall: !isLocal,
            // SMB は名前を 255 バイトで断る(UTF-8 の日本語は 85 文字前後。以前の `FileOperationPreflight.nameByteLimit`)。
            maxNameLength: type == "smbfs" ? 255 : nil,
            trustsModificationDate: isLocal,
            // FAT・exFAT の ctime は更新日時そのもので、時刻と比べられない(以前の `FileItems.fileSystemsWithoutChangeTime`)。
            tracksStatusChange: !["msdos", "exfat"].contains(type))
    }

    /// `//[利用者@]ホスト[:ポート]/共有` のホスト(百分率符号化を解いたもの)。形が違えば nil。
    static func host(ofMountedFrom mountedFrom: String) -> String? {
        guard mountedFrom.hasPrefix("//") else { return nil }
        let rest = mountedFrom.dropFirst(2)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        var authority = rest[..<slash]
        if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
        if let colon = authority.lastIndex(of: ":") { authority = authority[..<colon] }
        guard !authority.isEmpty else { return nil }
        return String(authority).removingPercentEncoding ?? String(authority)
    }

    private static func string<T>(from field: inout T) -> String {
        withUnsafeBytes(of: &field) { raw in
            guard let base = raw.baseAddress else { return "" }
            return String(cString: base.assumingMemoryBound(to: CChar.self))
        }
    }
}

private extension String {
    /// 起動をまたいで同じ値になるハッシュ(FNV-1a)。`hashValue` は起動ごとに種が変わるので鍵にできない。
    nonisolated var hashValueStable: UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}

// MARK: - 窓口の口

/// ボリュームの着脱・改名(`FileSystem.volumeChanges`)。表示名を読み終えて変わったときも `.renamed` が届く。
nonisolated enum VolumeChange: Sendable, Hashable {
    case mounted
    case unmounted
    case renamed
}

nonisolated extension FileSystem {
    /// いまのボリュームの表(マウントの表だけで決まる。取っ手を要らない ―― メインから呼んでよい)。
    static func volumes() -> VolumeTable {
        VolumeTable.reading()
    }

    /// ボリュームの着脱・改名の知らせ。**メインで届く**。購読は窓口に 1 つ(`VolumeNotices.shared`)で、呼ぶたびに購読者ごとの流れを返す。
    static func volumeChanges(_ kinds: Set<VolumeChange> = [.mounted, .unmounted]) -> AnyPublisher<VolumeChange, Never> {
        VolumeNotices.shared.changes(kinds)
    }

    /// 起動の後にメインの外で 1 回: 前回までの起動が残した一時の項目を片付け(ディレクトリの走査を伴うので起動の邪魔をしない ――
    /// `TemporaryFileStore` の型コメント)、ボリュームの表示名を読む(読み終えて変わったら `.renamed` が届く)。
    static func prepareAtLaunch() async {
        _ = VolumeNotices.shared
        // 待たない(表示名の読み出しを遅らせない。以前も別々の Task だった)。
        submit(urgency: .soon) { _ in TemporaryFileStore.removeStaleSessionDirectories() }
        await readVolumeNames()
    }

    /// ボリュームをアンマウントする(`FileManager.unmountVolume`、選択肢なし ―― 同じディスクのほかのボリュームは外さず、ディスクも
    /// 取り出さない)。App Sandbox の中から権限もダイアログも無しに通る(2026-10-25 実測: SMB の共有を 0.17 秒)。使用中なら失敗を投げる。
    /// `.withoutUI`: 失敗の知らせはアプリが出す(docs/09 の作法の文面)。macOS 自身の表示と二重にしない。
    static func unmount(_ root: URL) async throws {
        let error: (any Error)? = await withCheckedContinuation { continuation in
            FileManager.default.unmountVolume(at: root, options: [.withoutUI]) { error in
                continuation.resume(returning: error)
            }
        }
        if let error { throw error }
    }

    // MARK: - 表示名

    /// 読んだ表示名(マウント先のパス → `volumeLocalizedName`)。
    static let volumeNames = Mutex<[String: String]>([:])
    /// 読んでいる最中のマウント先(応答しない共有を読み直すたびに、止まるスレッドを増やさない)。
    private static let volumeNameReads = Mutex<Set<String>>([])

    /// ボリュームの入口(`/` と `/Volumes/<名前>` ―― パスバーの根と「コンピュータ」の一覧に出る所)の表示名を、1 つずつ別の実行先で読む
    /// (応答しない共有が 1 つあっても、ほかの名前は待たせない)。Finder に出さないボリューム(`-nobrowse` で付けたディスクイメージ)も
    /// 読む ―― 以前はパスバーがローカルなら問い合わせていた。外れたボリュームの名前は捨てる。読んだ名前が変わったら `.renamed` を流す。
    ///
    /// 応答しない共有があると、その名前を読み終えるまで戻らない。範囲外(2026-12-18 のレビュー、.claude/plans/branch-review-triage-2026-12-18.md
    /// の 6a): 戻りを待つ者がいない(`prepareAtLaunch` は投げっぱなしの Task、ボリュームの知らせも同じ)うえ、名前は 1 つ読むごとに知らせる。
    static func readVolumeNames() async {
        let roots = Set(VolumeTable.reading(names: [:]).all.map(\.rootPath).filter { $0 == "/" || PlaceKey.volumeRoot(of: $0) == $0 })
        let dropped = volumeNames.withLock { names in
            let gone = names.keys.filter { !roots.contains($0) }
            gone.forEach { names[$0] = nil }
            return !gone.isEmpty
        }
        if dropped { VolumeNotices.shared.noteNamesChanged() }
        await withTaskGroup(of: Void.self) { group in
            for root in roots where volumeNameReads.withLock({ $0.insert(root).inserted }) {
                group.addTask {
                    let name = await run(urgency: .soon) { _ in
                        (try? URL(fileURLWithPath: root, isDirectory: true).resourceValues(forKeys: [.volumeLocalizedNameKey]))?
                            .volumeLocalizedName
                    }
                    volumeNameReads.withLock { _ = $0.remove(root) }
                    let changed = volumeNames.withLock { names in
                        guard names[root] != name else { return false }
                        names[root] = name
                        return true
                    }
                    if changed { VolumeNotices.shared.noteNamesChanged() }
                }
            }
        }
    }
}

/// ボリュームの知らせの購読(窓口に 1 つ。テストは知らせの中心を差し替えた自分のものを作る)。
///
/// NSWorkspace のマウント・取り外し・改名の知らせを**メインで**流し、そのたびに表示名を読み直す(`FileSystem.readVolumeNames`)。
/// 知らせを出すスレッドは文書に無いので、メインで受ける(2026-10-25 のハング・クラッシュの監査 A3-4 ―― 以前は購読ごとに揃えていた)。
nonisolated final class VolumeNotices: @unchecked Sendable {
    static let shared = VolumeNotices(center: NSWorkspace.shared.notificationCenter, readsNames: true)

    /// 流すのはメインの上だけ。
    private let subject = PassthroughSubject<VolumeChange, Never>()
    private var subscription: AnyCancellable?
    private let namesChangedPending = Mutex(false)

    init(center: NotificationCenter, readsNames: Bool) {
        let notices: [(Notification.Name, VolumeChange)] = [
            (NSWorkspace.didMountNotification, .mounted),
            (NSWorkspace.didUnmountNotification, .unmounted),
            (NSWorkspace.didRenameVolumeNotification, .renamed),
        ]
        subscription = Publishers.MergeMany(notices.map { name, change in center.publisher(for: name).map { _ in change } })
            .receive(on: DispatchQueue.main)
            .sink { [subject] change in
                if readsNames, change != .renamed { FileSystem.forgetStalledPlaces() }
                subject.send(change)
                if readsNames { Task { await FileSystem.readVolumeNames() } }
            }
    }

    /// `kinds` の知らせだけを流す(メインで届く)。
    func changes(_ kinds: Set<VolumeChange>) -> AnyPublisher<VolumeChange, Never> {
        subject.filter { kinds.contains($0) }.eraseToAnyPublisher()
    }

    /// 応答しなかった場所の読み取りが返ってきた(`FileSystem.each`)。また読めるようになったので、受け手には付いたのと同じに知らせる。
    func noteResponding() {
        DispatchQueue.main.async { [self] in subject.send(.mounted) }
    }

    /// 表示名が変わった。続けて読み終えた分をまとめて 1 回の `.renamed` にする(起動の直後はボリュームの数だけ読み終える)。
    func noteNamesChanged() {
        guard namesChangedPending.withLock({ pending in
            defer { pending = true }
            return !pending
        }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [self] in
            namesChangedPending.withLock { $0 = false }
            subject.send(.renamed)
        }
    }
}
