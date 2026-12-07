import Foundation
import Combine
import AppKit

/// 「最近開いたファイルを開く」メニュー、およびサイドパネルの「履歴」モード用に、開いたことの
/// あるフォルダ/アーカイブの履歴を新しい順で保持する。保持件数は環境設定「一般」タブの
/// 「履歴の保存件数」(AppPreferences.recentFilesLimit、既定30件)に従う。
///
/// サンドボックス環境では単なるファイルパスの文字列を保存しても、次回アプリを起動したときに
/// そのURLへアクセスする権限がない(ユーザーが選んだファイルという証跡が失われる)。権限は
/// 同定の記録のセキュリティスコープ付きブックマーク(本を開いたときに作る)が持ち、開くときに
/// それから場所を求めてアクセス許可を得る(段 7 より前は、行ごとにブックマークを持っていた)。
///
/// 【重要】ブックマークの解決は極めて重い。対象が未接続の外付け/ネットワークボリュームを指していると、
/// 解決だけでボリュームの探索を試みて秒単位ブロックしうる。そのため:
///   ・一覧の表示(メニュー・ウェルカム画面・サイドパネル)ではブックマークを一切解決しない
///   ・解決を行うのは、ユーザーが実際にその項目を選んで開くとき(resolveForOpening(_:))だけ
///   ・在る・無いは共通の判定の答えを読むだけ(下の「行はパスと種類だけ」)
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
///
/// ■ 行はパスと種類だけ(2026-12-06、同定の共通化の段 7)
/// 行ごとのブックマークは持たない。開くための手がかり(ブックマーク)は同定の記録のもの(本は開いたときに記録へ登録される ――
/// AppState の読み込みの完了)。在る・無い・動いたの確かめも自前でしない: 共通の判定(`FileRecordStore` ―― 起動・アプリへの切り替え・
/// 着脱のたびに全部の記録を判定する)の答えで、見つからない・ゴミ箱の中の行を落とし(`pruneByJudgement`)、動いた行は共通の
/// 付け替えの知らせで書き換える(`relocate(using:)`。アプリの中の移動にもその場で付いていく)。未接続・確かめられない行は残す。
/// 以前はここが全行のブックマークを解いて `fileExists` を見ていた(`revalidate`。許可が無い本の行も消していた)。
@MainActor
final class RecentFilesStore: ObservableObject {
    /// 履歴1件分。一覧の表示に必要な情報はすべてここに入っている。実際に開くときだけ resolveForOpening(_:) で、同定の記録の
    /// ブックマークから開ける場所を求める。
    struct Entry: Identifiable, Hashable, Sendable {
        /// 記録した(または付け替えた)パス。表示・重複判定・「今開いている本」との照合に使う。
        let path: String
        /// フォルダかどうか。アイコンの出し分けに使う(記録時にキャッシュ済み)。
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

