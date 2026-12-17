import Foundation
import Combine
import AppKit

/// 「最近開いたファイルを開く」メニュー、およびサイドパネルの「履歴」モード用に、開いたことの
/// あるフォルダ/アーカイブの履歴を新しい順で保持する。保持件数は環境設定「一般」タブの
/// 「履歴の保存件数」(AppPreferences.recentFilesLimit、既定30件)に従う。
///
/// サンドボックス環境では単なるファイルパスの文字列を保存しても、次回アプリを起動したときに
/// そのURLへアクセスする権限がない(ユーザーが選んだファイルという証跡が失われる)。
/// そのため「セキュリティスコープ付きブックマーク」(bookmarkData)を持ち、開くときにブックマークからURLを解決してアクセス許可を得る。
/// **ブックマークは項目ごとの記録(窓口 C の `ItemRecords`、札 `.history`)に置く**(2026-12-13。以前はこのストアが UserDefaults に
/// 自分の写しを持っていた ―― 同じ本の手がかりを機能ごとに持たない。docs/plans/identity-complete-plan-2026-12-13.md)。
/// **行は行の窓口の表 `RecentBookRow`**(2026-12-16、DB 段 11。以前は UserDefaults の `recentBookEntries` に JSON で持ち、
/// 本が移ったら自分でパスを付け替えていた ―― 今は `BookRecordRelocator.apply` が窓口の `rekeyBooks` で付け替え、付け替えの知らせ
/// `BookRelocationNotice` で一覧を作り直す)。以前の置き場からの移し替えは `BookListMigration`。
///
/// 【重要】ブックマークの解決(URL(resolvingBookmarkData:))は極めて重い。対象が未接続の外付け/
/// ネットワークボリュームを指していると、解決だけでボリュームの探索を試みて秒単位ブロックしうる。
/// そのためこのストアは、一覧の表示に必要な情報(パス・フォルダかどうか)を解決結果とは別に
/// キャッシュして永続化し、次の形にしている:
///   ・一覧の表示(メニュー・ウェルカム画面・サイドパネル)ではブックマークを一切解決しない
///   ・解決を行うのは、ユーザーが実際にその項目を選んで開くとき(resolveForOpening(_:))だけ
///   ・一覧の再検証は、メニューを開いたときではなく「古くなっている可能性が生まれたとき」
///     (アプリがアクティブになった/ボリュームがマウント・アンマウントされた)に非同期で行う
///
/// バグ修正(ユーザー報告): 以前はメニューが開かれる直前(NSMenu.didBeginTrackingNotification)に
/// 全件を同期で解決・存在確認していた。メニューバーの追跡開始と同じタイミングでメインスレッドを
/// 止めると、AppKitのメニュー更新・検証パスが間に合わず、未完成のメニューがそのまま表示される:
///   ・「ウインドウ」メニューからAppKitが動的に差し込む標準項目(画面全体に表示/中央に配置/
///     移動とサイズ変更/フルスクリーンのタイル表示など)が丸ごと欠ける
///   ・「編集」メニューではカット/コピー/ペーストが検証前の「有効」のまま表示され、欠けた項目
///     ぶん狭い幅で測られるため、自前の項目名が中央省略される
/// メニューバーを直接クリックしたときだけ再現し、別のメニューを開いた状態からカーソルを移動した
/// 場合は再現しない(その時点では最初のメニューで既に1回走り終えており、ファイルシステムの
/// キャッシュも温まっているため間に合う)ことが、原因特定の決め手になった。
@MainActor
final class RecentFilesStore: ObservableObject {
    /// 履歴1件分。一覧の表示に必要な情報はすべてここに入っており、表示のためにブックマークを
    /// 解決する必要はない。実際に開くときだけresolveForOpening(_:)でURLを解決する。
    struct Entry: Identifiable, Hashable, Sendable {
        /// 最後に検証した時点でのパス。表示・重複判定・「今開いている本」との照合に使う。
        let path: String
        /// フォルダかどうか。アイコンの出し分けに使う(記録時・再検証時にキャッシュ済み)。
        let isDirectory: Bool

        var id: String { path }
        var displayName: String {
            // フォルダの本の名前の「.」を拡張子と取り違えない(BookFileName)。
            isDirectory ? (path as NSString).lastPathComponent : BookFileName.displayName(forBookID: path)
        }
        /// 表示専用のURL(ファイル名・拡張子の取り出し用)。セキュリティスコープが付いていない
        /// ため、これを使って本を開いてはいけない(開くときは必ずresolveForOpening(_:)を通す)。
        var displayURL: URL { URL(fileURLWithPath: path, isDirectory: isDirectory) }
    }

    @Published private(set) var entries: [Entry] = []

    /// 履歴として保持する件数。環境設定の値(AppPreferences.recentFilesLimit)をUserDefaultsから
    /// 直接読む(このストアはAppPreferencesを参照しない。理由はAppPreferences.recentFilesLimitの
    /// コメント参照)。設定される前・不正な値の場合は既定値へフォールバックし、範囲外の値は
    /// 丸めておく。
    private var maxCount: Int {
        // AppPreferences の読み方と同じ関数で収める(2026-10-04 の監査 ST-13 ―― 以前の `min(max(…))` は NaN を素通しし、
        // `Int(.nan)` でトラップしえた)。
        Int(AppPreferences.storedDouble(
            defaults.value(forKey: AppPreferences.recentFilesLimitDefaultsKey),
            default: AppPreferences.defaultRecentFilesLimit, range: AppPreferences.recentFilesLimitRange
        ))
    }

