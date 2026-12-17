import Foundation
import os

/// 同定・追従の共通部品の窓口 C の答え: 記録した項目(本・フォルダ)が**いまどうなっているか**
/// (docs/plans/identity-complete-plan-2026-12-13.md の C-2)。
///
/// 以前は機能ごとに判定を持っていた(コレクションの `BookLocationResolver.resolve`・履歴の `probeForOpening` / `revalidate`・
/// 最後の本の `LastActiveBookStore.resolve` / `LastBookPresence`・`StoredBookLocator`・`BookURLResolver`・スマートライブラリの
/// `SmartBookOpenProbe`・同期フォルダ・自動リネームの対象フォルダ ……)。手がかり(ブックマーク・記録したパス・ボリューム)から
/// 場所を割り出す手順はここ 1 か所にし、各機能は答えを自分の扱い(淡色・掃除・尋ねる・開く)へ写すだけにする。
///
/// ■ 7 通り
/// 「無い」と言うのは OS が**その名前のものは無い**と答えたとき(`ENOENT` / `ENOTDIR`)と、ブックマークがそう答えたときだけ。
/// 許可が無い(`EPERM` / `EACCES`)・応答しない(それ以外の失敗)・場所を確定できない(ブックマークが使えない)は別の答えにして、
/// 「無い」に読み替えるかは機能が決める(今の扱いのまま。読めなかったことを「無い」にすると、消してはいけない行が消える)。
nonisolated enum ItemStatus: Sendable, Equatable {
    /// 在る。ブックマークがあればその先(アプリの外で動いていれば動いた先)、無ければ記録したパス。ゴミ箱の外。
    case present(URL)
    /// ゴミ箱の中まで追った(`isInTrash`)。ブックマークはゴミ箱の中へも付いていく。
    case inTrash(URL)
    /// 無い(OS がそう答えた。移動と削除は区別できない)。
    case absent
    /// 載っていたボリュームが繋がっていない。
    case volumeNotConnected
    /// 応答しない・読めない(`ETIMEDOUT`・`EIO` など)。
    case notResponding
    /// 許可が無くて見えない(サンドボックスはスコープの無いパスの stat を断ることがある)。
    case noPermission
    /// 場所を確定できない: ブックマークが使えない、または指す先が無い。記録したパスに何かあればそれ(`somethingAtRecordedPath`)
    /// ―― ブックマークが指していた項目かは分からない(同じパスに別のファイルが置かれたのかもしれない)。
    case undetermined(somethingAtRecordedPath: URL?)

    /// 在る場所(`present` のときだけ)。
    var presentURL: URL? {
        if case .present(let url) = self { return url }
        return nil
    }

    /// 1 件ぶんの材料。値だけ(メインで写し取ってから `FileSystem` へ渡す)。
    struct Material: Sendable, Equatable {
        /// 記録したパス(機能の鍵。本なら bookID)。持たない記録(最後の本の控え・古い履歴の行)では nil。
        var recordedPath: String?
        /// セキュリティスコープ付きブックマーク(空のデータは「使えない」)。nil なら記録したパスだけで見る。
        var bookmark: Data?
        /// 記録したボリュームの UUID(持たなければ、記録したパスの `/Volumes/<名前>` で見当をつける)。
        var volumeUUID: String?

        init(recordedPath: String?, bookmark: Data? = nil, volumeUUID: String? = nil) {
            self.recordedPath = recordedPath
            self.bookmark = bookmark
            self.volumeUUID = volumeUUID
        }
    }

    /// 何件かを続けて判定するときに 1 回だけ数えるもの(マウントの一覧と、ローカルのボリュームの UUID)。
    ///
    /// **UUID は要るときに 1 度だけ読む**(2026-12-13 のレビューの M4)。UUID を照合するのは記録が UUID を持つときだけ(コレクションの本)で、
    /// ほかの判定(本ごとの保存データの実在確認・書き出しの一覧・履歴・タグ……)は 1 件ごとに `current()` を作る。作るたびにローカルの全ボリュームの
    /// UUID を読んでいたころは、`main` に無かった問い合わせが件数 × ボリューム数ぶん増えていた。写した `Volumes` は読んだ値を共有する。
    struct Volumes: Sendable {
        let mounts: VolumeTable
        private let uuids: OSAllocatedUnfairLock<Set<String>?>

        /// 数え終えた UUID を渡す(テスト・数えた値を使い回す所)。
        init(mounts: VolumeTable, mountedVolumeUUIDs: Set<String>) {
            self.mounts = mounts
            uuids = OSAllocatedUnfairLock(initialState: mountedVolumeUUIDs)
        }

        /// 読んであるマウントの一覧から作る(UUID は `mountedVolumeUUIDs` を初めて読んだときに)。
        init(mounts: VolumeTable) {
            self.mounts = mounts
            uuids = OSAllocatedUnfairLock(initialState: nil)
        }

        /// マウントの一覧だけを読む(カーネルの控え。ファイルシステムへは問い合わせない)。UUID は `mountedVolumeUUIDs` を初めて読んだときに。
        static func current() -> Volumes {
            Volumes(mounts: FileSystem.volumes())
        }

        /// ローカルのボリュームの UUID を読む(**ブロッキングする**)。
        ///
        /// **応答しないネットワークボリュームで止まらないこと**(実測 2026-09-13)。以前は
        /// `FileManager.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey])` で全ボリュームの UUID を読んでいた。これは
        /// マウントごとに `getattrlist` を呼ぶので、落ちた SMB/WebDAV の共有が 1 つあると**そこで返ってこない**。マウントの一覧は
        /// `getmntinfo_r_np(MNT_NOWAIT)`(`VolumeTable`)で取り、UUID を読みにいくのは止まりえないボリューム(`VolumeTraits.mayStall` でないもの ―― `MNT_LOCAL`)だけ。読み方は窓口 B
        /// (`ItemFacts.volumeUUID`。記録が書く値と同じ読み方)。2026-12-13 に `BookLocationResolver.mountedVolumeUUIDs` から移した。
        static func readLocalVolumeUUIDs(in mounts: VolumeTable) -> Set<String> {
            Set(mounts.all.filter { !$0.traits.mayStall }.compactMap { ItemFacts.volumeUUID(of: $0.root) })
        }

        /// ローカルのボリュームの UUID。**初めて読むときはブロッキングする**(ボリュームごとの問い合わせ)ので、`FileSystem` の上で。
        var mountedVolumeUUIDs: Set<String> {
            if let known = uuids.withLock({ $0 }) { return known }
            // 読むのは鍵の外で(ボリュームへの問い合わせの間、ほかの糸を鍵で待たせない)。同時に読んだら先に書いたほうを使う。
            let read = Self.readLocalVolumeUUIDs(in: mounts)
            return uuids.withLock { state in
                if let state { return state }
                state = read
                return read
            }
        }
    }

    /// ファイルへの問い合わせの口(テストの口)。パスとリンクをたどるかを受け、在れば 0、無ければ `errno` を返す。アプリは `live`
    /// (`stat` / `lstat`)だけを使う。テストは「許可が無い」(`EPERM`)・「応答しない」(`EIO`・`ETIMEDOUT`)を、ネットワークの共有や
    /// 許可の外の場所を用意せずに作るために差し替える(CI で答えの 7 通りをすべて通すため)。
    struct FileProbe: Sendable {
        let errnoAt: @Sendable (_ path: String, _ followsLink: Bool) -> Int32
        /// 在るものがフォルダか(`judgeFolder` だけが使う。`followsLink` が false ならリンクそのものを見る ―― フォルダへのリンクはフォルダでない)。
        let isDirectoryAt: @Sendable (_ path: String, _ followsLink: Bool) -> Bool

        init(errnoAt: @escaping @Sendable (_ path: String, _ followsLink: Bool) -> Int32,
             isDirectoryAt: @escaping @Sendable (_ path: String, _ followsLink: Bool) -> Bool = FileProbe.liveIsDirectory) {
            self.errnoAt = errnoAt
            self.isDirectoryAt = isDirectoryAt
        }

        static let live = FileProbe { path, followsLink in
            var info = stat()
            let result = followsLink ? stat(path, &info) : lstat(path, &info)
            return result == 0 ? 0 : errno
        }

        static let liveIsDirectory: @Sendable (String, Bool) -> Bool = { path, followsLink in
            var info = stat()
            let result = followsLink ? stat(path, &info) : lstat(path, &info)
            return result == 0 && info.st_mode & S_IFMT == S_IFDIR
        }
    }

    /// 判定の本体。**ブロッキングする**(ブックマークの解決とファイルへの問い合わせ)ので `FileSystem` の上で呼ぶ。
    ///
    /// 順番:
    /// 1. ブックマークがあれば解く(`purpose` どおり。裏の確かめはボリュームへ繋ぎに行かない ―― `BookmarkResolution`)。
    ///    解けてゴミ箱の中なら `inTrash`。解けた先がスコープの中で見えれば `present`。見えなければ(無い・許可が無い)2 へ、
    ///    応答しなければ `notResponding`。解けずにブックマーク自体が「そのファイルは無い」と答えたら 2 へ(この 2 つは「ブックマークが
    ///    無いと言った」と覚えておき、3 で記録したパスが許可の外で見えなくても `absent` にする。解けた先が許可の外で見えなかったときは、
    ///    3 で記録したパスに無くても `absent` にせず `noPermission`)。それ以外の失敗
    ///    (使えないブックマーク)は、ボリュームが繋がっていて記録したパスが応答しないときだけ `notResponding`、ほかは `undetermined`。
    /// 2. 記録したボリュームが繋がっていなければ `volumeNotConnected`(マウントの一覧だけで見て、パスには触らない)。
    /// 3. 記録したパスを stat する。在れば(ブックマークがあったなら `undetermined`、無ければ `present`)。無ければ `absent`、
    ///    許可が無ければ `noPermission`、それ以外は `notResponding`。ゴミ箱の中のパスなら `inTrash`。
    static func judge(
        _ material: Material, volumes: Volumes, purpose: BookmarkResolution.Purpose = .background, files: FileProbe = .live
    ) -> ItemStatus {
        /// ブックマークが「その項目はもう無い」と言った(解いた先がスコープの中で無い、またはブックマーク自体がそう答えた)。
        var bookmarkSaysGone = false
        /// ブックマークは場所を指したが、そこが許可の外で見えなかった(その場所に在るかもしれない)。
        var bookmarkPointsSomewhereUnseen = false
        if let bookmark = material.bookmark {
            switch resolve(bookmark, purpose: purpose) {
            case .located(let url):
                if isInTrash(url) { return .inTrash(url) }
                switch statWithinScope(url, files: files) {
                case .exists: return .present(url)
                case .notResponding: return .notResponding
                case .absent: bookmarkSaysGone = true
                case .noPermission: bookmarkPointsSomewhereUnseen = true
                }
            case .saysNoSuchFile:
                bookmarkSaysGone = true
            case .unusable:
                guard let recordedPath = material.recordedPath else { return .undetermined(somethingAtRecordedPath: nil) }
                // 記録したパスに触るのはボリュームが繋がっているときだけ(2026-12-13 のレビューの M5。繋がっていないディスクイメージは
                // 触ると付き直り、落ちた共有は返ってこない ―― `isVolumeConnected` のコメント。`main` の `BookLocationResolver` は使えない
                // ブックマークで記録したパスに触らなかった)。
                guard isVolumeConnected(recordedPath: recordedPath, volumeUUID: material.volumeUUID, volumes: volumes) else {
                    return .undetermined(somethingAtRecordedPath: nil)
                }
                switch presence(atPath: recordedPath, files: files) {
                case .exists: return .undetermined(somethingAtRecordedPath: URL(fileURLWithPath: recordedPath))  // qoo-allow: COD-35 FileSystem の上でだけ呼ぶ。前身(StoredBookLocator など)と同じ URL の形(在るフォルダは末尾に /)を返すため
                case .notResponding: return .notResponding
                case .absent, .noPermission: return .undetermined(somethingAtRecordedPath: nil)
                }
            }
        }
        guard let recordedPath = material.recordedPath else { return .undetermined(somethingAtRecordedPath: nil) }
        if !isVolumeConnected(recordedPath: recordedPath, volumeUUID: material.volumeUUID, volumes: volumes) {
            return .volumeNotConnected
        }
        switch presence(atPath: recordedPath, files: files) {
        case .exists:
            let url = URL(fileURLWithPath: recordedPath)  // qoo-allow: COD-35 FileSystem の上でだけ呼ぶ。前身と同じ URL の形を返すため
            if material.bookmark != nil { return .undetermined(somethingAtRecordedPath: url) }
            return isInTrash(url) ? .inTrash(url) : .present(url)
        // ブックマークが指した先を許可の外で見られなかったのなら、記録したパスに無くても「無い」とは言えない(動いた先に在るのかも
        // しれない)。2026-12-13 の見直し: 以前は「無い」と答え、同期フォルダが動いた先を見られないだけで削除の候補になった(L2)。
        case .absent: return bookmarkPointsSomewhereUnseen ? .noPermission : .absent
        // 記録したパスは許可が無くて見えないが、ブックマークが無いと言った(スコープの中で見て無かった)なら無い。
        case .noPermission: return bookmarkSaysGone ? .absent : .noPermission
        case .notResponding: return .notResponding
        }
    }

    /// パスだけの判定(ブックマークを持たない控え。最後に開いた本の URL・スマートライブラリの本・自動リネームの対象フォルダ)。
    /// `followsLink` が false なら lstat(リンクそのものを見る)。`scoped` は、ブックマークから解いた URL のスコープを開いて見るとき。
    static func judgePath(
        _ url: URL, mounts: VolumeTable, followsLink: Bool = true, scoped: Bool = false, files: FileProbe = .live
    ) -> ItemStatus {
        if mounts.isOnDisconnectedVolume(url) { return .volumeNotConnected }
        let accessed = scoped && url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        switch presence(atPath: url.path, followsLink: followsLink, files: files) {
        case .exists: return .present(url)
        case .absent: return .absent
        case .noPermission: return .noPermission
        case .notResponding: return .notResponding
        }
    }

    /// フォルダの判定(同期フォルダ・自動リネームの対象フォルダ・自動登録フォルダの欄。2026-12-17 ―― 以前は 3 つが別々に順番と
    /// 確かめ方を持っていた: `CollectionStore.syncFolderStatus`・`AutoRenameTargetProbe.availability`・`FolderExistenceProbe`)。
    /// **ブロッキングする**ので FileSystem の上で。答えを自分の扱いへ写すのは機能(同期は「そのパスに在る」「無い」だけを使い、
    /// 自動リネームはよく使う項目・ネットワーク・読み書きの許可を自分の決まりとして足す)。
    ///
    /// 順番に意味がある ―― 消えていないのに消えたと判定しないよう、ボリュームの接続を同定まで確かめてから、はじめてフォルダの有無を見る:
    /// 1. 載っているボリュームが繋がっていない、または記録したボリューム(`VolumeTable.volumeIdentifier` の値)がその位置に無い → `volumeNotConnected`
    /// 2. 許可が無い → `noPermission`
    /// 3. そのパスにフォルダが在る → `present`(そのパス)
    /// 4. 無い・フォルダでない: ブックマークがあれば `judge` の答え(動いた先の `present`・`inTrash`・`absent` ほか)、無ければ
    ///    `absent`(フォルダでないものが在るときも)・`noPermission`・`notResponding`
    /// - Parameter followsLink: false ならリンクそのものを見る(フォルダへのリンクはフォルダでない ―― 自動リネーム)。
    static func judgeFolder(
        atPath path: String, recordedVolume: String?, hasAccess: Bool, bookmark: Data?, followsLink: Bool,
        volumes: Volumes, files: FileProbe = .live
    ) -> ItemStatus {
        let url = URL(filePath: path, directoryHint: .isDirectory)
        if volumes.mounts.isOnDisconnectedVolume(url) { return .volumeNotConnected }
        if let recordedVolume, volumes.mounts.volumeIdentifier(of: url) != recordedVolume { return .volumeNotConnected }
        guard hasAccess else { return .noPermission }
        let found = presence(atPath: path, followsLink: followsLink, files: files)
        if found == .exists, files.isDirectoryAt(path, followsLink) { return .present(url) }
        if let bookmark { return judge(.init(recordedPath: path, bookmark: bookmark), volumes: volumes, files: files) }
        switch found {
        case .exists, .absent: return .absent
        case .noPermission: return .noPermission
        case .notResponding: return .notResponding
        }
    }

    // MARK: - 中の手順

    private enum Resolution {
        case located(URL)
        case saysNoSuchFile
        case unusable
    }

    private enum Presence {
        case exists, absent, noPermission, notResponding
    }

    private static func resolve(_ bookmark: Data, purpose: BookmarkResolution.Purpose) -> Resolution {
        do {
            // isStale は見るが失敗扱いにはしない ―― 同一ボリューム内のリネーム・移動でも立つ(ゴミ箱へ移した本は stale=true で解ける)。
            return .located(try BookmarkResolution.resolveOrThrow(bookmark, purpose: purpose))
        } catch let error as NSError {
            return saysNoSuchFile(bookmark, scopedError: error) ? .saysNoSuchFile : .unusable
        }
    }

    private static func statWithinScope(_ url: URL, files: FileProbe) -> Presence {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return presence(atPath: url.path, files: files)
    }

    private static func presence(atPath path: String, followsLink: Bool = true, files: FileProbe) -> Presence {
        let code = files.errnoAt(path, followsLink)
        if code == 0 { return .exists }
        switch code {
        case ENOENT, ENOTDIR: return .absent
        case EPERM, EACCES: return .noPermission
        default: return .notResponding
        }
    }

    /// その項目があったボリュームが、いま付いているか。**ブックマークの解決結果からは判断しない**(未接続のボリュームを指すパスに
    /// 触ると、ディスクイメージでは自動で再マウントされる ―― 実測 2026-09-10)。記録した UUID をいまのボリュームの一覧と照合し、
    /// UUID が無ければ記録したパスの `/Volumes/<名前>` がマウントされているかを見る(マウントの一覧だけ。パスには触らない ――
    /// 落ちたネットワークボリュームのマウント先に触ると返ってこない)。
    ///
    /// UUID で照らせるのはローカルのボリュームだけ(`Volumes.mountedVolumeUUIDs` は応答しない共有で止まらないようローカルしか読まない)。
    /// 記録したパスがいまネットワークのボリュームの上なら、記録の UUID ではなくマウントの一覧で見る(2026-12-13 の見直し: 以前は UUID を持つ
    /// 共有の本を、繋がっていても「繋がっていない」と答えていた ―― 記録の UUID は `ItemFacts.volumeUUID` が共有でも読めれば書く)。
    private static func isVolumeConnected(recordedPath: String, volumeUUID: String?, volumes: Volumes) -> Bool {
        let url = URL(filePath: recordedPath)
        // ネットワークかは記録したパスの文字列のまま見る(2026-12-13 に、URL の標準化 ―― `/private` で始まるパスでは実在を見に行った ――
        // を避けてこの形にした。今の `traits(of:)` も綴りは文字列だけだが、記録の綴りをそのまま渡す形は残す)。
        // 共有が外れていれば、その下はネットワークのマウントに当たらないので UUID の照合へ進み「繋がっていない」になる(以前と同じ)。
        guard let volumeUUID, !volumes.mounts.traits(ofPath: recordedPath).mayStall else { return !volumes.mounts.isOnDisconnectedVolume(url) }
        return volumes.mountedVolumeUUIDs.contains(volumeUUID)
    }

    // MARK: - ゴミ箱(窓口 C の決まり。2026-12-13 に BookLocationResolver から移した)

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

    /// `.withSecurityScope` 付きの解決が失敗した理由が「そのファイルはもう無い」かどうか。
    ///
    /// ■ なぜ解き直すのか(実測 2026-09-10。アプリ本体の中=サンドボックス下で測った)
    /// エラーコードは**ブックマークの種類ではなく解決時のオプションで決まる**。
    ///
    /// ```
    ///                         .withSecurityScope      オプション無し
    /// 実体を消したブックマーク   259 (フォーマット違い)   4 (ファイルが存在しません)
    /// 壊れたデータ              259                    259
    /// 生きているファイル         成功                    成功
    /// ```
    ///
    /// つまり`.withSecurityScope`を付けた解決は、**実体が消えただけでも「壊れたデータ」と同じ259で失敗する**ので、それだけでは
    /// 区別できない。オプション無しで解き直すと 4 と 259 に分かれる。権限は付かないが、ここで欲しいのは失敗の理由だけなので構わない。
    /// 解き直して**成功した**場合は「データは生きている(場所は分かる)が、スコープ付きでは開けなかった」状態。実体の有無は言えないので、
    /// 消せない側(false)に倒す。繋がっていないボリュームでは、実体が無いときと同じ `NSFileNoSuchFileError`(4)になる(実測 2026-09-24)
    /// ―― 判定の 2 でボリュームを別に確かめるので「無い」にはならない。
    private static func saysNoSuchFile(_ bookmark: Data, scopedError: NSError) -> Bool {
        guard scopedError.domain == NSCocoaErrorDomain else { return false }
        if scopedError.code == NSFileNoSuchFileError { return true }
        guard scopedError.code == NSFileReadCorruptFileError else { return false }
        do {
            var isStale = false
            // ここも繋ぎに行かない(BookmarkResolution のコメント)。
            _ = try URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,  // qoo-allow: COD-111 失敗の理由だけを知るためにオプション無しで解き直す(権限は使わない。下のコメント)
                bookmarkDataIsStale: &isStale
            )
            return false
        } catch let error as NSError {
            return error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
        }
    }
}
