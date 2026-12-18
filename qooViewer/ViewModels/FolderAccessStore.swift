import AppKit
import Foundation
import Combine

/// サンドボックス環境で、ユーザーが明示的に許可したフォルダ(ルートフォルダ・ホームフォルダ・
/// 外部ボリュームなど任意の場所)への継続的なアクセス権を管理する。
///
/// サンドボックスは既定では「パネルやドラッグ&ドロップで直接選んだファイル/フォルダ」にしか
/// アクセスできない。ファイル単体(zip/cbz等)を開いただけでは、同じフォルダ内の他のファイルを
/// 一覧できず、「同じフォルダのファイルを開く」機能などが空になってしまう。
/// このストアで一度フォルダを許可しておけば、その配下(何階層下のサブフォルダでも)は
/// 起動のたびに自動的にアクセス可能になる(セキュリティスコープ付きブックマークとして
/// UserDefaultsに永続化し、そのフォルダへの`startAccessingSecurityScopedResource()`を
/// アプリが起動している間ずっと維持し続けるため。これはmacOSサンドボックスの仕組み上、
/// 選んだフォルダの配下すべてに及ぶ)。
///
/// 環境設定の「アクセス権」タブから、許可済みフォルダの一覧表示・追加・削除ができる。
@MainActor
final class FolderAccessStore: ObservableObject {
    nonisolated struct Entry: Identifiable, Hashable, Sendable {
        let url: URL
        var id: String { url.path }

        /// 一覧に表示する名前。単純にパスの最後の部分を使うと、ボリュームのルートフォルダ
        /// (例:「Macintosh HD」を許可した場合の内部パスは"/")では"/"とだけ表示されてしまい、
        /// どこを指しているか分かりづらい。Finderが表示するのと同じ名前
        /// (`.localizedNameKey`)を優先的に使うことで、ルートフォルダなら「Macintosh HD」、
        /// 通常のフォルダならそのフォルダ名が表示されるようにする。
        ///
        /// **作るときに 1 度だけ求める**(2026-10-04 の監査 ST-16)。以前は環境設定の一覧を描くたびに `resourceValues` を
        /// 引いていて、応答しない共有の許可があるとメインが止まりえた。ネットワークボリュームの上では問い合わせずにパスの
        /// 最後の部分を使う(共有のルートはマウントポイントの名前 = 共有の名前で足りる)。
        let displayName: String

        init(url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess) {
            self.url = url
            displayName = Self.displayName(of: url, mounts: mounts, access: access)
        }

        static func displayName(of url: URL, mounts: VolumeTable, access: borrowing FileAccess) -> String {
            if !mounts.traits(of: url).mayStall, !mounts.isOnDisconnectedVolume(url),
               let localizedName = (try? access.info(url, followingLinks: false, [.localizedName]).get())?.localizedName,
               !localizedName.isEmpty {
                return localizedName
            }
            return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        }

        static func == (a: Entry, b: Entry) -> Bool { a.url == b.url }
        func hash(into hasher: inout Hasher) { hasher.combine(url) }
    }

    /// 開いている(解決できてアクセスを始めた)フォルダ。`isPathCovered` はこれだけを見る(解決の済む前は「許可なし」 ――
    /// `reloadInBackground` の ■)。
    @Published private(set) var entries: [Entry] = [] {
        didSet {
            guard entries != oldValue else { return }
            entryKeys = nil
            rebuildGrants()
            accessChanged.send()
        }
    }

