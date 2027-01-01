import Foundation
import os

/// 同定・追従の共通部品の窓口 C の答え: 記録した項目(本・フォルダ)が**いまどうなっているか**
/// (.claude/plans/identity-complete-plan-2026-12-13.md の C-2)。
///
/// 以前は機能ごとに判定を持っていた(コレクションの `BookLocationResolver.resolve`・履歴の `probeForOpening` / `revalidate`・
/// 最後の本の `LastActiveBookStore.resolve` / `LastBookPresence`・`StoredBookLocator`・書き出しの一覧・スマートライブラリの
/// 開く前の確かめ・同期フォルダ・自動リネームの対象フォルダ ……)。手がかり(ブックマーク・記録したパス・ボリューム)から
/// 場所を割り出す手順はここ 1 か所にし、各機能は答えを自分の扱い(淡色・掃除・尋ねる・開く)へ写すだけにする。
///
/// ■ 8 通り(2026-12-21 に、ファイルを指さない鍵の答え `opensFromItsApp` を足した)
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
    /// ファイルでない項目(記録の鍵がパスでない ―― StackNest から渡された本の `stacknest:<同一性>`)。ファイルに触れずに答える。
    /// 置き場所が無いので、渡したアプリから開いてもらう(2026-12-21)。利用者が開く操作では、そのアプリへ渡し直しを頼む
    /// (`StoredBookLocator.check` の `asksItsApp`。2026-12-30)。頼んでも開けなかったら、その理由の文を添える。
    case opensFromItsApp(reason: String?)

    // 答えの読み方は 2 つ(2026-12-19。以前は 15 か所が、ゴミ箱の中・場所を確定できない本をそれぞれに写していた)。どちらでもない扱い
    // (保存データを動かす・消す、理由を言い分ける)だけが 8 通りを自分で写す。

    /// **利用者が使う**項目の場所(開く・一覧・書き出す・表紙・情報の表示・履歴の掃除)。ゴミ箱の中は使えない ―― 利用者にとって、ゴミ箱に
    /// 入れた = 削除した(要求 Q43)。ブックマークが使えなくても、記録したパスに在れば(ゴミ箱の外なら)それ。
    var usableURL: URL? {
        switch self {
        case .present(let url): url
        case .undetermined(let url?): Self.isInTrash(url) ? nil : url
        case .undetermined(nil), .inTrash, .absent, .volumeNotConnected, .notResponding, .noPermission, .opensFromItsApp: nil
        }
    }

    /// 記録したパスを持たず、ブックマークだけで指すもの(前回の本・覚えたフォルダ・外部の表紙・タグの相手)の使える場所。**ブロッキングする**。
    /// 裏の解決なので、繋がっていない共有へは繋ぎに行かない。
    static func usableURL(ofBookmark data: Data, access: borrowing FileAccess) -> URL? {
        judge(.init(recordedPath: nil, bookmark: data), volumes: .current(), access: access).usableURL
    }

    /// **保存データのために同じ本を見分ける**所(識別子を求める・保存データの書き出しと読み込み)の場所。ゴミ箱の中も追う
    /// (ゴミ箱から戻したときに辿れるように。保存データの JSON はバックアップ)。利用者に見せる・開く所には使わない。
    var trackedURL: URL? {
        switch self {
        case .present(let url), .inTrash(let url), .undetermined(let url?): url
        case .undetermined(nil), .absent, .volumeNotConnected, .notResponding, .noPermission, .opensFromItsApp: nil
        }
    }

    /// 利用者にとって、もうここには無いと言えるか(無い・ゴミ箱の中・ボリュームが繋がっていない)。使えない残り(許可が無い・応答しない・場所を
    /// 確定できない)は「分からない」で、「見つかりません」と書かない(2026-12-27。以前は同じ分け方を 2 か所に書き、コレクションの情報は
    /// 分からない本も「見つかりません」と出した)。
    var isGone: Bool {
        switch self {
        case .inTrash, .absent, .volumeNotConnected: true
        case .present, .undetermined, .notResponding, .noPermission, .opensFromItsApp: false
        }
    }

    /// 1 件ぶんの材料。値だけ(メインで写し取ってから `FileSystem` へ渡す)。
    struct Material: Sendable, Equatable {
        /// 記録したパス(機能の鍵。本なら bookID)。持たない記録(最後の本の控え・古い履歴の行)では nil。
        var recordedPath: String?
        /// セキュリティスコープ付きブックマーク(空のデータは「使えない」)。nil なら記録したパスだけで見る。
        var bookmark: Data?
        /// 記録したボリュームの UUID(持たなければ、記録したパスの `/Volumes/<名前>` で見当をつける)。
        var volumeUUID: String?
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
        static func readLocalVolumeUUIDs(in mounts: VolumeTable, access: borrowing FileAccess) -> Set<String> {
            Set(mounts.all.filter { !$0.traits.mayStall }.compactMap { ItemFacts.volumeUUID(of: $0.root, access: access) })
        }

        /// ローカルのボリュームの UUID。**初めて読むときはブロッキングする**(ボリュームごとの問い合わせ)ので、`FileSystem` の上で。
        func mountedVolumeUUIDs(access: borrowing FileAccess) -> Set<String> {
            if let known = uuids.withLock({ $0 }) { return known }
            // 読むのは鍵の外で(ボリュームへの問い合わせの間、ほかの糸を鍵で待たせない)。同時に読んだら先に書いたほうを使う。
            let read = Self.readLocalVolumeUUIDs(in: mounts, access: access)
            return uuids.withLock { state in
                if let state { return state }
                state = read
                return read
            }
        }
    }

    /// ファイルへの問い合わせの差し替え(テストの口)。パスとリンクをたどるかを受け、在れば 0、無ければ `errno` を返す。アプリは渡さず
    /// (nil)、ファイルシステムの窓口の `info` で見る。テストは「許可が無い」(`EPERM`)・「応答しない」(`EIO`・`ETIMEDOUT`)を、ネットワークの
    /// 共有や許可の外の場所を用意せずに作るために差し替える(CI で答えの 7 通りをすべて通すため)。
    struct FileProbe: Sendable {
        let errnoAt: @Sendable (_ path: String, _ followsLink: Bool) -> Int32
        /// 在るものがフォルダか(`judgeFolder` だけが使う。`followsLink` が false ならリンクそのものを見る ―― フォルダへのリンクはフォルダでない)。
        /// nil なら窓口の `info` で見る。
        var isDirectoryAt: (@Sendable (_ path: String, _ followsLink: Bool) -> Bool)?
    }

    /// 判定の本体。**ブロッキングする**(ブックマークの解決とファイルへの問い合わせ)ので `FileSystem` の上で呼ぶ。
    ///
    /// 順番:
    /// 1. ブックマークがあれば解く(`purpose` どおり。裏の確かめはボリュームへ繋ぎに行かない ―― 窓口の `resolveBookmark`)。
    ///    解けてゴミ箱の中なら `inTrash`。解けた先がスコープの中で見えれば `present`。無ければ 1 度だけ解き直す(解いてから見るまでの間に
    ///    同じボリュームの中で動いた項目を「無い」としない。2026-12-27)。それでも見えなければ(無い・許可が無い)2 へ、
    ///    応答しなければ `notResponding`。解けずにブックマーク自体が「そのファイルは無い」と答えたら 2 へ(この 2 つは「ブックマークが
    ///    無いと言った」と覚えておき、3 で記録したパスが許可の外で見えなくても `absent` にする。解けた先が許可の外で見えなかったときは、
    ///    3 で記録したパスに無くても `absent` にせず `noPermission`)。それ以外の失敗
    ///    (使えないブックマーク)は、記録したパスのボリューム名が今のマウントに無ければ `volumeNotConnected`、ボリュームが繋がっていて記録した
    ///    パスが応答しないときだけ `notResponding`、ほかは `undetermined`。
    /// 2. 記録したボリュームが繋がっていなければ `volumeNotConnected`(マウントの一覧だけで見て、パスには触らない)。
    /// 3. 記録したパスを stat する。在れば(ブックマークがあったなら `undetermined`、無ければ `present`)。無ければ `absent`、
    ///    許可が無ければ `noPermission`、それ以外は `notResponding`。ゴミ箱の中のパスなら `inTrash`。
    static func judge(
        _ material: Material, volumes: Volumes, purpose: BookmarkPurpose = .background, files: FileProbe? = nil,
        access: borrowing FileAccess
    ) -> ItemStatus {
        // 記録の鍵がパスでない項目はファイルに触れない(作業フォルダの下の偽のパスを見ない)。
        if let recordedPath = material.recordedPath, !PlaceKey.pointsToFile(recordedPath) { return .opensFromItsApp(reason: nil) }
        /// ブックマークが「その項目はもう無い」と言った(解いた先がスコープの中で無い、またはブックマーク自体がそう答えた)。
        var bookmarkSaysGone = false
        /// ブックマークは場所を指したが、そこが許可の外で見えなかった(その場所に在るかもしれない)。
        var bookmarkPointsSomewhereUnseen = false
        if let bookmark = material.bookmark {
            following: for isLastTry in [false, true] {
                let resolve: Resolution
                do {
                    // isStale は見るが失敗扱いにはしない ―― 同一ボリューム内のリネーム・移動でも立つ(ゴミ箱へ移した本は stale=true で解ける)。
                    resolve = .located(try access.resolveBookmark(bookmark, purpose: purpose).url)
                } catch {
                    // 「無い」と言えるのは、窓口がオプション無しで解き直して確かめたときだけ(`FileAccess.resolveBookmark` の失敗の写し方)。
                    resolve = error == .noSuchFile ? .saysNoSuchFile : .unusable
                }
                switch resolve {
                case .located(let url):
                    if isInTrash(url) { return .inTrash(url) }
                    let statWithinScope: Presence
                    do {
                        let scope = FileSystem.beginAccess(url)
                        defer { scope.end() }
                        statWithinScope = presence(atPath: url.path, files: files, access: access)
                    }
                    switch statWithinScope {
                    case .exists: return .present(url)
                    case .notResponding: return .notResponding
                    case .absent where !isLastTry: continue following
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
                    //
                    // ボリュームの名前ごと今のマウントに無ければ、外してある。名前は在って UUID だけが違うのは、別の Mac から移した記録の
                    // こともあるので、外してあるとは言わない(2027-01-01。以前はどちらも `undetermined` で、履歴だけが言い直していた)。
                    if volumes.mounts.isOnDisconnectedVolume(URL(filePath: recordedPath)) { return .volumeNotConnected }
                    guard isVolumeConnected(recordedPath: recordedPath, volumeUUID: material.volumeUUID, volumes: volumes, access: access) else {
                        return .undetermined(somethingAtRecordedPath: nil)
                    }
                    switch presence(atPath: recordedPath, files: files, access: access) {
                    case .exists: return .undetermined(somethingAtRecordedPath: access.fileURL(path: recordedPath))  // 前身(StoredBookLocator など)と同じ URL の形(在るフォルダは末尾に /)
                    case .notResponding: return .notResponding
                    case .absent, .noPermission: return .undetermined(somethingAtRecordedPath: nil)
                    }
                }
                break
            }
        }
        guard let recordedPath = material.recordedPath else { return .undetermined(somethingAtRecordedPath: nil) }
        // ブックマークが何も言わないのにボリュームの名前が今のマウントに無ければ、UUID が繋がっていても(名前を変えたボリューム)「無い」とは
        // 言えない ―― 記録したパスは見ようが無い(2027-01-01。以前は保存データの削除だけが自分で見分けていた)。
        if !isVolumeConnected(recordedPath: recordedPath, volumeUUID: material.volumeUUID, volumes: volumes, access: access)
            || (!bookmarkSaysGone && !bookmarkPointsSomewhereUnseen && volumes.mounts.isOnDisconnectedVolume(URL(filePath: recordedPath))) {
            return .volumeNotConnected
        }
        switch presence(atPath: recordedPath, files: files, access: access) {
        case .exists:
            let url = access.fileURL(path: recordedPath)  // 前身と同じ URL の形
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
    /// ゴミ箱の中のパスに在れば、`judge` と同じく `inTrash`。
    static func judgePath(
        _ url: URL, mounts: VolumeTable, followsLink: Bool = true, scoped: Bool = false, files: FileProbe? = nil,
        access: borrowing FileAccess
    ) -> ItemStatus {
        if mounts.isOnDisconnectedVolume(url) { return .volumeNotConnected }
        let scope = scoped ? FileSystem.beginAccess(url) : nil
        defer { scope?.end() }
        switch presence(atPath: url.path, followsLink: followsLink, files: files, access: access) {
        case .exists: return isInTrash(url) ? .inTrash(url) : .present(url)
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
        volumes: Volumes, files: FileProbe? = nil, access: borrowing FileAccess
    ) -> ItemStatus {
        let url = URL(filePath: path, directoryHint: .isDirectory)
        if volumes.mounts.isOnDisconnectedVolume(url) { return .volumeNotConnected }
        if let recordedVolume, volumes.mounts.volumeIdentifier(of: url, access: access) != recordedVolume { return .volumeNotConnected }
        guard hasAccess else { return .noPermission }
        let found = presence(atPath: path, followsLink: followsLink, files: files, access: access)
        if found == .exists {
            let isDirectory: Bool
            if let isDirectoryAt = files?.isDirectoryAt {
                isDirectory = isDirectoryAt(path, followsLink)
            } else {
                isDirectory = access.kind(of: URL(filePath: path), followingLinks: followsLink) == .folder
            }
            if isDirectory { return .present(url) }
        }
        if let bookmark { return judge(.init(recordedPath: path, bookmark: bookmark), volumes: volumes, files: files, access: access) }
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

    private static func presence(
        atPath path: String, followsLink: Bool = true, files: FileProbe?, access: borrowing FileAccess
    ) -> Presence {
        let problem: ItemProblem?
        if let files {
            let code = files.errnoAt(path, followsLink)
            problem = code == 0 ? nil : ItemProblem(errno: code)
        } else if case .failure(let failure) = access.info(URL(filePath: path), followingLinks: followsLink) {
            problem = failure
        } else {
            problem = nil
        }
        switch problem {
        case nil: return .exists
        case .notFound: return .absent  // ENOENT・ENOTDIR
        case .notPermitted: return .noPermission  // EPERM・EACCES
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
    private static func isVolumeConnected(
        recordedPath: String, volumeUUID: String?, volumes: Volumes, access: borrowing FileAccess
    ) -> Bool {
        let url = URL(filePath: recordedPath)
        // ネットワークかは記録したパスの文字列のまま見る(2026-12-13 に、URL の標準化 ―― `/private` で始まるパスでは実在を見に行った ――
        // を避けてこの形にした。今の `traits(of:)` も綴りは文字列だけだが、記録の綴りをそのまま渡す形は残す)。
        // 共有が外れていれば、その下はネットワークのマウントに当たらないので UUID の照合へ進み「繋がっていない」になる(以前と同じ)。
        guard let volumeUUID, !volumes.mounts.traits(ofPath: recordedPath).mayStall else { return !volumes.mounts.isOnDisconnectedVolume(url) }
        return volumes.mountedVolumeUUIDs(access: access).contains(volumeUUID)
    }

    // MARK: - 記録したボリューム

    /// 外付けのボリュームの上のパス(`/Volumes/<名前>/…`)が、いま記録したボリュームの上か。`/Volumes/<名前>` の名前は別のディスクでも
    /// 同じになりうるので、根に今あるボリュームの同定(`VolumeTable.volumeIdentifier`)が記録の UUID のどれかと同じときだけ true。
    /// 外付けのボリュームの根の下でないパスは照らさず true。**ブロッキングする**ので `FileSystem` の上で。
    /// 2026-12-18 に `NonBookFolderSweeper.sweep` から移した(計画 fs-commonization の段 6 の照合。依頼者「A」)。
    /// - Parameter seen: 根ごとに読んだ同定(何件かを続けて照らすときに使い回す)。
    static func isOnRecordedVolume(
        _ path: String, recordedVolumeUUIDs: Set<String>, mounts: VolumeTable, seen: inout [String: String?],
        access: borrowing FileAccess
    ) -> Bool {
        guard let root = PlaceKey.volumeRoot(of: path) else { return true }
        if seen[root] == nil {
            seen[root] = .some(mounts.volumeIdentifier(of: URL(fileURLWithPath: root, isDirectory: true), access: access))
        }
        guard let current = seen[root] ?? nil else { return false }
        return recordedVolumeUUIDs.contains(current)
    }

    // MARK: - ゴミ箱(窓口 C の決まり。2026-12-13 に BookLocationResolver から移した)

    /// ゴミ箱の中のパスか。ホームの `~/.Trash` と、ボリュームごとの `/.Trashes/<uid>/`。**パスの綴りだけで見る**
    /// (`FileManager.getRelationship(_:of: .trashDirectory, …)` は付けたばかりのボリュームで問い合わせに失敗する ―― 実測)。
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
}