    /// 環境設定で保持件数が変更されたときに、その場で切り詰めるための監視トークン。
    private var limitChangeObserver: NSObjectProtocol?
    /// アプリがアクティブになったときに再検証するための監視トークン。
    private var activationObserver: NSObjectProtocol?
    /// ボリュームのマウント/アンマウントで再検証するための監視トークン(NSWorkspaceの通知)。
    private var volumeObservers: [NSObjectProtocol] = []
    /// 付け替え(`BookRecordRelocator` が窓口で行を付け替えた後の知らせ)で一覧を作り直すための監視トークン。
    private var relocationObserver: NSObjectProtocol?
    /// 非同期の再検証(scheduleRefresh)が実行中かどうか。前回が終わらないうちに何本も
    /// 走らせないよう間引く。
    private var isRefreshing = false
    /// 再検証の実行中に、次の再検証の要求が来たかどうか。要求を捨てずに1回ぶんだけ覚えておき、
    /// 実行中のものが終わってから走らせる(scheduleRefresh/finishRefresh参照)。
    private var needsAnotherRefresh = false

    /// 保持件数の設定を読む所。通常はアプリの `SavedSettings.app` で、テストだけが専用の suite を
    /// 渡す(`AppPreferences.defaults` と同じ理由)。
    private let defaults: SavedSettings
    /// ブックマークの置き場所(窓口 C)。
    private let records: ItemRecords
    /// 行の置き場所(行の窓口。記録と同じ窓口)。
    private var rows: Records { records.records }

    /// - Parameter defaults: 保持件数の設定を読む所。既定は実際のアプリの保存先(`.standard`)。
    /// - Parameter records: ブックマークと行の置き場所(アプリでは共用の窓口の記録。テストは自分のストアのもの)。
    init(defaults: SavedSettings = .app, records: ItemRecords) {
        self.defaults = defaults
        self.records = records
        // 起動時は行から即座に一覧を作る(ここではファイルアクセスを一切行わない)。
        publish(stored())
        // 実体の確認は起動直後に一度だけ、非同期で行う。
        scheduleRefresh()

        // 保持件数を減らしたときに、次に本を開くまで古い履歴が残り続けないよう、その場で
        // 切り詰める。これはキャッシュを切るだけなのでファイルアクセスは発生しない。
        // queue: .mainにより実行時には必ずMainActor上で呼ばれるが、クロージャ自体の型は
        // 静的にMainActor隔離だと分からないため、MainActor.assumeIsolatedで明示する
        // (ViewerViewModel.swiftの同種のコメント参照。Task {
        // @MainActor in ... }で包むとselfのキャプチャに関する別の警告/エラーになる)。
        limitChangeObserver = NotificationCenter.default.addObserver(
            forName: .recentFilesLimitDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyLimit()
            }
        }