    /// 保存してある許可 1 件(環境設定「フォルダのアクセス権」の一覧の 1 行。2026-10-04 の監査 ST-3)。
    ///
    /// 以前の一覧は `entries`(解決できて開いたフォルダ)だけを並べたので、外したボリューム・解決中・解決できなかった許可は見えず、
    /// 取り消せなかった(それだけなら「まだどのフォルダにもアクセスを許可していません」と出た)。いまは保存したブックマークから
    /// 作り、状態を添えて、どれでも取り消せる。**ファイルには触らない**(記録したパスはブックマークのデータから読むだけ)。
    nonisolated struct Grant: Identifiable, Hashable, Sendable {
        enum Status: Hashable {
            /// 解決できて、アクセスを開いている。
            case active
            /// 記録したパスのボリュームが繋がっていない(繋げば効く)。
            case notConnected
            /// ネットワークボリュームの上で、裏で解決している最中。
            case resolving
            /// 解決できなかった(消えた・ブックマークが壊れた)。
            case unresolvable
        }

        let bookmarkData: Data
        /// ブックマークに記録したパス(読めなければ nil)。
        let recordedPath: String?
        let status: Status
        /// 開いているフォルダ(`active` のとき)。
        let entry: Entry?
        var id: Data { bookmarkData }

        /// 一覧に出す名前とパス。開いていれば今の場所、そうでなければ記録したパス。
        var displayName: String {
            if let entry { return entry.displayName }
            guard let recordedPath else { return "" }
            let name = (recordedPath as NSString).lastPathComponent
            return name.isEmpty ? recordedPath : name
        }

        var path: String { entry?.url.path ?? recordedPath ?? "" }
    }

    /// 保存してある許可のすべて(`Grant`)。`entries` と保存したブックマーク・裏の解決が変わるたびに作り直す。
    @Published private(set) var grants: [Grant] = []

    /// 開いているフォルダ(`entries`)が変わった(差し替えの**後**に送る)。付与でも取り消しでも送る。ほかの窓の「アクセスを許可…」の
    /// 案内・ツリーの空の行が読み直す契機(2026-10-04 の監査 FBU-5。FileBrowserState.folderAccess)。
    let accessChanged = PassthroughSubject<Void, Never>()

    /// ブックマーク → それを解決して開いたフォルダのパス(`Grant` の状態と、取り消したときに閉じるフォルダを、解決し直さずに知るため)。
    private var resolvedPathByBookmark: [Data: String] = [:]

    /// アクセス権(セキュリティスコープ付きブックマーク)の保存先。環境設定「リセット」の
    /// 「すべてのデータを削除」は、UserDefaultsのドメインを丸ごと消したうえで**このキーだけ**を
    /// 書き戻す(QooViewerApp.performPendingStoreResetIfNeeded参照。ユーザーの指示: アクセス権は対象外)。
    static let defaultsKey = "qooViewer.grantedFolderBookmarks"

    /// 今アクセスを開いているスコープ(窓口の `AccessScope`)。
    /// パス → 実際に開いたスコープ。閉じるのは**開いたのと同じURLオブジェクト**へ
    /// 行う必要があるため(`AccessScope` が持つ)、Entryとは別にここで持つ。
    ///
    /// バグ修正: 以前はinit()の中で一度だけentriesを開いており、以後のreload()が
    /// entriesを差し替えても開き直していなかった。reload()はブックマークを解決し直して
    /// **別のURLオブジェクト**を作るため、
    ///   ・追加した直後のフォルダは一度も開かれない(呼び出し側が自前で
    ///     `_ = url.startAccessingSecurityScopedResource()`していたのはこの穴埋め。
    ///     そちらは対になるstopが無く、呼ぶたびにカーネルリソースを漏らしていた)
    ///   ・それまで開いていたURLオブジェクトはstopされないまま捨てられる
    /// という2つの漏れが同時に起きていた。開閉の管理をこのストアに閉じ、差分だけを開閉する
    /// (足すのは `adoptResolvedFolder`、閉じるのは `close(paths:)` と `reloadInBackground` の外れたボリューム)。
    private var accessedURLsByPath: [String: AccessScope] = [:]

    /// アクセス権の保存先。通常はアプリの `SavedSettings.app` で、テストだけが専用の
    /// suite を渡す(`AppPreferences.defaults` と同じ理由)。
    private let defaults: SavedSettings