    /// UserDefaultsへ保存する形。
    fileprivate struct StoredEntry: Codable, Equatable, Sendable {
        /// 旧形式(ブックマークデータの配列のみ)から読んだ行だけ空文字列(パスが分からないので一覧に出さず、移行で落とす)。
        var path: String
        let isDirectory: Bool
        /// 段 7 より前の版が書いた行のブックマーク(**読むだけ**。起動時の移行 `adoptLegacyBookmarks` で同定の記録へ写して消す)。
        /// 新しい行は持たない(nil は JSON に書かれない)。
        var bookmark: Data?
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
            defaults.object(forKey: AppPreferences.recentFilesLimitDefaultsKey),
            default: AppPreferences.defaultRecentFilesLimit, range: AppPreferences.recentFilesLimitRange
        ))
    }

    /// 新形式(パス等のキャッシュを含む)の保存先。
    private let defaultsKey = "recentBookEntries"
    /// 旧形式(ブックマークデータの配列のみ)の保存先。**段 7(2026-12-06)から書かない**(以前は古いバージョンへ戻したときのために
    /// 書き続けていた ―― 古い版で実データを開かない決まりがあり、行ごとのブックマークを持たなくなったので)。移行で消す。
    private let legacyDefaultsKey = "recentBookBookmarks"

    /// 環境設定で保持件数が変更されたときに、その場で切り詰めるための監視トークン。
    private var limitChangeObserver: NSObjectProtocol?
    /// 同定の記録(段 7。`attach(fileRecords:)` でつなぐ)。開く手がかりと、在る・無いの答えはここから。
    private(set) weak var fileRecords: FileRecordStore?
    /// 判定の終わりの購読(`pruneByJudgement`)。
    private var judgementSubscription: AnyCancellable?

    /// 履歴の保存先。通常はアプリの `UserDefaults.standard` で、テストだけが専用の suite を
    /// 渡す(`AppPreferences.defaults` と同じ理由)。
    private let defaults: UserDefaults

    /// - Parameter defaults: 履歴の保存先。既定は実際のアプリの保存先(`.standard`)。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 起動時はキャッシュから即座に一覧を作る(ここではファイルアクセスを一切行わない)。在る・無いの確かめは共通の判定の答えで
        // (`attach(fileRecords:)`)。
        publish(loadStored())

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
    }

    /// 同定の記録をつなぐ(AppStores。段 7)。判定が終わるたびに、見つからない・ゴミ箱の中の行を落とす(`pruneByJudgement`)。
    /// 判定を頼むのは記録の側(起動・アプリへの切り替え・着脱 ―― FileRecordStore.startAutomaticJudgement)で、ここは頼まない。
    func attach(fileRecords: FileRecordStore) {
        self.fileRecords = fileRecords
        judgementSubscription = fileRecords.judgementFinished
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.pruneByJudgement() } }
        pruneByJudgement()
    }

    /// 予防: このストアはアプリ全体で1つ(QooViewerAppの@StateObject)で、実際にはアプリ終了まで
    /// 解放されないため現状これが呼ばれることは無い。ただし購読を登録したまま解除しない形を
    /// 残しておくと、将来ライフサイクルが変わったときに(NotificationCenterがクロージャを
    /// 強参照し続けるため)そのままリークになる。BookmarkStore.deinitと同じ形で対にしておく。
    deinit {
        if let limitChangeObserver {
            NotificationCenter.default.removeObserver(limitChangeObserver)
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
    @discardableResult
    func recordInBackground(url: URL) -> Task<Void, Never> {
        let previous = pendingRecord
        let task = Task { @MainActor [weak self] in
            let prepared = await FileIO.perform { Self.prepareRecord(url: url) }
            await previous?.value
            self?.insert(url: url, prepared: prepared)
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

    /// 記録 1 件ぶんのファイルへの問い合わせ(種別)。**ブロッキングする**。段 7 からブックマークは作らない(開く手がかりは同定の
    /// 記録のもの ―― 本を開いたときに登録済み)。
    private nonisolated static func prepareRecord(url: URL) -> Bool {
        // isDirectoryはアイコンの出し分けにしか使わないが、URLの末尾スラッシュの有無に
        // 頼ると渡され方によって揺れるため、ここで1回だけ実体に問い合わせて確定させる。
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? url.hasDirectoryPath
    }

    private func insert(url: URL, prepared isDirectory: Bool) {
        let path = MountTable.normalized(url.path)
        var stored = loadStored()
        stored.removeAll { $0.path == path }
        stored.insert(StoredEntry(path: path, isDirectory: isDirectory), at: 0)
        if stored.count > maxCount {
            stored = Array(stored.prefix(maxCount))
        }
        save(stored)
        publish(stored)
    }

    /// 履歴の項目を実際に開くためのURLを求める。開けなかったときは理由を返し、見つからない・ゴミ箱の中の行は取り除く
    /// (知らせは `resolveForOpening(_:locale:report:stillWanted:then:)` が 1 か所で出す ―― 2026-10-04 の監査 SP-7 = M-4・H-6)。
    /// 繋がっていないボリュームの本・応答しない本・確かめられない本の行は残す(繋げば・許可すればまた開ける)。
    ///
    /// **在るか・どこに在るかは共通の部品で**(2026-12-06、段 7): 同定の記録のブックマークを手がかりに `StoredBookLocator.locateNow` が
    /// 共通の判定(パス → ブックマーク → ボリューム)で答え、ここはその理由を今の 4 つの知らせの文へ当てるだけ。以前はここが行ごとの
    /// ブックマークを解き、`stat` の errno で「無い」「応答しない」を見分けていた(許可が無い本も「無い」として行を消していた)。
    /// 繋がっていない共有へは繋ぎに行かない(`.background` ―― 今までどおり。NAS の電源が落ちているとダイアログが出る)。
    ///
    /// **FileIO の上で、期限つき**(2026-10-04 の監査 §2-4・決定 18)。期限(`CollectionItemOpenProbe.limit`。利用者が自分で開いた本
    /// なので、眠っていた共有の応答を待つ時間は待つ)を過ぎたら、行は残して `.timedOut`(無いとは言い切れない)。
    func resolveForOpening(_ entry: Entry) async -> Result<URL, OpenFailure> {
        let result = await probeForOpening(entry)
        removeIfGone(entry, after: result)
        return result
    }

    /// `resolveForOpening(_:)` の確かめだけ(行は取り除かない)。取り除くのは、待った後で開くと決まってから(`removeIfGone`)
    /// ―― 待つ間に別の本を頼んだので結果を捨てるときに、行だけが知らせなしで消えないように(2026-10-04 のレビューの R8a-3)。
    private func probeForOpening(_ entry: Entry) async -> Result<URL, OpenFailure> {
        let material = StoredBookLocator.material(forRecordedPath: entry.path, records: fileRecords)
        let located: StoredBookLocator.Located
        do {
            located = try await FileIO.withDeadline(CollectionItemOpenProbe.limit) {
                await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) }
            }
        } catch {
            return .failure(.timedOut)
        }
        switch located {
        case .found(let url): return .success(url)
        case .inTrash: return .failure(.inTrash)
        case .offline: return .failure(.volumeNotConnected)
        case .missing: return .failure(.missing)
        case .unverifiable: return .failure(.unverifiable)
        }
    }

    /// 消えた・ゴミ箱の中の本の行を取り除く(`OpenFailure.removesEntry`)。
    private func removeIfGone(_ entry: Entry, after result: Result<URL, OpenFailure>) {
        if case .failure(let failure) = result, failure.removesEntry { remove(entry) }
    }

    /// 履歴の項目を開けなかった理由(`resolveForOpening(_:)`)。
    enum OpenFailure: Error, Equatable {
        /// その本があったボリュームが繋がっていない。行は残す(繋げばまた開ける)。
        case volumeNotConnected
        /// ゴミ箱の中まで追った(`FileIdentityChecks.isInTrash`)。行は取り除いた。
        case inTrash
        /// 解決できない・実体が無い。移動と削除は区別できないので、どちらとも言わない(コレクションの「本が見つかりません」と同じ)。
        /// 行は取り除いた。
        case missing
        /// 期限までに確かめが返ってこなかった(応答しない共有)。無いとは言い切れないので行は残す。
        case timedOut
        /// 許可が無くてパスを見られず、記録のブックマークでも見つからなかった(共通の判定の「確かめられない」。段 7)。知らせは
        /// 「見つかりません」と同じ文だが、無いとは言い切れないので行は残す(以前は許可の無さも「無い」として行を消していた)。
        case unverifiable

        /// 行を取り除く理由か(上の各 case の説明)。
        var removesEntry: Bool {
            switch self {
            case .inTrash, .missing: true
            case .volumeNotConnected, .timedOut, .unverifiable: false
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
            case .missing, .unverifiable:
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
    /// 新旧2つの保存形式を**どちらも**空にする。旧形式(legacyDefaultsKey)は、古い
    /// バージョンのアプリへ戻したときのために書き続けているもので(save(_:)のコメント参照)、
    /// ここで消し忘れると「消したはずの履歴が、古いバージョンで開くと復活する」ことになる。
    func removeAll() {
        // 判定は`entries`ではなく**保存済みのデータ**で行う。`entries`は表示用に絞り込んだ
        // 射影で、旧形式から移行した直後などパスが未解決の項目は除かれている(publish参照)。
        // `entries`が空でも保存済みのデータは残っていることがあり、そこで打ち切ると
        // 「すべて削除」したはずの履歴が次回起動時に復活する。
        let defaults = defaults
        guard defaults.object(forKey: defaultsKey) != nil
            || defaults.object(forKey: legacyDefaultsKey) != nil
        else { return }
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: legacyDefaultsKey)
        publish([])
    }

    /// 指定の項目を履歴から取り除く。ファイルの実体には一切触れない。
    ///
    /// 呼び出し元は2種類 ―― 内部からはresolveForOpening(_:)(実体が失われていた項目の掃除)、
    /// ユーザー操作としてはサイドパネル「履歴」モードの行とウェルカム画面の「最近開いた
    /// ファイル」の右クリックメニュー(ユーザー要望: 「すべて消去」しかなく、見られたくない
    /// 1件だけを消せなかった)。
    ///
    /// 照合はパスで行う(段 7 から行はパスと種類だけ。以前はブックマークでも照合していた ―― 同じ実体の行がブックマーク違いで
    /// 2 件入りえたため)。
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
        guard !entries.isEmpty else { return }
        let paths = Set(entries.map(\.path).filter { !$0.isEmpty })
        var stored = loadStored()
        let before = stored.count
        stored.removeAll { paths.contains($0.path) }
        guard stored.count != before else { return }
        save(stored)
        publish(stored)
    }

    // MARK: - 取り消せる削除(2026-09-27、監査 34。DataUndoStack)

    /// 取り消しのための控え。**保存形式の行そのもの**と、消す前の位置を持つ(`remove` はパスでも照合するので、一覧に出ていない
    /// 重複の行まで消える。一覧の項目だけを控えると、その行を戻せない)。
    struct RemovalRecord {
        fileprivate struct Removed {
            let index: Int
            var entry: StoredEntry
        }

        fileprivate var removed: [Removed]

        /// 消した行のパスを、本の付け替えに付いていかせる(取り消しの控え。2026-12-07、網羅表 B4 ―― `HistoryDeletionUndo`)。
        mutating func followRelocation(_ notice: BookRelocationNotice) {
            removed = removed.map { item in
                var item = item
                if let new = notice.newBookID(for: item.entry.path) { item.entry.path = new }
                return item
            }
        }
    }

    /// `remove(_:)` と同じく消し、消した行を返す(何も消えなければ nil)。
    func removeRecording(_ entries: [Entry]) -> RemovalRecord? {
        guard !entries.isEmpty else { return nil }
        let paths = Set(entries.map(\.path).filter { !$0.isEmpty })
        return removeRecording { paths.contains($0.path) }
    }

    /// `removeAll()` と同じく全部消し、消した行を返す。旧形式のキーも消す(removeAll のコメント)。
    func removeAllRecording() -> RemovalRecord? {
        let record = removeRecording { _ in true }
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: legacyDefaultsKey)
        publish([])
        return record
    }

    private func removeRecording(where shouldRemove: (StoredEntry) -> Bool) -> RemovalRecord? {
        var stored = loadStored()
        let removed = stored.enumerated()
            .filter { shouldRemove($0.element) }
            .map { RemovalRecord.Removed(index: $0.offset, entry: $0.element) }
        guard !removed.isEmpty else { return nil }
        stored.removeAll(where: shouldRemove)
        save(stored)
        publish(stored)
        return RemovalRecord(removed: removed)
    }

    /// 控えた行を元の位置へ戻す。**消した後に同じ本を開き直していれば(同じパスの行が今ある)、その行は戻さない**
    /// ―― 新しいほうが正しい位置(先頭)にある。戻した結果が保持件数を超えたら、`recordInBackground(url:)` と同じく古いほうを落とす。
    func restore(_ record: RemovalRecord) {
        var stored = loadStored()
        let presentPaths = Set(stored.map(\.path).filter { !$0.isEmpty })
        let toInsert = record.removed.filter { !$0.entry.path.isEmpty && !presentPaths.contains($0.entry.path) }
        guard !toInsert.isEmpty else { return }
        for removed in toInsert.sorted(by: { $0.index < $1.index }) {
            stored.insert(removed.entry, at: min(removed.index, stored.count))
        }
        if stored.count > maxCount { stored = Array(stored.prefix(maxCount)) }
        save(stored)
        publish(stored)
    }

    /// もう一度消す(やり直し)。
    func reapply(_ record: RemovalRecord) {
        let paths = Set(record.removed.map(\.entry.path).filter { !$0.isEmpty })
        _ = removeRecording { paths.contains($0.path) }
    }

    // MARK: - 永続化

    /// 保存済みの履歴を読む。新形式が無ければ旧形式(ブックマークデータの配列)を、パスの分からない行として読む(一覧に出さず、
    /// 移行 `adoptLegacyBookmarks` で落とす)。
    private func loadStored() -> [StoredEntry] {
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([StoredEntry].self, from: data) {
            return decoded
        }
        let legacy = defaults.array(forKey: legacyDefaultsKey) as? [Data] ?? []
        return legacy.map { StoredEntry(path: "", isDirectory: false, bookmark: $0) }
    }

    private func save(_ stored: [StoredEntry]) {
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// キャッシュから@Publishedの一覧を作る。ファイルアクセスは行わない。
    private func publish(_ stored: [StoredEntry]) {
        // パスが空のもの(旧形式から移行した直後で、まだ解決できていないもの)は表示しない。
        //
        // 同じパスが2件出てこないようにもする。recordInBackground(url:)の重複判定はキャッシュ済みのパス
        // 同士の比較なので、パスが古いままの項目が残っている状態で同じ実体を開くと、
        // 別々の項目として2件入りうる。その後の再検証で両方が同じ新しいパスへ更新されると、
        // Entry.id(=path)が重複したままForEachへ渡ることになり、SwiftUIでは未定義の挙動になる。
        var seenPaths: Set<String> = []
        let newEntries = stored
            .filter { !$0.path.isEmpty && seenPaths.insert($0.path).inserted }
            .map { Entry(path: $0.path, isDirectory: $0.isDirectory) }
        // バグ修正(ユーザー報告): @Publishedは値が同じでも代入のたびにobjectWillChangeを
        // 発火する。メニューバーが開かれている最中に発火すると、SwiftUIがメニューバーを
        // 組み立て直してAppKitのメニュー更新と競合するため、中身が変わったときだけ代入する。
        //
        // さらに、中身が実際に変わる場合は**メニューバーのメニューが開いている間は保留する**。
        // この一覧は「最近開いたファイル」メニューの項目数そのもの(「(なし)」1項目 ↔ N項目)に
        // なるうえ、本を開き終えた瞬間(recordInBackground(url:))や判定の答えで行を落とす(pruneByJudgement())と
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
        var stored = loadStored()
        guard stored.count > maxCount else { return }
        stored = Array(stored.prefix(maxCount))
        save(stored)
        publish(stored)
    }

    // MARK: - 共通の判定と付け替え(段 7)

    /// 判定の答えで、見つからない・ゴミ箱の中の行を落とす(黙って ―― 仕様 §4「アプリの控え」: 今と同じ)。未接続・確かめられない・
    /// 答えの無い(記録の無い)行は残す。メインで行の数(200 以下)だけ辞書を引く。
    func pruneByJudgement() {
        guard let statuses = fileRecords?.statusByPath, !statuses.isEmpty else { return }
        var stored = loadStored()
        let before = stored.count
        stored.removeAll { statuses[MountTable.normalized($0.path)]?.isNotFoundForSavedData == true }
        guard stored.count != before else { return }
        save(stored)
        publish(stored)
    }

    /// 共通の付け替えの知らせ(アプリの中の移動・判定が見つけた外での移動・「場所を指定…」 ―― AppStores.handleFileSystemChange)で、
    /// 行のパスを書き換える。付け替えた先に既に行があれば、上にある方を残す。
    /// - Returns: 書き換えたか。
    @discardableResult
    func relocate(using change: FileSystemChange) -> Bool {
        guard !change.relocations.isEmpty else { return false }
        var stored = loadStored()
        var changed = false
        for index in stored.indices where !stored[index].path.isEmpty {
            guard let moved = change.relocatedPath(for: stored[index].path), moved != stored[index].path else { continue }
            stored[index] = StoredEntry(path: moved, isDirectory: stored[index].isDirectory, bookmark: stored[index].bookmark)
            changed = true
        }
        guard changed else { return false }
        var seen: Set<String> = []
        stored = stored.filter { $0.path.isEmpty || seen.insert($0.path).inserted }
        save(stored)
        publish(stored)
        return true
    }

    /// 段 7 より前の版が書いた行のブックマークを同定の記録へ写し(記録が無い・ブックマークの無い記録だけ ―― `adoptIfMissing`)、行から
    /// 消す。旧形式の鍵も消す。パスの分からない行(旧形式だけが残っていた)は落とす。起動時に 1 回(AppStores。同定の記録の写し取りの
    /// **後で** ―― 先に記録ができると、空の表からの写し取りが走らない)。ファイルには触らない。保存は記録・履歴とも 1 回。
    func adoptLegacyBookmarks() {
        let stored = loadStored()
        let hasLegacyKey = defaults.object(forKey: legacyDefaultsKey) != nil
        guard hasLegacyKey || stored.contains(where: { $0.bookmark != nil || $0.path.isEmpty }) else { return }
        if let fileRecords {
            var adopted = false
            for entry in stored where !entry.path.isEmpty {
                guard let bookmark = entry.bookmark else { continue }
                fileRecords.adoptIfMissing(path: entry.path, bookmark: bookmark, identifier: nil)
                adopted = true
            }
            if adopted { fileRecords.save() }
        }
        let migrated = stored.filter { !$0.path.isEmpty }.map { StoredEntry(path: $0.path, isDirectory: $0.isDirectory) }
        save(migrated)
        defaults.removeObject(forKey: legacyDefaultsKey)
        publish(migrated)
    }
}

extension Notification.Name {
    /// 環境設定「履歴の保存件数」が変更されたことをRecentFilesStoreへ知らせる通知
    /// (AppPreferences.recentFilesLimitのdidSetから送られる)。
    static let recentFilesLimitDidChange = Notification.Name("qooViewer.recentFilesLimitDidChange")
}