        // 再検証のきっかけ。以前はメニューを開くたびに行っていたが、それがメニュー描画を
        // 止める原因だった(型のコメント参照)。代わりに、一覧が古くなっている可能性が
        // 生まれたタイミングだけを拾う。
        //   ・アプリがアクティブになったとき: 裏でFinderから削除・移動・リネームされた場合
        //   ・ボリュームのマウント/アンマウント: 外付け・ネットワークドライブの抜き差し
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleRefresh()
            }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        volumeObservers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleRefresh()
                }
            }
        }
        // 本が移った(窓口が行を付け替えた後の知らせ)。一覧のパスを今の行から作り直す。
        relocationObserver = NotificationCenter.default.addObserver(
            forName: .booksDidRelocate, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.publish(self.stored())
            }
        }
    }

    /// 予防: このストアはアプリ全体で1つ(QooViewerAppの@StateObject)で、実際にはアプリ終了まで
    /// 解放されないため現状これが呼ばれることは無い。ただし購読を登録したまま解除しない形を
    /// 残しておくと、将来ライフサイクルが変わったときに(NotificationCenterがクロージャを
    /// 強参照し続けるため)そのままリークになる。BookmarkStore.deinitと同じ形で対にしておく。
    deinit {
        if let limitChangeObserver {
            NotificationCenter.default.removeObserver(limitChangeObserver)
        }
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        if let relocationObserver {
            NotificationCenter.default.removeObserver(relocationObserver)
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in volumeObservers {
            workspaceCenter.removeObserver(observer)
        }
    }

    // MARK: - 記録・取り出し

    /// 本を開くのに成功したときに呼ぶ。履歴の先頭に追加し、同じファイルの重複は取り除く。**ブックマークを作る・種別を問い合わせる
    /// 部分はメインの外で**行う(2026-09-27、表示の切り替えの監査の 11。同期でメインのまま作っていた `record(url:)` は、呼び出し元が
    /// 無くなっていたので 2026-10-11 の規約監査で外した)。本を開き終えた直後(AppState の読み込み完了の反映)はこちらを使う ―― 以前はそこでメインのまま作っていて、
    /// 遅い・眠っているボリュームの本では、開き終えた瞬間に目に見えて止まった。
    ///
    /// 履歴への書き込み(読み込み・保存・一覧の作り直し)はメインで行う(ほかの変更 ―― 削除・再検証の反映 ―― と同じ場所で
    /// 順に行うため。量は保持件数ぶんの小さな JSON)。**頼まれた順に書く**: 続けて 2 冊開いたとき、後の本が先頭に来るように、
    /// 前の記録の終わりを待ってから書く(`pendingRecord`)。戻り値はテストが終わりを待つためのもの。
    /// - Parameter recording: `.discarded`(シークレットウインドウ・記録を残さない本・シークレットフォルダの本)なら何もしない
    ///   (行の書き換えも、ブックマークを作れなかった本の行を消すこともしない)。
    @discardableResult
    func recordInBackground(url: URL, recording: Recording) -> Task<Void, Never> {
        guard recording == .kept else { return Task {} }
        let previous = pendingRecord
        let task = Task { @MainActor [weak self] in
            let prepared = await FileSystem.run { _ in Self.prepareRecord(url: url) }
            await previous?.value
            self?.insert(url: url, prepared: prepared, recording: recording)
        }
        pendingRecord = task
        return task
    }

    /// 最後に頼まれた `recordInBackground` の仕事(次の記録はこれの後に書く)。
    private var pendingRecord: Task<Void, Never>?

    /// 頼まれた記録がすべて書き終わるまで待つ。**テストのための口**(本を開き終えた直後に履歴を確かめるテストが、裏で書いている
    /// 記録を待つ)。通常の経路からは呼ばない。
    func waitForPendingRecords() async {
        while let task = pendingRecord {
            await task.value
            if pendingRecord == task { return }
        }
    }

    /// 記録 1 件ぶんのファイルへの問い合わせ(手がかりの作成 ―― 記録の共通の手順 `BookRowAnchors.probeRequiringBookmark` ―― と種別)。
    /// **ブロッキングする**。ブックマークを作れなければ記録しない(以前どおり)。
    private nonisolated static func prepareRecord(url: URL) -> (anchors: BookRowAnchors, isDirectory: Bool)? {
        guard let anchors = try? BookRowAnchors.probeRequiringBookmark(url) else { return nil }
        // isDirectoryはアイコンの出し分けにしか使わないが、URLの末尾スラッシュの有無に
        // 頼ると渡され方によって揺れるため、ここで1回だけ実体に問い合わせて確定させる。
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
            ?? url.hasDirectoryPath
        return (anchors, isDirectory)
    }

    private func insert(url: URL, prepared: (anchors: BookRowAnchors, isDirectory: Bool)?, recording: Recording) {
        if let prepared {
            // いま開いた本のブックマークがいちばん新しいので、記録のものを置き換える(窓口が札 `.history` で登録する)。同じ本の行は
            // 窓口が書き換えて 1 行に保つ(開いた時刻が新しくなるので先頭へ上がる)。
            rows.insert(
                RecentBookRow(bookID: url.path, openedAt: Date(), isDirectory: prepared.isDirectory), anchors: prepared.anchors,
                recording: recording
            )
        } else {
            rows.delete(rows.rows(RecentBookRow.self, bookID: url.path).map(\.id))
        }
        trimToLimit()
        publish(stored())
    }

    /// 履歴の項目を実際に開くためのURLを解決する。**ここでだけ**セキュリティスコープ付き
    /// ブックマークの解決(重いディスクI/O)を行う。一覧の表示からは絶対に呼ばないこと。
    ///
    /// 実体が失われている場合は、その項目を履歴から取り除いて失敗(理由つき)を返す。以前はメニューを
    /// 開くたびに全件の存在確認を行っていたが、その確認こそがメニュー描画を止める原因だった
    /// ため、「実際に開こうとして初めて分かる」形に変えている。ここで確認するのは選ばれた
    /// 1件だけなので、メニュー描画を止めることはない。
    ///
    /// バグ修正: 当初はブックマークの**解決に失敗した場合**だけ取り除いていたが、それでは
    /// 削除済みのファイルが履歴に残り続けた。revalidate(_:)のコメントにもあるとおり、
    /// ブックマークの解決自体は対象が削除されていても成功する場合があるためで、
    /// 「解決はできる → 開こうとして失敗 → 履歴には残ったまま」という状態になっていた。
    /// 解決に加えて実際の存在確認まで行い、どちらで落ちても取り除く。
    ///
    /// 繋がっていないボリュームの本は取り除かない(開けないだけで、繋げばまた開ける。2026-09-22 の監査)。ゴミ箱の中まで追った
    /// ものは「無い」として取り除く(ItemStatus.isInTrash と同じ決まり)。
    ///
    /// 開けなかったときは**理由を返す**(2026-10-04 の監査 SP-7 = M-4・H-6)。以前は nil だけを返し、4 つの入口(サイドパネルの履歴・
    /// ホームの履歴の吹き出し・旧ウェルカム画面・ファイル ▸ 最近使った項目)がどれも `guard let … else { return }` で黙っていた ――
    /// 外したボリュームの本は何度押しても何も起きず、消えた本は行が黙って一覧から消えた。知らせは入口ごとに書かず、
    /// `resolveForOpening(_:reportingTo:then:)` が 1 か所で出す。
    ///
    /// **解決と存在の確かめは `FileSystem` の上で、期限つき**(2026-10-04 の監査 §2-4・決定 18「ブロッキング I/O をメインで同期にしない」)。
    /// 段 6 で理由を返す形にした後も、ここはメインで同期に解決していたので、眠っている共有の本を履歴から開くとその間アプリごと止まった。
    /// 期限(`CollectionItemOpenProbe.limit`。利用者が自分で開いた本なので、眠っていた共有へ繋ぎに行く時間は待つ)を過ぎたら、
    /// 行は残して `.timedOut`(無いとは言い切れない)。
    func resolveForOpening(_ entry: Entry) async -> Result<URL, OpenFailure> {
        let result = await probeForOpening(entry)
        removeIfGone(entry, after: result)
        return result
    }

    /// `resolveForOpening(_:)` の確かめだけ(行は取り除かない)。取り除くのは、待った後で開くと決まってから(`removeIfGone`)
    /// ―― 待つ間に別の本を頼んだので結果を捨てるときに、行だけが知らせなしで消えないように(2026-10-04 のレビューの R8a-3)。
    private func probeForOpening(_ entry: Entry) async -> Result<URL, OpenFailure> {
        // 繋がっていないボリュームは、マウントの一覧だけで分かるので I/O の前に答える(期限を待たせない)。
        if MountTable.current().isOnAnUnmountedVolume(URL(fileURLWithPath: entry.path, isDirectory: false)) {
            return .failure(.volumeNotConnected)
        }
        // 記録にブックマークが無ければ、記録したパスだけで見る(裏の確かめ `revalidate` と同じ材料。2026-12-13 のレビューの H1b ――
        // 以前は確かめずに「無い」として行を消し、裏の確かめが残した行が開くと消えた)。
        let anchors = await records.anchors(for: entry.path)
        let bookmark = anchors?.bookmarkData
        let volumeUUID = anchors?.fileNodeIdentifier?.volumeUUID
        let recordedPath = entry.path
        do {
            return try await FileSystem.withDeadline(CollectionItemOpenProbe.limit) {
                await FileSystem.run { _ in Self.probeForOpening(bookmark, recordedPath: recordedPath, volumeUUID: volumeUUID) }
            }
        } catch {
            return .failure(.timedOut)
        }
    }

    /// 消えた・ゴミ箱の中の本の行を取り除く(`OpenFailure.removesEntry`)。
    private func removeIfGone(_ entry: Entry, after result: Result<URL, OpenFailure>) {
        if case .failure(let failure) = result, failure.removesEntry { remove(entry) }
    }

    /// 開く前の確かめの本体(窓口 C の `ItemStatus.judge`。**ブロッキングする**ので FileSystem の上で)を、履歴の扱いへ写す。
    ///
    /// 「無い」(行を取り除く)と言うのは、OS がその名前のものは無いと答えたとき・許可が無くて見えないとき・ブックマークが使えないとき
    /// (以前どおり)。応答しない・読めない(ETIMEDOUT・EIO など)だけは「応答しません」で行を残す ―― 以前は解決の失敗も `fileExists` の
    /// false も理由を見ずに「無い」とし、マウントが残ったまま応答しない共有の本は約 30 秒後に「見つかりません」になって**履歴の行が
    /// 消えた**(2026-10-06 の応答性の点検 R2-3)。許可の無さを「応答しません」にすると、消した本の行がいつまでも残る(コードレビュー)。
    /// 記録したボリュームが繋がっていなければ「ボリュームが繋がっていません」(行は残す。2026-12-13 のレビューの M3)。
    nonisolated private static func probeForOpening(
        _ bookmark: Data?, recordedPath: String, volumeUUID: String?
    ) -> Result<URL, OpenFailure> {
        let status = ItemStatus.judge(
            .init(recordedPath: recordedPath.isEmpty ? nil : recordedPath, bookmark: bookmark, volumeUUID: volumeUUID),
            volumes: .current())
        switch status {
        case .present(let url): return .success(url)
        case .inTrash: return .failure(.inTrash)
        case .volumeNotConnected: return .failure(.volumeNotConnected)
        case .absent, .noPermission, .undetermined: return .failure(.missing)
        case .notResponding: return .failure(.timedOut)
        }
    }

    /// 履歴の項目を開けなかった理由(`resolveForOpening(_:)`)。
    enum OpenFailure: Error, Equatable {
        /// その本があったボリュームが繋がっていない。行は残す(繋げばまた開ける)。
        case volumeNotConnected
        /// ゴミ箱の中まで追った(`ItemStatus.isInTrash`)。行は取り除いた。
        case inTrash
        /// 解決できない・実体が無い。移動と削除は区別できないので、どちらとも言わない(コレクションの「本が見つかりません」と同じ)。
        /// 行は取り除いた。
        case missing
        /// 期限までに確かめが返ってこなかった(応答しない共有)。無いとは言い切れないので行は残す。
        case timedOut

        /// 行を取り除く理由か(上の各 case の説明)。
        var removesEntry: Bool {
            switch self {
            case .inTrash, .missing: true
            case .volumeNotConnected, .timedOut: false
            }
        }

        /// 知らせの文。`name` は履歴に出ていた名前(`Entry.displayName`)。行を取り除いたものは、そう書く ―― 一覧から黙って消えると
        /// 「押したら消えた」としか見えない。
        func message(name: String, locale: Locale) -> String {
            switch self {
            case .volumeNotConnected:
                String(format: String(
                    localized: "The volume for “%@” can’t be found.", language: locale
                ), name)
            case .inTrash:
                String(format: String(
                    localized: "“%@” can’t be opened because it’s in the Trash.", language: locale
                ), name)
            case .missing:
                String(format: String(
                    localized: "“%@” can’t be found.", language: locale
                ), name)
            case .timedOut:
                String(format: String(
                    localized: "The location of “%@” isn’t responding.", language: locale
                ), name)
            }
        }
    }

    /// 履歴の項目を開くための解決と、開けなかったときの知らせ(SP-7)。4 つの入口はすべてこれ(か下の `reportingTo:` 版)を通す。
    /// 解決はメインの外(`resolveForOpening(_:)`)なので、開けたら `body` を呼ぶ形(2026-10-04 の監査 §2-4)。
    ///
    /// - Parameter report: 知らせの文を受け取る口。ふつうはその窓のビューア・ホームの下のトースト(`AppState.postViewerNotice`。
    ///   ドロップで開かなかったものと同じ口)。nil(知らせる先の窓が無い ―― メニューバーの「最近使った項目」で本の窓が 1 枚も無い)
    ///   ならアラートにする。鳴らすだけでは理由が分からない。
    /// - Parameter stillWanted: 待った後に確かめ直すこと(その間に同じ窓で別の本が頼まれていたら開かない。false なら知らせもせず、
    ///   消えた本の行も取り除かない ―― 取り除くなら知らせる約束なので、次に押したときに取り除いて知らせる。2026-10-04 のレビューの
    ///   R8a-3。以前は確かめの中で取り除いていて、待つ間に別の本を開くと行だけが知らせなしで消えた)。
    /// - Returns: 解決の Task(テストのための口)。
    @discardableResult
    func resolveForOpening(
        _ entry: Entry, locale: Locale, report: ((String) -> Void)?,
        stillWanted: @escaping @MainActor () -> Bool = { true },
        then body: @escaping @MainActor (URL) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor [self] in
            let result = await probeForOpening(entry)
            guard stillWanted() else { return }
            removeIfGone(entry, after: result)
            switch result {
            case .success(let url):
                body(url)
            case .failure(let failure):
                let message = failure.message(name: entry.displayName, locale: locale)
                if let report {
                    // トーストでは名前を「」で括る(文はアラートと共通で “…”。docs/09 の括りの決まり ―― 2026-10-24 の実機確認で
                    // トーストに “履歴C” と出ていた)。
                    report(message.quotedForToast(locale: locale))
                } else {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = String(localized: "The book couldn’t be opened.", language: locale)
                    alert.informativeText = message
                    alert.addButton(withTitle: String(localized: "OK", language: locale))
                    _ = await WindowSheet.run(alert)
                }
            }
        }
    }

    /// `resolveForOpening(_:locale:report:stillWanted:then:)` の、知らせを `appState` の窓へ出す版。
    ///
    /// - Parameter replacesBook: 開けたら `appState` の窓の本を置き換える(その窓で開く)か。置き換えるなら、待ち始めるここでその窓の
    ///   開く意図を進め(`AppState.beginOpenIntent`)、待つ間にその窓で別の本が頼まれていたら開かない(後から頼んだ方が勝つ。
    ///   コレクションの本の確かめと同じ。監査 SP-10・2026-10-04 のレビューの R6-1)。意図は `body` へ渡すので、開くときに
    ///   `AppState.open(url:intent:)` へそのまま渡す。新しいタブ・ウインドウへ開くなら(false)意図を進めず照合もしない(その窓の
    ///   本と競わない)。
    @discardableResult
    func resolveForOpening(
        _ entry: Entry, reportingTo appState: AppState?, replacesBook: Bool,
        then body: @escaping @MainActor (URL, AppState.OpenIntent?) -> Void
    ) -> Task<Void, Never> {
        let intent = replacesBook ? appState?.beginOpenIntent() : nil
        // 確かめの間は窓の札を出す(2026-10-06 の応答性の点検 R2。以前は最長 45 秒、何も出ず、吹き出しは押した瞬間に閉じていた)。
        // 札の「中止」で打ち切られたら、新しいタブ・ウインドウへ開くものも結果を捨てる(置き換えるものは開く意図で捨てる)。
        let wait = appState?.beginOpenWait(intent: intent)
        let task = resolveForOpening(
            entry, locale: appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale,
            report: appState.map { appState in { appState.postViewerNotice($0) } },
            stillWanted: { [weak appState] in
                // 窓が閉じた(appState が無い)ときは打ち切らない ―― 新しいタブ・ウインドウへ開く頼みは、頼んだ窓が無くても開く。
                if let wait, appState?.isOpenWaitCancelled(wait) == true { return false }
                guard let intent else { return true }
                return appState?.isStillWanted(intent) == true
            },
            then: { url in body(url, intent) }
        )
        if let appState, let wait {
            Task { @MainActor [weak appState] in
                await task.value
                appState?.endOpenWait(wait)
            }
        }
        return task
    }

    /// 履歴をすべて消去する(ユーザー要望)。
    ///
    /// 呼び出し元は3箇所 ―― メニューバー「最近開いたファイル」の末尾、サイドパネルの
    /// 履歴モードのゴミ箱ボタン、環境設定「リセット」画面。
    ///
    /// 記録(`ItemRecords`)のブックマークは、ほかの札の記録と同じく次の起動の `keep` で外れる(取り消しが当てにできるように)。
    func removeAll() {
        // 判定は`entries`ではなく行で行う(`entries` が空でも行が残っていると、「すべて削除」したはずの履歴が次回起動時に復活する)。
        let ids = rows.all(RecentBookRow.self).map(\.id)
        guard !ids.isEmpty else { return }
        rows.delete(ids)
        publish([])
    }

    /// 指定の項目を履歴から取り除く。ファイルの実体には一切触れない。
    ///
    /// 呼び出し元は2種類 ―― 内部からはresolveForOpening(_:)(実体が失われていた項目の掃除)、
    /// ユーザー操作としてはサイドパネル「履歴」モードの行とウェルカム画面の「最近開いた
    /// ファイル」の右クリックメニュー(ユーザー要望: 「すべて消去」しかなく、見られたくない
    /// 1件だけを消せなかった)。
    ///
    /// 照合は**パスで**行う(行は本ごとに 1 行 ―― 窓口が保つ)。
    func remove(_ entry: Entry) {
        remove([entry])
    }

    /// 複数の項目をまとめて履歴から取り除く。照合の考え方は上のremove(_:)と同じ。
    ///
    /// 「履歴の項目を削除」ウインドウ(HistoryCleanupWindow)のチェックボックスによる一括削除用。
    /// remove(_:)を選択件数ぶん呼ぶと、1件ごとに読み込み・保存・一覧の作り直しが走る
    /// (LibraryCleanupViewModel.deleteReadingStates(forBookIDs:)がまとめて受け取るのと同じ理由)。
    /// 保存と再表示は最後に1回だけにする。
    func remove(_ entries: [Entry]) {
        let paths = Set(entries.map(\.path).filter { !$0.isEmpty })
        guard !paths.isEmpty else { return }
        let ids = rows.all(RecentBookRow.self).filter { paths.contains($0.row.bookID) }.map(\.id)
        guard !ids.isEmpty else { return }
        rows.delete(ids)
        publish(stored())
    }

    // MARK: - 取り消せる削除(2026-09-27、監査 34。DataUndoStack)

    /// 取り消しのための控え。**消した行そのもの**を持つ(開いた時刻を持つので、戻すと元の位置へ並ぶ)。
    struct RemovalRecord {
        /// 消した行と、消す前の一覧での位置(戻すときにその位置へ入れる ―― 段 11 より前と同じ)。
        fileprivate let removed: [(index: Int, row: RecentBookRow)]
    }

    /// `remove(_:)` と同じく消し、消した行を返す(何も消えなければ nil)。
    func removeRecording(_ entries: [Entry]) -> RemovalRecord? {
        guard !entries.isEmpty else { return nil }
        let paths = Set(entries.map(\.path).filter { !$0.isEmpty })
        return removeRecording { paths.contains($0.bookID) }
    }

    /// `removeAll()` と同じく全部消し、消した行を返す。
    func removeAllRecording() -> RemovalRecord? {
        let record = removeRecording { _ in true }
        publish([])
        return record
    }

    private func removeRecording(where shouldRemove: (RecentBookRow) -> Bool) -> RemovalRecord? {
        let ordered = rows.all(RecentBookRow.self).sorted { $0.row.openedAt > $1.row.openedAt }
        let removed = ordered.enumerated().filter { shouldRemove($0.element.row) }
        guard !removed.isEmpty else { return nil }
        rows.delete(removed.map(\.element.id))
        publish(stored())
        return RemovalRecord(removed: removed.map { ($0.offset, $0.element.row) })
    }

    /// 控えた行を戻す。**消した後に同じ本を開き直していれば(同じパスの行が今ある)、その行は戻さない** ―― 新しいほうが正しい位置
    /// (先頭)にある。戻した結果が保持件数を超えたら、`recordInBackground(url:)` と同じく古いほうを落とす。記録のブックマークは起動の
    /// `keep` まで残っている(札だけ付け直す)。
    /// 戻す位置は消す前の一覧の位置(並びは開いた時刻なので、その位置の前後の行の間の時刻にする)。
    func restore(_ record: RemovalRecord) {
        var list = stored()
        let present = Set(list.map(\.bookID))
        let toInsert = record.removed.filter { !present.contains($0.row.bookID) }.sorted { $0.index < $1.index }
        guard !toInsert.isEmpty else { return }
        var restored: [RecentBookRow] = []
        for (index, removed) in toInsert {
            let position = min(index, list.count)
            let newer = position > 0 ? list[position - 1].openedAt : nil
            let older = position < list.count ? list[position].openedAt : nil
            var row = removed
            switch (newer, older) {
            case let (newer?, older?): row.openedAt = older.addingTimeInterval(newer.timeIntervalSince(older) / 2)
            case let (newer?, nil): row.openedAt = newer.addingTimeInterval(-1)
            case let (nil, older?): row.openedAt = older.addingTimeInterval(1)
            case (nil, nil): break
            }
            list.insert(row, at: position)
            restored.append(row)
        }
        // 取り消しの戻しは利用者が消したものを戻す操作なので、シークレットフォルダの本でも戻す(計画の表 1 の 5 の唯一の例外)。
        rows.insert(restored, anchors: [:], recording: .kept)
        trimToLimit()
        publish(stored())
    }

    /// もう一度消す(やり直し)。
    func reapply(_ record: RemovalRecord) {
        let paths = Set(record.removed.map(\.row.bookID))
        _ = removeRecording { paths.contains($0.bookID) }
    }

    // MARK: - 行

    /// 行を新しい順に。
    private func stored() -> [RecentBookRow] {
        rows.all(RecentBookRow.self).map(\.row).sorted { $0.openedAt > $1.openedAt }
    }

    /// 保持件数を超えた古い行を消す。
    private func trimToLimit() {
        let all = rows.all(RecentBookRow.self).sorted { $0.row.openedAt > $1.row.openedAt }
        guard all.count > maxCount else { return }
        rows.delete(all.dropFirst(maxCount).map(\.id))
    }

    /// 履歴の行のパス(起動の準備で `ItemRecords.keep` へ渡す ―― 札 `.history` の鍵はこれで全部)。
    var recordedPaths: Set<String> {
        Set(rows.all(RecentBookRow.self).map(\.row.bookID))
    }

    /// 行から@Publishedの一覧を作る。ファイルアクセスは行わない(行は本ごとに 1 行なので、パスは重ならない)。
    private func publish(_ stored: [RecentBookRow]) {
        let newEntries = stored.map { Entry(path: $0.bookID, isDirectory: $0.isDirectory) }
        // バグ修正(ユーザー報告): @Publishedは値が同じでも代入のたびにobjectWillChangeを
        // 発火する。メニューバーが開かれている最中に発火すると、SwiftUIがメニューバーを
        // 組み立て直してAppKitのメニュー更新と競合するため、中身が変わったときだけ代入する。
        //
        // さらに、中身が実際に変わる場合は**メニューバーのメニューが開いている間は保留する**。
        // この一覧は「最近開いたファイル」メニューの項目数そのもの(「(なし)」1項目 ↔ N項目)に
        // なるうえ、本を開き終えた瞬間(recordInBackground(url:))やボリュームのマウント(scheduleRefresh())と
        // いった、ユーザーのメニュー操作とは無関係なタイミングで変わる。開いている最中に
        // 項目数が変わるとmacOS 26ではメニューの再構築でアプリが落ちる
        // (詳細はMenuBarMenuGateの型コメント参照)。
        guard newEntries != entries else { return }
        MenuBarMenuGate.shared.run("RecentFilesStore.entries") { [weak self] in
            guard let self, newEntries != self.entries else { return }
            self.entries = newEntries
        }
    }

    /// 保持件数が減らされたときの切り詰め。キャッシュを切るだけでファイルアクセスは不要。
    private func applyLimit() {
        guard rows.all(RecentBookRow.self).count > maxCount else { return }
        trimToLimit()
        publish(stored())
    }

    // MARK: - 再検証(非同期)

    /// 実体の存在確認とパスのキャッシュ更新を非同期に予約する。重い部分(revalidate)だけを
    /// メインアクターの外で走らせ、一覧への反映はメインアクターへ戻してから行う。
    func scheduleRefresh() {
        guard !isRefreshing else {
            // 走行中に来た要求は捨てずに覚えておき、完了後にもう一度走らせる。
            // 以前はここで単に捨てていたため、再検証の最中に外付けドライブをマウントすると、
            // 次にアプリがアクティブになるまで一覧が古いままだった。
            needsAnotherRefresh = true
            return
        }
        isRefreshing = true
        let snapshot = stored()
        guard !snapshot.isEmpty else {
            isRefreshing = false
            return
        }
        // 確かめの材料のブックマーク(記録から 1 回の問い合わせ)。
        let known = records.anchorsNow(for: snapshot.map(\.bookID))
        let material = snapshot.map {
            Probe(path: $0.bookID, isDirectory: $0.isDirectory, bookmark: known[$0.bookID]?.bookmarkData,
                  volumeUUID: known[$0.bookID]?.fileNodeIdentifier?.volumeUUID)
        }
        // [weak self]で受けたselfを、awaitをまたぐ前にguard letで強参照へ変換しておく
        // (そのまま参照するとSwift 6の並行性チェックで「Reference to captured var 'self' in
        // concurrently-executing code」になる。QooViewerApp.swiftの
        // applicationDidFinishLaunchingにある同種のコメント参照)。
        //
        // 解決と stat は FileSystem の上で(CLAUDE.md の FileSystem の約束。2026-10-05 の効率の監査 ―― 以前は Task.detached で、応答しない
        // 共有の上の履歴があると、アクティブ化・着脱のたびに協調スレッドを 1 本塞いだ)。
        Task { [weak self] in
            let refreshed = await FileSystem.run(urgency: .soon) { _ in Self.revalidate(material) }
            guard let self else { return }
            self.finishRefresh(refreshed, snapshot: snapshot)
        }
    }

    /// 確かめる 1 件(行の値と記録の手がかり)。
    private struct Probe: Sendable {
        let path: String
        let isDirectory: Bool
        let bookmark: Data?
        let volumeUUID: String?
    }

    /// 確かめた 1 件の結果。`path` が nil なら取り除く。移っていたら `path` は新しいパスで、`bookmark` はそこへ置く候補。
    private struct Verdict: Sendable {
        let oldPath: String
        let path: String?
        let isDirectory: Bool
        let bookmark: Data?
    }

    /// revalidate()の結果をメインアクター上で反映し、多重起動の抑止を解除する。
    /// 走行中に来ていた要求(needsAnotherRefresh)があれば、最後にもう一度走らせる。
    private func finishRefresh(_ refreshed: [Verdict], snapshot: [RecentBookRow]) {
        isRefreshing = false
        defer {
            if needsAnotherRefresh {
                needsAnotherRefresh = false
                scheduleRefresh()
            }
        }
        // 再検証はメインアクターの外で走るため、その最中にrecordInBackground(url:)が新しい履歴を保存して
        // いることがありうる。その場合に古い結果を書き戻すと、いま追加したばかりの履歴を
        // 消してしまうため、開始時点と行が変わっていないときだけ反映する。
        //
        // 捨てた場合はやり直しを予約する。そうしないと、この一度の取りこぼしがそのまま
        // 「次にアプリがアクティブになるまで検証されない」ことになる。
        guard stored() == snapshot else {
            needsAnotherRefresh = true
            return
        }
        var removing: [RecordID] = []
        var carrying: [String: Data] = [:]
        for verdict in refreshed {
            guard let id = rows.rows(RecentBookRow.self, bookID: verdict.oldPath).first?.id else { continue }
            guard let path = verdict.path else {
                removing.append(id)
                continue
            }
            if path != verdict.oldPath {
                // 移った先に行があれば、そちらを残す(同じ本の行は 1 つ)。
                guard rows.rows(RecentBookRow.self, bookID: path).isEmpty else {
                    removing.append(id)
                    continue
                }
                if let bookmark = verdict.bookmark { carrying[path] = bookmark }
            }
            if path != verdict.oldPath || rows.row(RecentBookRow.self, id: id)?.isDirectory != verdict.isDirectory {
                rows.update(RecentBookRow.self, id: id, recording: .kept) {  // 今ある行を直すだけ
                    $0.bookID = path
                    $0.isDirectory = verdict.isDirectory
                }
            }
        }
        rows.delete(removing)
        // 移った先のパスへブックマークを(記録が持たない鍵にだけ。札も付ける)。
        if !carrying.isEmpty {
            let known = records.anchorsNow(for: Array(carrying.keys))
            var registering: [String: BookRowAnchors?] = [:]
            for (path, bookmark) in carrying {
                registering[path] = known[path]?.bookmarkData == nil ? BookRowAnchors(bookmarkData: bookmark) : .some(nil)
            }
            records.register(registering, owner: .history, recording: .kept)
        }
        trimToLimit()
        publish(stored())
    }

    /// 保存済みの各件についてブックマークを解決し、実体がまだ存在するものだけを、最新のパス・
    /// 種別付きで返す。解決できたがファイルが存在しないもの・解決自体に失敗したものは落とす
    /// (そのままにしておくと、二度と復活しない無駄なデータが残り続けるため)。
    ///
    /// 1件ごとにセキュリティスコープ付きブックマークの解決と存在確認(ディスクI/O)が発生し、
    /// 対象が未接続の外付け/ネットワークボリュームを指している場合は解決だけで秒単位ブロック
    /// しうる。メインアクターの外(scheduleRefresh()のTask.detached)から呼べるよう`nonisolated`を
    /// 明示している(このプロジェクトの既定のアクター隔離はMainActorのため、明示しないと
    /// メインアクター限定になってしまう。Services/ArchiveReading.swift冒頭のコメント参照)。
    ///
    /// **繋がっていないボリュームの本は確かめずに残す**(2026-09-22 の監査。以前は解決に失敗して落とし、外付けを外すと ――
    /// 外した知らせでもこの確認が走る ―― その上の本の履歴が永久に消えた。「確かめられない」は「無い」ではない。
    /// 判定は MountTable だけで、パスには触らない)。ゴミ箱の中まで追ったものは落とす(ItemStatus.isInTrash)。
    /// 結果の `bookmark` は「記録へ書く候補」: 移った先のパスで返すもの(記録は古いパスの鍵にあるので、新しいパスの鍵へも置く ――
    /// `finishRefresh` が記録の持たない鍵にだけ書く)。
    /// 記録したボリューム(記録のファイルノード識別子の UUID)が繋がっていなければ、繋がっていないボリュームの本として残す
    /// (2026-12-13 のレビューの M3。以前は UUID を渡さず、同じパスに別のボリュームが付いていると、その上を確かめて落とした)。
    private nonisolated static func revalidate(_ probes: [Probe]) -> [Verdict] {
        var result: [Verdict] = []
        let volumes = ItemStatus.Volumes.current()
        for item in probes {
            let keep = Verdict(oldPath: item.path, path: item.path, isDirectory: item.isDirectory, bookmark: nil)
            if volumes.mounts.isOnAnUnmountedVolume(URL(fileURLWithPath: item.path, isDirectory: false)) {
                result.append(keep)
                continue
            }
            // 場所の割り出しは窓口 C(`ItemStatus.judge`)。残すのは在るもの(ゴミ箱の外)と繋がっていないボリュームのものだけ ―― 解決できない・
            // 応答しない・ゴミ箱の中は以前どおり落とす。
            let status = ItemStatus.judge(
                .init(recordedPath: item.path, bookmark: item.bookmark, volumeUUID: item.volumeUUID), volumes: volumes)
            if status == .volumeNotConnected {
                result.append(keep)
                continue
            }
            guard let url = status.presentURL else {
                result.append(Verdict(oldPath: item.path, path: nil, isDirectory: item.isDirectory, bookmark: nil))
                continue
            }
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            // ブックマークデータの解決自体は、対象が削除されていても成功する場合があるため、
            // 実際の存在確認が別途必要になる。ついでに種別(フォルダかどうか)も更新する。
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                result.append(Verdict(oldPath: item.path, path: nil, isDirectory: item.isDirectory, bookmark: nil))
                continue
            }
            // ブックマークは実体を追跡するため、リネーム・移動されていた場合はここで新しい
            // パスに更新される(表示名が古いままにならない)。
            result.append(Verdict(
                oldPath: item.path, path: url.path, isDirectory: isDirectory.boolValue,
                bookmark: url.path != item.path ? item.bookmark : nil))
        }
        return result
    }
}

extension Notification.Name {
    /// 環境設定「履歴の保存件数」が変更されたことをRecentFilesStoreへ知らせる通知
    /// (AppPreferences.recentFilesLimitのdidSetから送られる)。
    static let recentFilesLimitDidChange = Notification.Name("qooViewer.recentFilesLimitDidChange")
}