    /// - Parameter defaults: アクセス権の保存先。既定は実際のアプリの保存先(`.standard`)。
    init(defaults: SavedSettings = .app) {
        self.defaults = defaults
        // 起動時の解決は裏で(2026-09-27、表示の切り替えの監査の 11)。以前はここで同期に `reload()` を呼び、許可したフォルダ
        // すべてのブックマークをメインで解決していた ―― 繋がったまま応答しない共有(眠った NAS)や回っていない外付けの許可が
        // 1 つあると、最初のウインドウが出る前に秒単位(SMB で約 30 秒)止まった。解決の済んだフォルダから順に開いて一覧へ足す
        // (`reloadInBackground` のコメント)。
        reloadInBackground()
        // ボリュームを付けた・外したら解決し直す(2026-09-22 の監査。以前は起動時・追加・削除のときしか解決せず、外付けを挿さずに
        // 起動すると、挿した後も次の起動まで「許可が無い」扱いで、自動登録・自動リネーム・スマートライブラリ・隣の本が黙って止まった)。
        volumeObservation = FileSystem.volumeChanges().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadInBackground() }
        }
    }

    /// 裏の解決(`reloadInBackground`)で、フォルダを新しく開いて一覧へ足した(`entries` を差し替えた**後**に送る)。
    ///
    /// `entries` の `@Published` は差し替えの**前**(willSet)に知らせるので、受け手がそこで `isPathCovered` を訊くと古い答えに
    /// なる。起動直後、解決が済む前に「許可なし」として見送った仕事(自動登録フォルダの走査など)をやり直す契機に使う
    /// (AppStores が購読する。2026-09-27、表示の切り替えの監査の 11)。
    let accessGained = PassthroughSubject<Void, Never>()

    /// 裏で解決している最中のブックマーク(ブックマークに書かれたパス → その解決の仕事)。
    /// 待ちたい所(`waitForPendingResolutions`)が、関係するものだけを待てるようにパスで持つ。
    private var pendingResolutions: [String: Task<Void, Never>] = [:]
    /// 解決の世代。次の裏の解決が始まったら進め、古い解決の結果は捨てる(2026-10-04 の監査 ST-16 で、全部をメインで解決し直す
    /// 同期の `reload()` は無くした ―― 追加・取り消しは記録したパスで照合し、名前の変更は動いたフォルダだけを解決し直す)。
    private var resolutionGeneration = 0

    private var volumeObservation: AnyCancellable?

    /// アプリの中で、許可したフォルダ(またはその親)の名前を変えた・移した(AppStores.handleFileSystemChange から)。
    /// 一覧のパスが古いままだと `isPathCovered` が新しいパスを「許可なし」と答えるので、そのフォルダだけ閉じて解決し直す
    /// (ブックマークは移動を追う)。以前は全部のブックマークをメインで解決し直していた(2026-10-04 の監査 ST-16 ―― ローカルの
    /// ものはその場で、ネットワークの上のものは裏で。`reloadInBackground`)。
    func handleFileSystemChange(_ change: FileSystemChange) {
        let moved = Set(entries.filter { change.relocatedPath(for: $0.url.path) != nil }.map(\.id))
        guard !moved.isEmpty else { return }
        close(paths: moved)
        reloadInBackground()
    }

    /// 開いているフォルダを閉じて一覧から外す(取り消し・移動の後。解決はしない)。
    private func close(paths: Set<String>) {
        for path in paths {
            accessedURLsByPath.removeValue(forKey: path)?.end()
        }
        resolvedPathByBookmark = resolvedPathByBookmark.filter { !paths.contains($0.value) }
        let kept = entries.filter { !paths.contains($0.id) }
        if kept.count != entries.count { entries = kept }
    }

    deinit {
        for scope in accessedURLsByPath.values {
            scope.end()
        }
    }

    /// フォルダへのアクセスを新たに許可する(既に同じパスがあれば入れ替える)。
    /// 指定したフォルダが、既に許可済みの別フォルダの配下(子孫)にあたる場合は、
    /// 新しいブックマークを重複して追加せず、既存の許可がそのまま使われる(すでに
    /// アクセス可能なため)。逆に、新しく許可するフォルダの配下にあたる既存の許可は、
    /// 冗長になるため取り除く(一覧を整理された状態に保つため)。
    ///
    /// ブックマークの作成と解決はメインの外で(要求 Q41、計画の表 2 の 2)。呼ぶ所は戻るのを待ってから次へ進む。
    @discardableResult
    func add(url: URL) async -> Bool {
        if isPathCovered(url) {
            // 既に祖先フォルダが許可済み。macOSのサンドボックスでは、フォルダへの
            // アクセス許可はその配下すべてに及ぶため、追加の処理は不要。
            return true
        }

        // 新しい許可だけを解決して開く(利用者が今パネルで選んだフォルダなので応答する。呼び出し側とテストは、戻った時点で
        // `isPathCovered` が新しい答えを返すことを当てにしている)。
        // 一覧の名前(Entry.displayName は名前を問い合わせる)も同じ糸の上で。
        let made = await FileSystem.run { (access: borrowing FileAccess) -> (data: Data, entry: Entry)? in
            guard let data = try? access.bookmark(for: url, use: .reopenLater) else { return nil }
            return (data, Entry(url: (try? access.resolveBookmark(data, purpose: .background).url) ?? url, access: access))
        }
        guard let (newData, resolvedEntry) = made else { return false }
        // 待つ間にほかの追加が覆った(上と同じ答え)。
        if isPathCovered(url) { return true }

        // 同じパス、または新しく許可するフォルダの配下(子孫)にあたる既存の許可を取り除く。**照合は解決し直さずに**(2026-10-04 の
        // 監査 ST-16。以前は全部のブックマークをメインで解決して比べたので、応答しない共有の許可が 1 つあると、追加のたびに止まりえた)。
        // 取り除いた許可で開いていたフォルダも、その配下なので閉じる(新しい許可が覆う)。
        // 開いている(解決済みの)許可は、記録したパスではなく**開いた今の場所**で比べる(2026-10-04 のレビューの R8a-FA)。このストアは
        // 古くなったブックマークを書き直さないので、記録したパスは作ったときのまま ―― 許可したフォルダを動かした後で元の親を許可すると、
        // 動いた先を開いている許可が「配下で不要」と判定され、データごと消えて動いた先も閉じられた(元の場所へ同じ名前のフォルダを
        // 作り直して許可したときも同じ)。解決はしない(決定 18: メインで解決しない)。まだ開いていない許可は記録したパスのまま。
        var bookmarks = rawBookmarks()
        let redundant = bookmarks.filter { data in
            guard let path = resolvedPathByBookmark[data] ?? Self.recordedPath(of: data) else { return false }
            return isAncestor(url, of: URL(fileURLWithPath: path, isDirectory: true))
        }
        bookmarks.removeAll { redundant.contains($0) }
        bookmarks.append(newData)
        defaults.set(bookmarks, forKey: Self.defaultsKey)
        // 取り除いた許可の裏の解決も捨てる(2026-10-05 の監査 A4-F1)。残すと遅れて返った解決が採られ(`adoptResolvedFolder` は
        // 同じフォルダが開いていれば対応だけ足す)、新しい許可を取り消しても「ほかの許可が同じフォルダを開いている」として閉じず、
        // 環境設定の一覧には無いのにフォルダが終了まで開いたままになった。
        for data in redundant {
            if let recorded = Self.recordedPath(of: data) { pendingResolutions.removeValue(forKey: recorded)?.cancel() }
        }
        close(paths: Set(redundant.compactMap { resolvedPathByBookmark[$0] ?? Self.recordedPath(of: $0) }))
        // `accessGained`(裏の解決で開いた、の知らせ)は送らない ―― 以前の追加と同じく、起動直後に見送った仕事のやり直しは頼まない
        // (`accessChanged` は送る)。
        adoptResolvedFolder(resolvedEntry, from: newData, announcesGain: false)
        rebuildGrants()
        return true
    }

    /// 許可を取り消す(開いているフォルダから)。そのフォルダを開いた許可をすべて取り消す。
    func remove(_ entry: Entry) {
        for grant in grants where grant.entry?.id == entry.id { remove(grant) }
    }

    /// 許可を取り消す(環境設定の一覧の 1 行。開いていない ―― 外したボリューム・解決できない ―― 許可も取り消せる。ST-3)。
    /// 照合はブックマークのデータそのもの(解決しない。ST-16)。開いていたフォルダは、ほかの許可が同じフォルダを開いていなければ閉じる。
    func remove(_ grant: Grant) {
        var bookmarks = rawBookmarks()
        bookmarks.removeAll { $0 == grant.bookmarkData }
        defaults.set(bookmarks, forKey: Self.defaultsKey)
        let openedPath = resolvedPathByBookmark.removeValue(forKey: grant.bookmarkData) ?? grant.entry?.id
        pendingResolutions.removeValue(forKey: grant.recordedPath ?? "")
        if let openedPath, !resolvedPathByBookmark.values.contains(openedPath) {
            close(paths: [openedPath])
        }
        rebuildGrants()
    }

    /// ブックマークに記録したパス(データを読むだけで、ファイルにもボリュームにも触らない)。
    nonisolated static func recordedPath(of data: Data) -> String? {
        FileSystem.bookmarkRecordedPath(data)
    }

    /// 環境設定の一覧(`grants`)を作り直す。ファイルには触らない(マウント表を読むだけ)。
    private func rebuildGrants() {
        let mounts = FileSystem.volumes()
        let entriesByPath = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let next = rawBookmarks().map { data -> Grant in
            let recorded = Self.recordedPath(of: data)
            if let entry = (resolvedPathByBookmark[data] ?? recorded).flatMap({ entriesByPath[$0] }) {
                return Grant(bookmarkData: data, recordedPath: recorded, status: .active, entry: entry)
            }
            let status: Grant.Status
            if let recorded, mounts.isOnDisconnectedVolume(URL(fileURLWithPath: recorded, isDirectory: true)) {
                status = .notConnected
            } else if let recorded, pendingResolutions[recorded] != nil {
                status = .resolving
            } else {
                status = .unresolvable
            }
            return Grant(bookmarkData: data, recordedPath: recorded, status: status, entry: nil)
        }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if next != grants { grants = next }
    }

    /// 指定したURLが、既に許可済みのいずれかのフォルダ自身か、その配下(子孫)に
    /// 含まれているかどうか。含まれていれば、改めてアクセスを許可し直す必要はない。
    func isPathCovered(_ url: URL) -> Bool {
        // 許可したフォルダの側は控えから、確かめる側は 1 回だけ揃える(2026-10-05 の効率の監査 B11。以前は許可 1 件ごとに両側を
        // `standardizedFileURL` から揃え直していて、全冊の存在確認の材料集めでは「冊数 × 許可の数 × 2」回になった)。答えは同じ。
        let ancestors: Set<PlaceKey>
        if let entryKeys {
            ancestors = entryKeys
        } else {
            ancestors = Set(entries.map { PlaceKey($0.url) })
            entryKeys = ancestors
        }
        return PlaceKey(url).isAtOrUnder(anyOf: ancestors)
    }

    /// `entries` の各フォルダの場所の鍵(`isPathCovered`)。`entries` が変わったら捨てる。
    private var entryKeys: Set<PlaceKey>?

    /// ancestorが、target自身かtargetの祖先フォルダであるかどうか(パス区切りの単位で比べる。単純な文字列の前方一致では、
    /// 「/Users/foo」が「/Users/foobar」にも一致してしまう)。
    ///
    /// 揃え方は共通部品の `PlaceKey`(2026-12-13 に引き取った)。ここにあった揃え方は、`standardizedFileURL` が先頭の`/private`を
    /// 「そのパスが実在するときにだけ」外すので、実在しないファイル(削除された本の在処など。この判定は LibraryCleanupViewModel が
    /// **見つからない本**に対しても行う)が `/private/var/…` のまま「覆われていない」と判定された件(2026-09-06、CI のサンドボックス無しの
    /// 作業フォルダで発覚)から、先頭の `private` を必ず外していた。`PlaceKey` は var・tmp・etc の下だけを外し(ほかは別の場所)、
    /// ファイルに触れない。
    private func isAncestor(_ ancestor: URL, of target: URL) -> Bool {
        PlaceKey(target).isAtOrUnder(PlaceKey(ancestor))
    }

    private func rawBookmarks() -> [Data] {
        (defaults.value(forKey: Self.defaultsKey) as [Data]?) ?? []
    }

    /// 起動時とボリュームの取り付け・取り外しの知らせで、**メインを止めずに**解決し直す(2026-09-27、表示の切り替えの監査の 11)。
    ///
    /// - いま一覧にあるフォルダ(開いているもの)は解決し直さずにそのまま使う(2026-09-23 の 3 回目の監査の中 10 ―― 以前の
    ///   `reload(reusingOpenedFolders:)`)。外れたボリュームの上のものだけ閉じて一覧から外す(マウント表を読むだけ)。
    /// - まだ開いていないブックマークは 1 件ずつ `FileSystem` の上で解決し、済んだものから開いて
    ///   一覧へ足す。1 件ずつ別に待つので、応答しない共有の許可が 1 つあっても、ほかのフォルダの許可は遅れない。ローカルのものも
    ///   同じ(2026-12-17 まではその場で解決していた。下のループのコメント)。
    ///
    /// ■ 解決が済むまでの間
    /// そのフォルダは一覧に無い(`isPathCovered` は false)。**先に「ある」と答えてはいけない**: 許可済みの配下なのに見えない
    /// パスを「無い」と言い切る判定(BookExistenceProbe)が、スコープを開く前の `fileExists` の失敗を「消えた」と読んで保存データを
    /// 消しうる。答えが変わるのを待ちたい所は `waitForPendingResolutions(covering:)` を、やり直したい所は `accessGained` を使う。
    /// 解決している最中の FileSystem の仕事(ブックマークごと。`reloadInBackground` が同じブックマークで重ねて始めないため)と、
    /// それを始めた回(`resolutionGeneration`)。
    private var inFlightResolutions: [Data: (generation: Int, task: Task<Entry?, Never>, startedAt: ContinuousClock.Instant)] = [:]

    private func reloadInBackground() {
        resolutionGeneration &+= 1
        let generation = resolutionGeneration
        pendingResolutions = [:]
        let mounts = FileSystem.volumes()

        // 外れたボリュームの上のフォルダを閉じる(以前の同期の経路と同じ。ファイルには触らない)。
        let kept = entries.filter { !mounts.isOnDisconnectedVolume($0.url) }
        let keptPaths = Set(kept.map(\.id))
        for (path, scope) in accessedURLsByPath where !keptPaths.contains(path) {
            scope.end()
            accessedURLsByPath.removeValue(forKey: path)
        }
        if kept.count != entries.count { entries = kept }

        resolvedPathByBookmark = resolvedPathByBookmark.filter { keptPaths.contains($0.value) }
        defer { rebuildGrants() }
        for data in rawBookmarks() {
            let path = Self.recordedPath(of: data)
            if resolvedPathByBookmark[data] != nil { continue }
            if let path {
                if mounts.isOnDisconnectedVolume(URL(fileURLWithPath: path, isDirectory: true)) { continue }
                if keptPaths.contains(path) {
                    resolvedPathByBookmark[data] = path
                    continue
                }
            }
            // ローカルのものもネットワークの上のものも、1 件ずつ `FileSystem` の上で解決する(要求 Q41、計画の表 2。2026-12-17 までは
            // ローカルのものをメインでその場で解決していた ―― 起動直後の仕事が解決の済む前に読んで空の結果を出さないように)。
            // 解決の済む前に許可を読む仕事は、以前からネットワークの上の許可について使っていた口で待つ・やり直す: 起動時の掃除と
            // 「同じフォルダの本」は `waitForPendingResolutions`、自動登録フォルダの走査とスマートライブラリは `accessGained`、
            // 自動リネームは `objectWillChange`、ファイルブラウザの案内は `accessChanged`、同期フォルダの様子は `accessGained`(AppStores)。
            // 解決の済む前に許可を見て表示を決める所(自動登録フォルダの行の注意・スマートライブラリの対象フォルダの印)は、その間
            // 「許可なし」と出しうる。範囲外(2026-12-18 のレビュー、docs/plans/branch-review-triage-2026-12-18.md の 2): 表示だけで、
            // 解決が済めば `entries` の変化で描き直される。起きるかも測っていない。
            // パスを読めないブックマーク(壊れている等)も解決を試す(以前の同期の経路と同じ)。どのフォルダを覆いうるか分からないので、
            // 鍵は空のパス(`waitForPendingResolutions(covering:)` はどのパスについても待つ)。
            let key = path ?? ""
            // 同じブックマークの解決がまだ走っていれば、新しく始めずにその答えを待つ(2026-10-25 のリークの点検)。以前は知らせの
            // たびに前の待ちを捨てて解決し直し、応答しない共有の上の許可があると、ボリュームの着脱の知らせごとに FileSystem の糸を
            // 1 本ずつ SMB の期限(約 30 秒。hard NFS なら戻らない)まで塞いだ。
            let resolution = backgroundResolution(of: data, generation: generation)
            pendingResolutions[key] = Task { [weak self] in
                var entry = await resolution.task.value
                self?.finishBackgroundResolution(of: data, resolution.task)
                // 前の回に始めた解決が「解けなかった」なら、この回の状態で解き直す(待っている間にボリュームが付いた等。以前どおり
                // 知らせのたびに解き直したのと同じ答えにする)。
                if entry == nil, resolution.generation != generation, self?.resolutionGeneration == generation,
                   let fresh = self?.backgroundResolution(of: data, generation: generation) {
                    entry = await fresh.task.value
                    self?.finishBackgroundResolution(of: data, fresh.task)
                }
                // 待つ間に取り消された許可(`remove(_:)` が pendingResolutions から外す)は開かない。
                guard let self, self.resolutionGeneration == generation,
                      self.pendingResolutions.removeValue(forKey: key) != nil else { return }
                // 待つ間に取り除かれた・置き換えられたブックマーク(`add` の「配下で不要」など)は開かない(A4-F1。上の外し忘れが
                // あっても、保存されていない許可でフォルダを開かない)。
                guard self.rawBookmarks().contains(data) else { return self.rebuildGrants() }
                guard let entry else { return self.rebuildGrants() }
                self.adoptResolvedFolder(entry, from: data)
            }
        }
    }

    /// `data` を FileSystem の上で解決する仕事。同じブックマークの解決がまだ走っていればそれを返す(`inFlightResolutions`)。
    ///
    /// 使い回すのは始めてから `resolutionReuseWindow` までのものだけ(レビューで指摘)。それより長く戻らない解決は、止まった共有の
    /// 上で SMB の期限を待っているか、hard NFS で戻らないもの ―― 繋ぎ直した後の知らせでもそれを待ち続けると、直った共有の許可が
    /// いつまでも開かない。古いものは待たずに新しく始める(止まった糸は、多くても期限ごとに 1 本しか増えない)。
    private func backgroundResolution(of data: Data, generation: Int) -> (generation: Int, task: Task<Entry?, Never>) {
        let now = ContinuousClock.now
        if let running = inFlightResolutions[data], now - running.startedAt < Self.resolutionReuseWindow {
            return (running.generation, running.task)
        }
        // 起動時・ボリュームの知らせで裏で解決するので、繋ぎに行かない(窓口の `resolveBookmark` の `.background`)。
        // 名前(Entry.displayName)も同じ糸の上で求める(ネットワークの上では問い合わせない ―― Entry のコメント)。
        let task = Task<Entry?, Never> {
            await FileSystem.run { access in
                (try? access.resolveBookmark(data, purpose: .background)).map { Entry(url: $0.url, access: access) }
            }
        }
        inFlightResolutions[data] = (generation, task, now)
        return (generation, task)
    }

    /// 走っている解決を使い回す長さ(`backgroundResolution`)。SMB が応答しない共有で返るまでの期限(約 30 秒)に合わせる。
    static let resolutionReuseWindow: Duration = .seconds(30)

    private func finishBackgroundResolution(of data: Data, _ task: Task<Entry?, Never>) {
        if inFlightResolutions[data]?.task == task { inFlightResolutions[data] = nil }
    }

    /// 解決したフォルダを開いて一覧へ足す。
    /// 名前(`Entry.displayName`)は問い合わせるので、`Entry` は解決と同じ FileSystem の糸の上で作って渡す。
    private func adoptResolvedFolder(_ entry: Entry, from data: Data, announcesGain: Bool = true) {
        let url = entry.url
        let path = url.path
        resolvedPathByBookmark[data] = path
        // 別のブックマーク(同じフォルダを指す古いもの)が先に足していれば、一覧はそのまま(状態だけ作り直す)。
        guard !entries.contains(where: { $0.id == path }) else { return rebuildGrants() }
        if accessedURLsByPath[path] == nil {
            let scope = FileSystem.beginAccess(url)
            if scope.isOpen { accessedURLsByPath[path] = scope }
        }
        entries = (entries + [entry]).sorted { $0.url.path < $1.url.path }
        if announcesGain { accessGained.send() }
    }

    /// フォルダの読み取りの許可を頼むパネル(2026-12-18 に 6 つの写しをここへまとめた。解決中の許可を待つのは本の「同じフォルダ」だけで、
    /// ほかの「アクセスを許可…」は起動直後だと許可してあるのにパネルを出した)。
    ///
    /// - `folder` を既に覆う許可があればパネルを出さずに true。起動直後は許可のブックマークがまだ裏で解決中のことがあるので
    ///   (`reloadInBackground`)、覆いうる解決だけを待ってから確かめる。応答しない共有の許可で戻らないことがあるので、待つのは期限まで。
    /// - パネルで選んだフォルダを足す。アクセスの開閉はこのストアが一手に持つので、**呼び出し側で startAccessing… しない**
    ///   (以前それをやって対になる stop が漏れていた。`accessedURLsByPath` のコメント)。
    /// - Parameters:
    ///   - folder: 許可がほしいフォルダ(パネルの初めの場所)。nil なら覆うかを確かめず、選んだものを足すだけ(環境設定の「フォルダを追加…」)。
    ///   - window: パネルを出す窓(WindowSheet。nil ならキーウインドウ)。
    /// - Returns: `folder` が覆われたか(`folder` が nil なら何か選んだか)。パネルを取り消したら false。利用者が親フォルダなど
    ///   別の場所を選んでも、`folder` が配下に入れば true。
    func requestAccess(toFolder folder: URL?, message: String, locale: Locale, window: NSWindow? = nil) async -> Bool {
        if let folder {
            if isPathCovered(folder) { return true }
            _ = try? await FileSystem.withDeadline(AppState.sequenceProbeLimit) { @MainActor in
                await self.waitForPendingResolutions(covering: folder)
            }
            if isPathCovered(folder) { return true }
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if let folder { panel.directoryURL = folder }
        panel.prompt = String(localized: "Grant Access", language: locale)
        panel.message = message
        guard let granted = await WindowSheet.chooseURLs(panel, for: window)?.first else { return false }
        _ = await add(url: granted)
        return folder.map(isPathCovered) ?? true
    }

    /// 裏の解決がまだ済んでいない許可のうち、`url` を覆いうるもの(`url` の祖先を指すもの)を待つ。
    /// 無ければすぐ戻る。**解決は止められない**(応答しない共有では SMB のタイムアウトまで戻らない)ので、利用者の操作の
    /// 途中で待つ所は `FileSystem.withDeadline` で包むこと。
    ///
    /// 起動直後に「同じフォルダの本」を開こうとした・フォルダの許可を確かめた、というときに、裏の解決がまだ済んでいない
    /// だけのフォルダを「許可が無い」としてパネルを出さないために使う(AppState.ensureAccess)。
    func waitForPendingResolutions(covering url: URL) async {
        // 空の鍵 = 記録したパスを読めないブックマーク(どこを覆うか分からないので待つ。`reloadInBackground`)。
        let tasks = pendingResolutions.filter { key, _ in
            key.isEmpty || isAncestor(URL(fileURLWithPath: key, isDirectory: true), of: url)
        }.map(\.value)
        for task in tasks { await task.value }
    }

    /// 裏の解決がすべて済むまで待つ(起動時の掃除など、許可の一覧を材料にする裏の仕事の前に。AppStores)。
    /// 上と同じく、応答しない共有があると長く戻らないので、期限で包むこと。
    func waitForPendingResolutions() async {
        for task in Array(pendingResolutions.values) { await task.value }
    }
}
