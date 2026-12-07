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
///
/// ■ 許可は同定の記録の印(2026-12-07、同定の共通化の段 10。計画 docs/plans/file-identity-plan-2026-12-06.md §12、作業表
/// docs/plans/file-identity-stage10-worktable-2026-12-07.md ―― 利用者が案 A と 4 つの決めごとを選んだ)
/// 許可 = `FileRecord.keepsAccessOpen` の付いたフォルダの記録。ブックマークは記録の 1 つだけ(以前は UserDefaults に別の一覧を持ち、
/// 同じフォルダのブックマークが許可と記録の 2 か所にあった)。開く・待つ・知らせ・`isPathCovered` の答え方は以前のまま。在る・動いた・
/// 見つからないは共通の判定(`FileJudgement`)と付け替え(`FileSystemChange`)に乗る:
/// - Finder で名前を変えた・移した許可フォルダにも、アプリへ切り替えたときの判定で付いていく(以前は次の起動まで古いパス)。
/// - 見つからない許可は環境設定の一覧と「見つからない項目…」に並び、「場所を指定…」できる(決定 3)。
/// - ゴミ箱の中の許可フォルダは開かない(印は残し、元へ戻せばまた開く。決定 2 ―― 以前はゴミ箱の中まで付いていって開いた)。
/// - 確かめられない(応答しない共有)許可も、開こうとするのはやめない(決定 4)。
/// 以前の UserDefaults の一覧(`defaultsKey`)は受け渡しの箱としてだけ残す: 起動時に記録へ写して消し、「すべてのデータを削除」の
/// 前に書き出す(決定 1)。**ふだんは箱へ書き続けない**(利用者の決定)。範囲外(PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md):
/// 開けないストアの「削除して続行」では許可も消える(まれな復旧の経路で、許可は付け直せるアプリ内の情報)。古い版で起動すると許可は
/// 無い(古い版で同じ保存データを開かない決まり ―― CLAUDE.md)。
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

        init(url: URL, mounts: MountTable = .current()) {
            self.url = url
            displayName = Self.displayName(of: url, mounts: mounts)
        }

        static func displayName(of url: URL, mounts: MountTable) -> String {
            if !mounts.isRemote(url), !mounts.isOnAnUnmountedVolume(url),
               let localizedName = try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName,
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
            entryComponents = nil
            rebuildGrants()
            accessChanged.send()
        }
    }

    /// 保存してある許可 1 件(環境設定「フォルダのアクセス権」の一覧の 1 行。2026-10-04 の監査 ST-3)。
    ///
    /// 以前の一覧は `entries`(解決できて開いたフォルダ)だけを並べたので、外したボリューム・解決中・解決できなかった許可は見えず、
    /// 取り消せなかった(それだけなら「まだどのフォルダにもアクセスを許可していません」と出た)。いまは許可の記録から作り、状態を
    /// 添えて、どれでも取り消せる。**ファイルには触らない**(状態は共通の判定の答えとマウント表から)。
    nonisolated struct Grant: Identifiable, Hashable, Sendable {
        enum Status: Hashable {
            /// 解決できて、アクセスを開いている。
            case active
            /// 記録したパスのボリュームが繋がっていない(繋げば効く)。
            case notConnected
            /// ネットワークボリュームの上で、裏で解決している最中。
            case resolving
            /// 見つからない(共通の判定が `.missing`)。「場所を指定…」で教え直せる(段 10 の決定 3)。
            case missing
            /// ゴミ箱の中(開かない。元へ戻せばまた開く ―― 決定 2)。
            case inTrash
            /// 確かめられない(応答しない共有。開こうとするのはやめない ―― 決定 4)。
            case unverifiable
            /// 開けなかった(ブックマークが無い・壊れた、など判定の答えでは説明のつかないもの)。
            case unresolvable
        }

        /// 許可の記録のパス(鍵。付け替えで変わる)。
        let grantPath: String
        let status: Status
        /// 開いているフォルダ(`active` のとき)。
        let entry: Entry?
        var id: String { grantPath }

        /// 一覧に出す名前とパス。開いていれば今の場所、そうでなければ記録のパス。
        var displayName: String {
            if let entry { return entry.displayName }
            let name = (grantPath as NSString).lastPathComponent
            return name.isEmpty ? grantPath : name
        }

        var path: String { entry?.url.path ?? grantPath }
    }

    /// 保存してある許可のすべて(`Grant`)。`entries` と保存したブックマーク・裏の解決が変わるたびに作り直す。
    @Published private(set) var grants: [Grant] = []

    /// 開いているフォルダ(`entries`)が変わった(差し替えの**後**に送る)。付与でも取り消しでも送る。ほかの窓の「アクセスを許可…」の
    /// 案内・ツリーの空の行が読み直す契機(2026-10-04 の監査 FBU-5。FileBrowserState.folderAccess)。
    let accessChanged = PassthroughSubject<Void, Never>()

    /// 許可の記録のパス → それを解決して開いたフォルダのパス(`Grant` の状態と、取り消したときに閉じるフォルダを、解決し直さずに知るため)。
    private var openedPathByGrant: [String: String] = [:]

    /// 以前の版が許可(セキュリティスコープ付きブックマークの一覧)を持っていた UserDefaults の鍵。**段 10 からは受け渡しの箱**(決定 1):
    /// 起動時に記録へ写して消す(`init`)。「すべてのデータを削除」はストアを消す前に許可をここへ書き出し(`writeGrantsForReset`)、
    /// UserDefaults のドメインを丸ごと消したうえで**このキーだけ**を書き戻す(QooViewerApp.performPendingStoreResetIfNeeded。
    /// ユーザーの指示: アクセス権は対象外)。次の起動で同じ写しの手順が取り込み直す。
    nonisolated static let defaultsKey = "qooViewer.grantedFolderBookmarks"

    /// 許可の記録(段 10)。開くブックマーク・状態の判定・付け替えはここから。
    let fileRecords: FileRecordStore

    /// 今アクセスを開いている(startAccessingSecurityScopedResourceを呼んだ)URL。
    /// パス → 実際に開いたURLオブジェクト。stopは**開いたのと同じURLオブジェクト**へ
    /// 呼ぶ必要があるため、Entryとは別にここで持つ。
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
    private var accessedURLsByPath: [String: URL] = [:]

    /// 受け渡しの箱(`defaultsKey`)の保存先。通常はアプリの `UserDefaults.standard` で、テストだけが専用の
    /// suite を渡す(`AppPreferences.defaults` と同じ理由)。
    private let defaults: UserDefaults

    private var judgementSubscription: AnyCancellable?

    /// - Parameters:
    ///   - fileRecords: 許可の記録の表。
    ///   - defaults: 受け渡しの箱の保存先。既定は実際のアプリの保存先(`.standard`)。
    init(fileRecords: FileRecordStore, defaults: UserDefaults = .standard) {
        self.fileRecords = fileRecords
        self.defaults = defaults
        // 以前の一覧・リセットの前に書き出した許可を、開く前に記録へ写す(決定 1)。写したら箱を空にする。
        // **テストの中で走る実物のアプリ(共有の UserDefaults)では写さない**: 写すと開発機の Debug の保存データの許可を書き換える
        // (2026-12-07、段 10 の実装中に実際に起きた ―― テストホストが Debug の一覧を記録へ写して消した)。テストは自分の suite を渡す。
        if !(RuntimeEnvironment.isRunningTests && defaults === UserDefaults.standard),
           let legacy = defaults.array(forKey: Self.defaultsKey) as? [Data] {
            fileRecords.adoptLegacyAccessGrants(legacy, isUsable: Self.legacyBookmarkIsUsable(mounts: MountTable.current()))
            // **範囲外(意図してこのまま)**: 記録の保存の成否を見ずに箱を消す。保存が失敗する(ディスクが一杯・ストアの不具合)のはまれで、
            // 失うのは付け直せる許可(アプリ内の情報)なので、成否を返す口は足さない(2026-12-07、PR #5 の振り分けの 11 回目)。
            defaults.removeObject(forKey: Self.defaultsKey)
        }
        // 判定が終わったら、状態を作り直し、ゴミ箱へ入った許可を閉じ、在ると分かった許可を開く(段 10)。
        judgementSubscription = fileRecords.judgementFinished
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.followJudgement() } }
        // 起動時の解決は裏で(2026-09-27、表示の切り替えの監査の 11)。以前はここで同期に `reload()` を呼び、許可したフォルダ
        // すべてのブックマークをメインで解決していた ―― 繋がったまま応答しない共有(眠った NAS)や回っていない外付けの許可が
        // 1 つあると、最初のウインドウが出る前に秒単位(SMB で約 30 秒)止まった。解決の済んだフォルダから順に開いて一覧へ足す
        // (`reloadInBackground` のコメント)。
        reloadInBackground()
        // ボリュームを付けた・外したら解決し直す(2026-09-22 の監査。以前は起動時・追加・削除のときしか解決せず、外付けを挿さずに
        // 起動すると、挿した後も次の起動まで「許可が無い」扱いで、自動登録・自動リネーム・スマートライブラリ・隣の本が黙って止まった)。
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            volumeObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadInBackground() }
            })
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

    private var volumeObservers: [NSObjectProtocol] = []

    /// 許可したフォルダ(またはその親)の名前を変えた・移した(AppStores.handleFileSystemChange から。記録の付け替え
    /// ―― `FileRecordStore.relocate` ―― の後に呼ばれる)。アプリの中の移動も、判定が見つけた Finder での移動も、「場所を指定…」も
    /// ここを通る。一覧のパスが古いままだと `isPathCovered` が新しいパスを「許可なし」と答えるので、そのフォルダだけ閉じて、付け替わった
    /// 記録のブックマークで開き直す。以前は全部のブックマークをメインで解決し直していた(2026-10-04 の監査 ST-16 ―― ローカルの
    /// ものはその場で、ネットワークの上のものは裏で。`reloadInBackground`)。
    func handleFileSystemChange(_ change: FileSystemChange) {
        let moved = Set(entries.filter { change.relocatedPath(for: $0.url.path) != nil }.map(\.id))
        let grantPaths = Set(fileRecords.accessGrants.map(\.path))
        let staleGrants = openedPathByGrant.keys.filter { !grantPaths.contains($0) }
        guard !moved.isEmpty || !staleGrants.isEmpty || change.relocations.contains(where: { grantPaths.contains(MountTable.normalized($0.to.path)) })
        else { return }
        // **範囲外(意図してこのまま)**: 許可したフォルダそのものをファイルブラウザの「置き換える」で上書きすると、許可の記録は
        // ゴミ箱のパスへ移る(`replacedIntoTrash`)が、ここは `relocations` で動いた入り口しか閉じないので、元のパスの入り口は許可の
        // 無いまま終了まで開いている。許可の根を置き換えるのはまれで、許可はアプリ内の情報(終了で閉じ、付け直せる)なので、置き換えの
        // ための分岐は足さない(2026-12-07、PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md の 9 回目)。
        for grant in staleGrants { openedPathByGrant[grant] = nil }
        close(paths: moved)
        reloadInBackground()
    }

    /// 判定の回が終わった(段 10。`FileRecordStore.judgementFinished`)。状態を作り直し、ゴミ箱へ入った・見つからなくなった許可は閉じ
    /// (決定 2・3 の表: どちらも開かない。確かめられない許可は閉じない ―― 決定 4)、まだ開いていない許可のうち在ると分かったもの(ゴミ箱から
    /// 戻した・繋いだ・「場所を指定…」の後)があれば開く。メインでは許可の数だけの辞書の引き。
    private func followJudgement() {
        let statuses = fileRecords.statusByPath
        let grants = fileRecords.accessGrants
        let gone = Set(grants.filter { statuses[$0.path] == .inTrash || statuses[$0.path] == .missing }
            .compactMap { openedPathByGrant[$0.path] })
        if !gone.isEmpty { close(paths: gone) }
        let reopenable = grants.contains { grant in
            guard openedPathByGrant[grant.path] == nil, grant.bookmark != nil else { return false }
            switch statuses[grant.path] {
            case .present?, .respelled?: return true
            default: return false
            }
        }
        // **範囲外(意図してこのまま)**: パスは在るのにブックマークが解けない許可(別のアプリの入れ物から写した保存データなど)が 1 つでも
        // あると、判定の回のたび(アプリへ切り替えるたび)に `reloadInBackground` が解き直す。解き直すのはローカルの許可だけで数も少なく、
        // まれな保存データのために「試して開けなかった許可」を覚える状態は足さない(2026-12-07、PR #5 の振り分け
        // docs/plans/pr5-review-triage-2026-12-07.md の 8 回目。メモリの原則: まれな場面で状態・分岐を足さない)。
        if reopenable { reloadInBackground() } else { rebuildGrants() }
    }

    /// 開いているフォルダを閉じて一覧から外す(取り消し・移動の後。解決はしない)。
    private func close(paths: Set<String>) {
        for path in paths {
            accessedURLsByPath.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
        }
        openedPathByGrant = openedPathByGrant.filter { !paths.contains($0.value) }
        let kept = entries.filter { !paths.contains($0.id) }
        if kept.count != entries.count { entries = kept }
    }

    /// 「すべてのデータを削除」でストアを消す前に、許可を受け渡しの箱へ書き出す(決定 1。予約したときと、終了時に消す直前 ――
    /// ResetDataSettingsView.performReset・AppDelegate.applicationWillTerminate)。次の起動の `init` が記録へ取り込み直す。
    func writeGrantsForReset() {
        defaults.set(fileRecords.accessGrantBookmarksForReset(), forKey: Self.defaultsKey)
    }

    deinit {
        for url in accessedURLsByPath.values {
            url.stopAccessingSecurityScopedResource()
        }
        for observer in volumeObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    /// 許可を足した結果(呼び出し側が断った理由を知らせる ―― CLAUDE.md「断ったら知らせる」。`refusalMessage`)。
    enum AddOutcome: Equatable {
        /// 足した(または同じパスの許可を足し直した)。
        case granted
        /// 祖先のフォルダがもう許可されていた(足すものは無い)。
        case alreadyCovered
        /// 登録の確かめが断った(リンク・エイリアス・ゴミ箱の中)。
        case refused(FileRegistration.Refusal)
        /// 確かめられなかった・ブックマークを作れなかった(応答しない共有・消えていた)。
        case failed

        /// そのフォルダを読めるようになった(足した・もう覆われていた)。
        var coversFolder: Bool { self == .granted || self == .alreadyCovered }
    }

    /// 足す前の確かめの期限(応答しない共有の上のフォルダを落とされても待ち続けない)。
    nonisolated static let inspectionLimit: Duration = .seconds(5)

    /// フォルダへのアクセスを新たに許可する(既に同じパスがあれば入れ替える)。
    /// 指定したフォルダが、既に許可済みの別フォルダの配下(子孫)にあたる場合は、
    /// 新しいブックマークを重複して追加せず、既存の許可がそのまま使われる(すでに
    /// アクセス可能なため)。逆に、新しく許可するフォルダの配下にあたる既存の許可は、
    /// 冗長になるため取り除く(一覧を整理された状態に保つため)。
    ///
    /// **登録の確かめ(`FileRegistration.inspect`)を通す**(2026-12-07、PR #5 の 9 回目のレビュー・利用者の判断。CLAUDE.md「登録は
    /// `FileRegistration.inspect`」): 記録のパスは実体のパスで、リンク・エイリアス・ゴミ箱の中の物は断る(`.refused` ―― 呼び出し側が
    /// `refusalMessage` で知らせる)。確かめとブックマークの作成・解決は `FileIO` の上(期限 `inspectionLimit`)。以前はパネル・ドロップの
    /// URL のまま記録し、メインでブックマークを作って解決していた。**戻った時点で `isPathCovered` は新しい答えを返す**(呼び出し側と
    /// テストが当てにしている)。
    @discardableResult
    func add(url: URL) async -> AddOutcome {
        if isPathCovered(url) {
            // 既に祖先フォルダが許可済み。macOSのサンドボックスでは、フォルダへの
            // アクセス許可はその配下すべてに及ぶため、追加の処理は不要。
            return .alreadyCovered
        }
        let inspected = try? await FileIO.withDeadline(Self.inspectionLimit) {
            await FileIO.perform { () -> (outcome: FileRegistration.Outcome, resolved: URL?) in
                let outcome = FileRegistration.inspect(url, makesBookmark: true)
                guard case .accepted(let facts) = outcome, let data = facts.bookmark else { return (outcome, nil) }
                return (outcome, BookmarkResolution.resolve(data))
            }
        }
        guard let inspected else { return .failed }
        switch inspected.outcome {
        case .refused(let refusal):
            return .refused(refusal)
        case .notFound:
            return .failed
        case .accepted(let facts):
            guard facts.bookmark != nil else { return .failed }
            let realURL = URL(filePath: facts.path, directoryHint: .isDirectory)
            if isPathCovered(realURL) { return .alreadyCovered }
            grant(facts, resolved: inspected.resolved ?? url)
            return .granted
        }
    }

    /// 断った理由の文(共通の文言 ―― `CollectionStore.refusedRegistrationMessage`)。断っていなければ nil。
    static func refusalMessage(_ outcome: AddOutcome, locale: Locale) -> String? {
        guard case .refused(let refusal) = outcome else { return nil }
        return CollectionStore.refusedRegistrationMessage([refusal], locale: locale)
    }

    /// 結果を利用者へ知らせる(断った: 理由の警告 / 確かめられなかった: ビープ。足した・もう覆われていた: 何もしない)。トーストを
    /// 持つ呼び出し側は `refusalMessage` をトーストで出してもよい。
    static func report(_ outcome: AddOutcome, name: String, locale: Locale, window: NSWindow? = nil) async {
        switch outcome {
        case .granted, .alreadyCovered:
            return
        case .failed:
            UserFeedback.beep()
        case .refused(let refusal):
            // 題は項目の名前つきの 1 文(docs/09。2026-12-07、同定の外の点検表 ―― 以前はトーストの共通の文言を題にしていた)。
            let alert = NSAlert()
            alert.messageText = FileRegistration.refusalTitle(refusal, name: name, locale: locale)
            alert.addButton(withTitle: String(localized: "OK", language: locale))
            _ = await WindowSheet.run(alert, for: window)
        }
    }


    /// 確かめを通った許可を記録へ書き、開く(`add(url:)` の後半)。メインでは辞書の引きと開くことだけ。
    private func grant(_ facts: FileRegistration.Facts, resolved: URL) {
        let url = URL(filePath: facts.path, directoryHint: .isDirectory)
        let newPath = MountTable.normalized(facts.path)

        // 同じパス、または新しく許可するフォルダの配下(子孫)にあたる既存の許可を取り除く。**照合は解決し直さずに**(2026-10-04 の
        // 監査 ST-16。以前は全部のブックマークをメインで解決して比べたので、応答しない共有の許可が 1 つあると、追加のたびに止まりえた)。
        // 取り除いた許可で開いていたフォルダも、その配下なので閉じる(新しい許可が覆う)。
        // 開いている(解決済みの)許可は、記録したパスではなく**開いた今の場所**で比べる(2026-10-04 のレビューの R8a-FA)。このストアは
        // 古くなったブックマークを書き直さないので、記録したパスは作ったときのまま ―― 許可したフォルダを動かした後で元の親を許可すると、
        // 動いた先を開いている許可が「配下で不要」と判定され、データごと消えて動いた先も閉じられた(元の場所へ同じ名前のフォルダを
        // 作り直して許可したときも同じ)。解決はしない(決定 18: メインで解決しない)。まだ開いていない許可は記録したパスのまま。
        let redundant = fileRecords.accessGrants.map(\.path).filter { grantPath in
            let path = openedPathByGrant[grantPath] ?? grantPath
            return isAncestor(url, of: URL(fileURLWithPath: path, isDirectory: true))
        }
        let closing = Set(redundant.map { openedPathByGrant[$0] ?? $0 })
        // 同じパスの許可を足し直す(ブックマークを取り直す)ときは、その記録の印は外さない。
        fileRecords.revokeAccess(paths: redundant.filter { $0 != newPath })
        fileRecords.grantAccess(FileRegistration.Facts(path: newPath, isDirectory: true, bookmark: facts.bookmark, node: facts.node))
        // 取り除いた許可の裏の解決も捨てる(2026-10-05 の監査 A4-F1)。残すと遅れて返った解決が採られ(`adoptResolvedFolder` は
        // 同じフォルダが開いていれば対応だけ足す)、新しい許可を取り消しても「ほかの許可が同じフォルダを開いている」として閉じず、
        // 環境設定の一覧には無いのにフォルダが終了まで開いたままになった。
        for grantPath in redundant {
            pendingResolutions.removeValue(forKey: grantPath)?.cancel()
            openedPathByGrant[grantPath] = nil
        }
        close(paths: closing)
        // 新しい許可だけを開く(解決は `add(url:)` が FileIO の上で済ませた。呼び出し側とテストは、戻った時点で `isPathCovered` が
        // 新しい答えを返すことを当てにしている)。
        // `accessGained`(裏の解決で開いた、の知らせ)は送らない ―― 以前の追加と同じく、起動直後に見送った仕事のやり直しは頼まない
        // (`accessChanged` は送る)。
        adoptResolvedFolder(resolved, grant: newPath, announcesGain: false)
        rebuildGrants()
    }

    /// 許可を取り消す(開いているフォルダから)。そのフォルダを開いた許可をすべて取り消す。
    func remove(_ entry: Entry) {
        for grant in grants where grant.entry?.id == entry.id { remove(grant) }
    }

    /// 許可を取り消す(環境設定の一覧の 1 行。開いていない ―― 外したボリューム・見つからない ―― 許可も取り消せる。ST-3)。
    /// 照合は記録のパス(解決しない。ST-16)。開いていたフォルダは、ほかの許可が同じフォルダを開いていなければ閉じる。
    func remove(_ grant: Grant) {
        fileRecords.revokeAccess(paths: [grant.grantPath])
        let openedPath = openedPathByGrant.removeValue(forKey: grant.grantPath) ?? grant.entry?.id
        pendingResolutions.removeValue(forKey: grant.grantPath)
        if let openedPath, !openedPathByGrant.values.contains(openedPath) {
            close(paths: [openedPath])
        }
        rebuildGrants()
    }

    /// 以前の一覧の 1 件を、開けるブックマークとして使えるか(写すときに、同じフォルダの許可が何件もあれば開けるものを選ぶ ――
    /// `FileRecordStore.adoptLegacyAccessGrants`)。以前の一覧は同じフォルダの許可を重ねて持てた(別の版・別のアプリの入れ物から写した
    /// 保存データでは、スコープ付きで解けない古い許可と、解ける新しい許可が並ぶ ―― 2026-12-07 に Debug の保存データで実際に起きた。
    /// 以前は解けたほうが開いていたが、記録は 1 フォルダ 1 つなので、先に写した解けないほうを残すと許可が効かなくなった)。
    /// ローカルのものは以前の起動時と同じくその場で解き(数 ms)、ネットワークの上・繋がっていないものは確かめずに使えるとみなす
    /// (応答しない共有で止まらないため。そのときは後から足した許可を選ぶ)。
    static func legacyBookmarkIsUsable(mounts: MountTable) -> (Data) -> Bool {
        { data in
            guard let path = recordedPath(of: data) else { return false }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if mounts.isRemote(url) || mounts.isOnAnUnmountedVolume(url) { return true }
            return BookmarkResolution.resolve(data) != nil
        }
    }

    /// ブックマークに記録したパス(データを読むだけで、ファイルにもボリュームにも触らない)。以前の一覧を記録へ写すとき
    /// (`FileRecordStore.adoptLegacyAccessGrants`)に使う。
    nonisolated static func recordedPath(of data: Data) -> String? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
    }

    /// 環境設定の一覧(`grants`)を作り直す。ファイルには触らない(マウント表と判定の答えを読むだけ)。
    private func rebuildGrants() {
        let mounts = MountTable.current()
        let statuses = fileRecords.statusByPath
        let entriesByPath = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let next = fileRecords.accessGrants.map { grant -> Grant in
            if let entry = openedPathByGrant[grant.path].flatMap({ entriesByPath[$0] }) {
                return Grant(grantPath: grant.path, status: .active, entry: entry)
            }
            let status: Grant.Status
            let judged = statuses[grant.path]
            if mounts.isOnAnUnmountedVolume(URL(fileURLWithPath: grant.path, isDirectory: true)) || judged == .offline {
                status = .notConnected
            } else if judged == .inTrash {
                status = .inTrash
            } else if judged == .missing {
                status = .missing
            } else if judged == .unverifiable {
                status = .unverifiable
            } else if pendingResolutions[grant.path] != nil {
                status = .resolving
            } else {
                status = .unresolvable
            }
            return Grant(grantPath: grant.path, status: status, entry: nil)
        }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if next != grants { grants = next }
    }

    /// 指定したURLが、既に許可済みのいずれかのフォルダ自身か、その配下(子孫)に
    /// 含まれているかどうか。含まれていれば、改めてアクセスを許可し直す必要はない。
    func isPathCovered(_ url: URL) -> Bool {
        // 許可したフォルダの側は控えから、確かめる側は 1 回だけ揃える(2026-10-05 の効率の監査 B11。以前は許可 1 件ごとに両側を
        // `standardizedFileURL` から揃え直していて、全冊の存在確認の材料集めでは「冊数 × 許可の数 × 2」回になった)。答えは同じ。
        let target = normalizedComponents(url)
        let ancestors: [[String]]
        if let entryComponents {
            ancestors = entryComponents
        } else {
            ancestors = entries.map { normalizedComponents($0.url) }
            entryComponents = ancestors
        }
        return ancestors.contains { $0.count <= target.count && target.starts(with: $0) }
    }

    /// `entries` の各フォルダを揃えた構成要素(`isPathCovered`)。`entries` が変わったら捨てる。
    private var entryComponents: [[String]]?

    /// ancestorが、target自身かtargetの祖先フォルダであるかどうかを、パスの構成要素同士を
    /// 比較して判定する(単純な文字列の前方一致では、「/Users/foo」が「/Users/foobar」にも
    /// 一致してしまう誤判定が起きるため、パス区切りの単位で比較する)。
    private func isAncestor(_ ancestor: URL, of target: URL) -> Bool {
        let ancestorComponents = normalizedComponents(ancestor)
        let targetComponents = normalizedComponents(target)
        guard ancestorComponents.count <= targetComponents.count else { return false }
        return Array(targetComponents.prefix(ancestorComponents.count)) == ancestorComponents
    }

    /// 比較用にそろえたパスの構成要素。
    ///
    /// **`standardizedFileURL`だけでは足りない。** あれは先頭の`/private`を「そのパスが実在する
    /// ときにだけ」外す(`NSString.standardizingPath`の仕様)。そのため、実在する許可済み
    /// フォルダは`/var/…`に、実在しないファイル(削除された本の在処など。この判定は
    /// LibraryCleanupViewModelが**見つからない本**に対しても行う)は`/private/var/…`のまま、
    /// という食い違いが起きて、配下にあるのに「覆われていない」と判定される。
    /// macOSでは`/private`直下の`etc`/`tmp`/`var`がルート直下から同名で張られている
    /// (`/var` → `/private/var`)ので、先頭の`private`は必ず外して揃えてよい。
    ///
    /// 2026-09-06、CI(サンドボックス無し=作業フォルダが`/private/var/folders/…`)で実際に
    /// 食い違って落ちた(手元はサンドボックスのコンテナ配下で`/private`を含まないため素通り
    /// していた)。
    private func normalizedComponents(_ url: URL) -> [String] {
        var components = url.standardizedFileURL.pathComponents
        if components.count > 1, components[1] == "private" {
            components.remove(at: 1)
        }
        return components
    }

    /// 起動時とボリュームの取り付け・取り外しの知らせで、**メインを止めずに**解決し直す(2026-09-27、表示の切り替えの監査の 11)。
    ///
    /// - いま一覧にあるフォルダ(開いているもの)は解決し直さずにそのまま使う(2026-09-23 の 3 回目の監査の中 10 ―― 以前の
    ///   `reload(reusingOpenedFolders:)`)。外れたボリュームの上のものだけ閉じて一覧から外す(マウント表を読むだけ)。
    /// - まだ開いていないブックマークのうち、ネットワークボリュームの上のものは 1 件ずつ `FileIO` の上で解決し、済んだものから開いて
    ///   一覧へ足す。1 件ずつ別に待つので、応答しない共有の許可が 1 つあっても、ほかのフォルダの許可は遅れない。ローカルのものは
    ///   その場で解決する(下のループのコメント)。
    ///
    /// ■ 解決が済むまでの間
    /// そのフォルダは一覧に無い(`isPathCovered` は false)。**先に「ある」と答えてはいけない**: 許可済みの配下なのに見えない
    /// パスを「無い」と言い切る判定(BookExistenceProbe)が、スコープを開く前の `fileExists` の失敗を「消えた」と読んで保存データを
    /// 消しうる。答えが変わるのを待ちたい所は `waitForPendingResolutions(covering:)` を、やり直したい所は `accessGained` を使う。
    /// 解決している最中の FileIO の仕事(ブックマークごと。`reloadInBackground` が同じブックマークで重ねて始めないため)と、
    /// それを始めた回(`resolutionGeneration`)。
    private var inFlightResolutions: [Data: (generation: Int, task: Task<Entry?, Never>, startedAt: ContinuousClock.Instant)] = [:]

    private func reloadInBackground() {
        resolutionGeneration &+= 1
        let generation = resolutionGeneration
        pendingResolutions = [:]
        let mounts = MountTable.current()

        // 外れたボリュームの上のフォルダを閉じる(以前の同期の経路と同じ。ファイルには触らない)。
        let kept = entries.filter { !mounts.isOnAnUnmountedVolume($0.url) }
        let keptPaths = Set(kept.map(\.id))
        for (path, url) in accessedURLsByPath where !keptPaths.contains(path) {
            url.stopAccessingSecurityScopedResource()
            accessedURLsByPath.removeValue(forKey: path)
        }
        if kept.count != entries.count { entries = kept }

        let grants = fileRecords.accessGrants
        let grantPaths = Set(grants.map(\.path))
        openedPathByGrant = openedPathByGrant.filter { keptPaths.contains($0.value) && grantPaths.contains($0.key) }
        let statuses = fileRecords.statusByPath
        defer { rebuildGrants() }
        for grant in grants {
            let path = grant.path
            if openedPathByGrant[path] != nil { continue }
            if mounts.isOnAnUnmountedVolume(URL(fileURLWithPath: path, isDirectory: true)) { continue }
            if keptPaths.contains(path) {
                openedPathByGrant[path] = path
                continue
            }
            // 判定が見つからない・ゴミ箱の中と答えた許可は開かない(段 10 の決定 2・3。見つからない物の解決をアプリへ切り替えるたびに
            // メインで試さない)。まだ判定していない(起動直後)・確かめられない許可は開こうとする(決定 4)。
            if statuses[path] == .inTrash || statuses[path] == .missing { continue }
            guard let data = grant.bookmark else { continue }
            // ネットワークボリューム(MNT_LOCAL でないもの)の上のものだけを裏へ回し、ローカルのものは今までどおりその場で解決する。
            // 止まるのは応答しない共有で、ローカルの解決は数 ms。起動直後の仕事(スマートライブラリの集め直し・ファイルブラウザの
            // 最初の一覧など。どれも許可の一覧を待たずに読みに行く)が、解決の済む前に読んで空の結果を出す・保存するのを、
            // ローカルのフォルダについては今までどおり起こさない(解決の済む前は「許可なし」として扱う ―― 下の ■)。
            // パスを読めないブックマーク(壊れている等)もその場で解決を試す(以前の同期の経路と同じ)。
            guard mounts.isRemote(URL(fileURLWithPath: path, isDirectory: true)) else {
                if let url = BookmarkResolution.resolve(data) { adoptResolvedFolder(url, grant: path) }
                continue
            }
            let key = path
            // 同じブックマークの解決がまだ走っていれば、新しく始めずにその答えを待つ(2026-10-25 のリークの点検)。以前は知らせの
            // たびに前の待ちを捨てて解決し直し、応答しない共有の上の許可があると、ボリュームの着脱の知らせごとに FileIO の糸を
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
                // 待つ間に取り消された・置き換えられた許可(`add` の「配下で不要」など)は開かない(A4-F1。上の外し忘れが
                // あっても、印の無い記録でフォルダを開かない)。
                guard self.fileRecords.isAccessGrant(key) else { return self.rebuildGrants() }
                guard let entry else { return self.rebuildGrants() }
                self.adoptResolvedFolder(entry.url, grant: key, entry: entry)
            }
        }
    }

    /// `data` を FileIO の上で解決する仕事。同じブックマークの解決がまだ走っていればそれを返す(`inFlightResolutions`)。
    ///
    /// 使い回すのは始めてから `resolutionReuseWindow` までのものだけ(レビューで指摘)。それより長く戻らない解決は、止まった共有の
    /// 上で SMB の期限を待っているか、hard NFS で戻らないもの ―― 繋ぎ直した後の知らせでもそれを待ち続けると、直った共有の許可が
    /// いつまでも開かない。古いものは待たずに新しく始める(止まった糸は、多くても期限ごとに 1 本しか増えない)。
    private func backgroundResolution(of data: Data, generation: Int) -> (generation: Int, task: Task<Entry?, Never>) {
        let now = ContinuousClock.now
        if let running = inFlightResolutions[data], now - running.startedAt < Self.resolutionReuseWindow {
            return (running.generation, running.task)
        }
        // 起動時・ボリュームの知らせで裏で解決するので、繋ぎに行かない(BookmarkResolution)。
        // 名前(Entry.displayName)も同じ糸の上で求める(ネットワークの上では問い合わせない ―― Entry のコメント)。
        let task = Task<Entry?, Never> { await FileIO.perform { BookmarkResolution.resolve(data).map { Entry(url: $0) } } }
        inFlightResolutions[data] = (generation, task, now)
        return (generation, task)
    }

    /// 走っている解決を使い回す長さ(`backgroundResolution`)。SMB が応答しない共有で返るまでの期限(約 30 秒)に合わせる。
    static let resolutionReuseWindow: Duration = .seconds(30)

    private func finishBackgroundResolution(of data: Data, _ task: Task<Entry?, Never>) {
        if inFlightResolutions[data]?.task == task { inFlightResolutions[data] = nil }
    }

    /// 解決したフォルダを開いて一覧へ足す。**解決した先がゴミ箱の中なら開かない**(段 10 の決定 2。ブックマークはゴミ箱の中まで
    /// 付いていくので、起動直後 ―― 判定の答えがまだ無い間 ―― はここで止める。パスの綴りだけで見る)。
    private func adoptResolvedFolder(_ url: URL, grant: String, entry: Entry? = nil, announcesGain: Bool = true) {
        let path = url.path
        guard !FileIdentityChecks.isInTrash(path: path) else { return rebuildGrants() }
        openedPathByGrant[grant] = path
        // 別のブックマーク(同じフォルダを指す古いもの)が先に足していれば、一覧はそのまま(状態だけ作り直す)。
        guard !entries.contains(where: { $0.id == path }) else { return rebuildGrants() }
        if accessedURLsByPath[path] == nil, url.startAccessingSecurityScopedResource() {
            accessedURLsByPath[path] = url
        }
        entries = (entries + [entry ?? Entry(url: url)]).sorted { $0.url.path < $1.url.path }
        if announcesGain { accessGained.send() }
    }

    /// 裏の解決がまだ済んでいない許可のうち、`url` を覆いうるもの(`url` の祖先を指すもの)を待つ。
    /// 無ければすぐ戻る。**解決は止められない**(応答しない共有では SMB のタイムアウトまで戻らない)ので、利用者の操作の
    /// 途中で待つ所は `FileIO.withDeadline` で包むこと。
    ///
    /// 起動直後に「同じフォルダの本」を開こうとした・フォルダの許可を確かめた、というときに、裏の解決がまだ済んでいない
    /// だけのフォルダを「許可が無い」としてパネルを出さないために使う(AppState.ensureAccess)。
    func waitForPendingResolutions(covering url: URL) async {
        let tasks = pendingResolutions.filter { key, _ in
            isAncestor(URL(fileURLWithPath: key, isDirectory: true), of: url)
        }.map(\.value)
        for task in tasks { await task.value }
    }

    /// 裏の解決がすべて済むまで待つ(起動時の掃除など、許可の一覧を材料にする裏の仕事の前に。AppStores)。
    /// 上と同じく、応答しない共有があると長く戻らないので、期限で包むこと。
    func waitForPendingResolutions() async {
        for task in Array(pendingResolutions.values) { await task.value }
    }
}
