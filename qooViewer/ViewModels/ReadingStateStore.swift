import Combine
import Foundation
import SwiftData

/// 読書位置(`BookReadingState`)の窓口(2026-12-08、保存データの読み書きの共通化の段 2 ―― 仕様 docs/plans/db-access-spec-2026-12-07.md の M1a・§5.3 の S1・
/// R9・R10・V2・V3・V6、作業表 docs/plans/db-access-stage2-worktable-2026-12-08.md)。
///
/// 以前は窓口が無く、ビューア(開く・書く・保存のまとめ・書き出し後の削除・保持冊数の上限)、ContentView(前回の本の指紋)、スマートライブラリ(進み具合)、
/// 「保存データを持つ本」の数え上げ、付け替え役、本ごとの保存データの削除役、保存データの JSON の書き出し・読み込み、LayoutStore(最後に表示していた向き)が
/// それぞれ共有の `ModelContext` から直に全件を読み、書いていた(表 D の D-2〜D-17・D-23)。読み書きはすべてここを通す。
///
/// - **機能に見せるのは値の型(`Value`)と関数と本の ID だけ**(M1d)。`BookReadingState` は外へ出さない。
/// - **開いている本は書き口(`Handle`)越しに書く。** 書き口は行を 1 つ握る(以前ビューアが行を握っていたのと同じ同一性 ―― 同じ本を 2 つの窓で開くと同じ行を
///   書き、保存データの読み込みの上書きは同じ行をその場で書き換える。表 B の C1・C2・E8 上書きは今と同じ)。外へは値と書く関数だけを見せる。
/// - **写しは本の ID → 行**。同じ本の行が 2 つあれば先に見つかった行(V6。行は探して無いときだけ作るので 2 つにはならない ―― 仕様 R0 の (i))。全件の読み出しは
///   写しを作るときの 1 回(R9)。窓口の外の保存で読書位置の行が増えた・消えたら写しを捨てる(`ModelContext.didSave`。アプリの中で窓口の外から行を足す・消す所は
///   無いが、段 7 まではテストが行を直に置く)。
/// - 全件を読んでから Swift の側で選ぶ(R10)。例外は開くときの取り出しだけ(絞り込み → 見つからなければ全件 ―― `openingHandle` のコメント)。
/// - 保存は段 1 の部品(`SwiftDataStorage`)。失敗は `lastSaveErrorMessage` と `NSLog`(R11・V3)。
@MainActor
final class ReadingStateStore: ObservableObject {
    /// 読書位置の値(行の写し)。表示モード・読み方向・拡大縮小は**生の文字列のまま**持つ(知らない値でも落とさない ―― 保存データの JSON は生の値を書き出し、
    /// 読み込みも生の値で写す。読む側は計算の属性で既定へ落とす。以前の行と同じ)。
    struct Value: Sendable, Equatable {
        var bookID: String
        var lastPageIndex: Int
        var lastPageKey: String?
        var displayModeRaw: String
        var readingDirectionRaw: String
        var scalingModeRaw: String
        var updatedAt: Date
        var recordedPageCount: Int?
        var recordedSourceModificationDate: Date?
        var recordedSourceFileSize: Int64?
        var isAtLastPage: Bool

        /// 作りたての値(行を新しく作るときと同じ既定 ―― `BookReadingState.init`)。
        init(bookID: String, lastPageIndex: Int = 0, lastPageKey: String? = nil,
             displayMode: DisplayMode = .spread, readingDirection: ReadingDirection = .rightToLeft,
             scalingMode: ScalingMode = .fitToScreen, updatedAt: Date = Date()) {
            self.bookID = bookID
            self.lastPageIndex = lastPageIndex
            self.lastPageKey = lastPageKey
            self.displayModeRaw = displayMode.rawValue
            self.readingDirectionRaw = readingDirection.rawValue
            self.scalingModeRaw = scalingMode.rawValue
            self.updatedAt = updatedAt
            self.recordedPageCount = nil
            self.recordedSourceModificationDate = nil
            self.recordedSourceFileSize = nil
            self.isAtLastPage = false
        }

        fileprivate init(_ row: BookReadingState) {
            bookID = row.bookID
            lastPageIndex = row.lastPageIndex
            lastPageKey = row.lastPageKey
            displayModeRaw = row.displayModeRaw
            readingDirectionRaw = row.readingDirectionRaw
            scalingModeRaw = row.scalingModeRaw
            updatedAt = row.updatedAt
            recordedPageCount = row.recordedPageCount
            recordedSourceModificationDate = row.recordedSourceModificationDate
            recordedSourceFileSize = row.recordedSourceFileSize
            isAtLastPage = row.isAtLastPage
        }

        var displayMode: DisplayMode {
            get { DisplayMode(rawValue: displayModeRaw) ?? .spread }
            set { displayModeRaw = newValue.rawValue }
        }

        var readingDirection: ReadingDirection {
            get { ReadingDirection(rawValue: readingDirectionRaw) ?? .rightToLeft }
            set { readingDirectionRaw = newValue.rawValue }
        }

        var scalingMode: ScalingMode {
            get { ScalingMode(rawValue: scalingModeRaw) ?? .fitToScreen }
            set { scalingModeRaw = newValue.rawValue }
        }

        /// 前回この本を開いたときの指紋(差し替えの検知の材料 ―― ContentFingerprint)。
        var recordedFingerprint: ContentFingerprint.Recorded {
            ContentFingerprint.Recorded(pageCount: recordedPageCount, modificationDate: recordedSourceModificationDate,
                                        fileSize: recordedSourceFileSize)
        }
    }

    /// 開いている本の行への書き口(ビューアが本を開いている間だけ持つ)。行は中に閉じ込め、外へは値だけを見せる。
    /// **窓口が行を消した(`.bookReadingStatesDidDelete`)後は読まない・書かない**(消した行を読むと SwiftData の中で落ちうる ―― ビューアの
    /// `readingStateDiscarded`)。
    @MainActor
    final class Handle {
        fileprivate let row: BookReadingState
        /// 作ったときの本の ID(書き出し後の片付けの知らせに使う)。付け替えの後も直さない ―― 範囲外(2026-12-08、段 2 のレビュー R2-7): 開いている本は
        /// 付け替わらない決まり(アプリの中の操作は断り、外の移動は閉じるまで待つ ―― 仕様 R7、BookRecordRelocator.excludingOpenBooks)。
        let bookID: String

        fileprivate init(row: BookReadingState) {
            self.row = row
            self.bookID = row.bookID
        }

        /// 行の今の値。
        var value: Value { Value(row) }
    }

    /// `lastShownDisplaySettings` の値(読み方向・見開き/単ページ)が変わった、という知らせ。userInfo の "bookID" はその本。受けるのは本を開いていない画面
    /// (ブックマークとレイアウトの編集ウインドウの右ペイン)。2026-10-04 の監査 BE-5: 読書位置には変更の知らせが無く、上書きの無い本を r キーで左開きに
    /// 直しても、開いていた右ペインは「右開き」のまま、見開き右/左を右開きとして計算して書いた。`.layoutDataDidChange` は使わない ―― あちらを受けるもの
    /// (開いている全冊のビューア・書き出しウインドウの読み直し・カバー名の控え)は、ページをめくるたびに出るこの値に関わらない。
    /// (名前と userInfo は段 2 の前の `LayoutStore.lastShownDisplaySettingsDidChange` のまま。出すのはビューアと保存データの読み込みの上書き ―― V2)
    static let lastShownDisplaySettingsDidChange = Notification.Name("qooViewer.lastShownDisplaySettingsDidChange")

    /// 保存先の部品(SwiftData ―― 全件の読み出しと、保存の失敗の記録。段 1)。
    private let storage: SwiftDataStorage
    private var modelContext: ModelContext { storage.context }
    /// 直近の保存が失敗したときの文(画面には出さない ―― R11)。
    var lastSaveErrorMessage: String? { storage.lastSaveErrorMessage }
    /// 保存した回数(**テストのための口** ―― SwiftDataStorage.saveCount)。
    var saveCount: Int { storage.saveCount }

    /// 本の ID → 行(先に見つかった行 ―― V6)。nil は「まだ作っていない / 捨てた」。
    private var cachedRowsByBookID: [String: BookReadingState]?
    /// 写しを作った回数(**テストのための口**。全件の読み出しが写しを作るときの 1 回で済んでいるかを数える ―― R9)。
    private(set) var cacheBuildCount = 0
    /// 窓口の外の保存で読書位置の行が増えた・消えたら写しを捨てる(型コメント)。
    private var didSaveObserver: NSObjectProtocol?
    /// 0.4 秒のまとめの保存(以前はビューアごと。ビューアが予約し、閉じるときに確定する ―― `scheduleSave` のコメント)。
    private var saveDebounceTask: Task<Void, Never>?

    init(modelContext: ModelContext) {
        storage = SwiftDataStorage(context: modelContext, ownerName: "ReadingStateStore")
        didSaveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: modelContext, queue: nil
        ) { [weak self] notification in
            let entity = Schema.entityName(for: BookReadingState.self)
            let keys = [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers]
            let touched = keys.contains { key in
                ((notification.userInfo?[key.rawValue] as? [PersistentIdentifier]) ?? []).contains { $0.entityName == entity }
            }
            guard touched else { return }
            // 保存はメインの `ModelContext` で行うので、知らせもメインで届く(queue: nil は投げた所で受ける)。自分の保存は写しを先に直してあるので
            // 捨てない(2026-12-08、段 3 ―― 以前は自分の保存でも捨て、次に読むときに全件を読み直していた)。
            MainActor.assumeIsolated {
                guard let self, !self.storage.isSaving else { return }
                self.cachedRowsByBookID = nil
            }
        }
    }

    /// 購読を外す(テストのライブラリの後始末 ―― 解放の途中で別のテストの保存の知らせに起こされないように。BookmarkStore.releaseResources と同じ)。
    func releaseResources() {
        if let didSaveObserver { NotificationCenter.default.removeObserver(didSaveObserver) }
        didSaveObserver = nil
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
    }

    // MARK: - 写し

    private func rowsByBookID() -> [String: BookReadingState] {
        if let cachedRowsByBookID { return cachedRowsByBookID }
        // 読めなかったら写しにしない(その回だけ空 ―― 以前の 1 回ごとの読み出しと同じ)。空を写しに残すと、次に行を足す・消す保存まで「読書位置ゼロ」が続き、
        // 付け替え役の数え上げから読書位置だけの本が漏れて、その本の位置が移動に付いていかなかった(2026-12-08、段 2 のレビュー R2-2)。
        guard let rows = storage.fetchAll(BookReadingState.self) else { return [:] }
        var byBookID: [String: BookReadingState] = [:]
        for row in rows where byBookID[row.bookID] == nil {
            byBookID[row.bookID] = row
        }
        cacheBuildCount += 1
        cachedRowsByBookID = byBookID
        return byBookID
    }

    // MARK: - 横断の読み出し(O2)

    /// 読書位置を持つ本の ID(「保存データを持つ本」の数え上げ・付け替え役 ―― M2 にまとめるのは段 4)。
    var bookIDs: Set<String> { Set(rowsByBookID().keys) }

    /// その本の読書位置(無ければ nil)。
    func value(forBookID bookID: String) -> Value? {
        rowsByBookID()[bookID].map(Value.init)
    }

    /// すべての読書位置(本ごとに 1 つ ―― 先に見つかった行)。
    func values() -> [Value] {
        rowsByBookID().values.map(Value.init)
    }

    /// この本を最後にビューアでどう表示していたか(読み方向・見開き/単ページ)。行が無ければ nil。
    ///
    /// ビューアの読み方向・見開きの切り替えは、本ごとの上書き(`BookLayoutSettings`)が**既にある本にしか**書き戻さず、無い本では読書位置にだけ保存する
    /// (`ViewerViewModel.toggleReadingDirection()`)。本を開いていない場所 ―― 書き出しウインドウ・ブックマークとレイアウトの編集ウインドウ ―― が
    /// 「上書きが無ければ環境設定の既定」で済ませると、r キーで左開きに直して読んでいた本が既定の右開きとして扱われる(2026-09-26 の点検で見つけた)。
    /// その間に挟むための値(段 2 の前は LayoutStore が持っていた ―― 表 D の D-16)。
    func lastShownDisplaySettings(forBookID bookID: String)
        -> (readingDirection: ReadingDirection, displayMode: DisplayMode)?
    {
        guard let value = value(forBookID: bookID) else { return nil }
        return (value.readingDirection, value.displayMode)
    }

    // MARK: - 開く(O1・O3・O4)

    /// 本を開くときの取り出し。見つからなければ nil。
    ///
    /// `#Predicate<BookReadingState> { $0.bookID == bookID }` の絞り込みは、レイアウト変更直後などに 0 件を誤って返すことが実機で確認されている
    /// (LayoutStore.pageOverrides(forBookID:) のコメント。キャプチャした変数の名前がモデルの属性と同じことが関係している疑い)。表示の切り替えの監査の 13
    /// (2026-09-27)から、全件を毎回読むのをやめ、まず絞り込みで引き、**見つからなかったときだけ**全件(写し)から探す。記録されている不具合は「0 件を誤って
    /// 返す」なので、0 件なら全件で確かめ直せば結果は以前と変わらない。見つかった行も Swift の側で本の ID を確かめ直す(別の行が当たった報告もある)。
    /// キャプチャする変数はモデルの属性と同じ名前にしない。
    func openingHandle(forBookID bookID: String) -> Handle? {
        let readingStateBookID = bookID
        let narrowed = (try? modelContext.fetch(FetchDescriptor<BookReadingState>(
            predicate: #Predicate { $0.bookID == readingStateBookID }
        ))) ?? []
        guard let row = narrowed.first(where: { $0.bookID == bookID }) ?? rowsByBookID()[bookID] else { return nil }
        return Handle(row: row)
    }

    /// 新しい行を作って書き口を返す(挿入するだけで保存はしない ―― 0.4 秒のまとめか、ほかの保存で書かれる。以前のビューアと同じ)。
    func create(_ initial: Value) -> Handle {
        let row = BookReadingState(bookID: initial.bookID, lastPageIndex: initial.lastPageIndex, lastPageKey: initial.lastPageKey)
        write(initial, into: row)
        modelContext.insert(row)
        if cachedRowsByBookID != nil, cachedRowsByBookID?[initial.bookID] == nil { cachedRowsByBookID?[initial.bookID] = row }
        return Handle(row: row)
    }

    /// 中身が差し替わったと判断した本: 古い行を消して(**`.bookReadingStatesDidDelete` を出す** ―― 同じ本を開いているほかの窓は以後その行へ書かない。V2)、
    /// 新しい行を作る。保存はしない(`create` と同じ)。
    func replace(_ old: Handle, with initial: Value) -> Handle {
        modelContext.delete(old.row)
        removeFromCache(old.row)
        postDeletion([old.bookID])
        return create(initial)
    }

    /// 前回の指紋を今の値で書き直す(次に開いたときの比較の相手)。
    func recordFingerprint(_ handle: Handle, _ fingerprint: ContentFingerprint.Snapshot) {
        handle.row.recordedPageCount = fingerprint.pageCount
        handle.row.recordedSourceModificationDate = fingerprint.modificationDate
        handle.row.recordedSourceFileSize = fingerprint.fileSize
    }

    // MARK: - 書く(O3)

    /// 位置と、**変わった**表示設定(nil の欄は書かない ―― 同じ本を 2 つの窓で開いているとき、向きを変えていない窓が古い向きで書き戻さない。表 B の C1)を書く。
    /// 更新日時も今にする。保存は呼び出し側が `scheduleSave` で予約する。
    func recordPosition(_ handle: Handle, pageIndex: Int, pageKey: String?,
                        displayMode: DisplayMode? = nil, readingDirection: ReadingDirection? = nil, scalingMode: ScalingMode? = nil) {
        let row = handle.row
        row.lastPageIndex = pageIndex
        row.lastPageKey = pageKey
        if let displayMode { row.displayMode = displayMode }
        if let readingDirection { row.readingDirection = readingDirection }
        if let scalingMode { row.scalingMode = scalingMode }
        row.updatedAt = Date()
    }

    /// 最後に表示していた画面に本の最後のページが写っていたか(スマートライブラリの「読み終えた」)。
    func recordAtLastPage(_ handle: Handle, _ isAtLastPage: Bool) {
        handle.row.isAtLastPage = isAtLastPage
    }

    /// 表示設定が変わったことを知らせる(ビューアが表示設定を書いた後。ページ送りだけでは出さない)。
    func noteDisplaySettingsChanged(forBookID bookID: String) {
        NotificationCenter.default.post(name: Self.lastShownDisplaySettingsDidChange, object: nil, userInfo: ["bookID": bookID])
    }

    // MARK: - 保存のまとめ(D-10)

    /// 少し待ってまとめて保存する。ホイール操作などで素早く続けてページを送るたびに保存するとメインが詰まり、画像の更新が遅れるため
    /// (以前はビューアごとに同じ形で持っていた。保存は共有の `ModelContext` 全体なので、まとめる持ち主が窓口になっても書かれる中身は同じ)。
    func scheduleSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { [weak self] in
            // 待ち: 続けてのページ送りをまとめるための 0.4 秒(以前のビューアの値)。
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveDebounceTask = nil
            self.storage.save("save()")
        }
    }

    /// まとめ待ちの保存があれば今すぐ保存する(本を閉じる・切り替えるとき)。
    func flushPendingSave() {
        guard saveDebounceTask != nil else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        storage.save("save()")
    }

    /// まとめ待ちの保存があるか(**テストのための口**)。
    var hasPendingSave: Bool { saveDebounceTask != nil }

    // MARK: - 消す(O4)

    /// 書き出し後の片付け(環境設定「レイアウト」の「保存データ: 削除」)で、開いている本の行を消して保存する。`.bookReadingStatesDidDelete` を出す
    /// (同じ本を開いているほかの窓も以後書かない ―― V2。以前はこの窓だけが止まり、知らせは無かった)。
    func discard(_ handle: Handle) {
        modelContext.delete(handle.row)
        removeFromCache(handle.row)
        storage.save("discard()")
        postDeletion([handle.bookID])
    }

    /// 本ごとの保存データの削除(BookSavedDataEraser)。まとめて消して保存 1 回、`.bookReadingStatesDidDelete` を出す(開いているビューアは以後書かない)。
    func delete(forBookIDs bookIDs: Set<String>) {
        guard !bookIDs.isEmpty else { return }
        // 写しから(全件の読み出しは写しを作るときの 1 回 ―― R9。同じ本の 2 つ目の行は起こせない ―― V6・R0 の (i)。段 2 のレビュー R2-3)。
        let cache = rowsByBookID()
        let matched = bookIDs.compactMap { cache[$0] }
        guard !matched.isEmpty else { return }
        for row in matched {
            modelContext.delete(row)
            removeFromCache(row)
        }
        storage.save("delete(forBookIDs:)")
        postDeletion(Set(matched.map(\.bookID)))
    }

    /// 保持冊数の上限(O12。以前の `LibraryDataPruner`)。新しい本を開いた(行を新しく作った)ときにだけ呼ぶ。上限以下なら何もしない。
    /// 最後に読んだ時刻が古い順に、開いている本を飛ばしながら超えた分だけ消す。**知らせは出さない**(開いている本は消さないので受け手がいない ―― 表 B の E7)。
    ///
    /// 以前は読書位置と一緒にブックマークも消していたが、「手間をかけて作ったブックマーク・レイアウト設定が、単に読書履歴が古くなったというだけでアプリの都合により
    /// 勝手に消えることを避けたい」という方針(設計コンセプト 10.3 節)で廃止した。ブックマーク・レイアウトは無制限に持つ。
    ///
    /// - Parameter excludingBookIDs: 消さない本(今どこかの窓で開いている本 ―― ViewerViewModel.openBookIDs)。開いている本のビューアは行を握ったまま書くので、
    ///   消すと削除済みの行への書き込みになる。長く放置している窓の本は更新日時が古く候補に上がりうるので、件数ではなく本で除く。除いた分はその次に古い本を消すので、
    ///   総数の上限は変わらない。
    func pruneIfNeeded(maxTrackedBooks: Int, excludingBookIDs: Set<String>) {
        guard maxTrackedBooks > 0 else { return }
        guard let totalCount = try? modelContext.fetchCount(FetchDescriptor<BookReadingState>()), totalCount > maxTrackedBooks
        else { return }
        let excessCount = totalCount - maxTrackedBooks
        // 古い順に必要なぶんだけ辿る(除く本の数で取る件数が変わるので fetchLimit は付けない。ここへ来るのは上限を超えた一瞬だけで、件数も上限(最大 2,000)止まり)。
        let staleDescriptor = FetchDescriptor<BookReadingState>(sortBy: [SortDescriptor(\.updatedAt, order: .forward)])
        guard let candidates = try? modelContext.fetch(staleDescriptor), !candidates.isEmpty else { return }
        var deletedCount = 0
        for row in candidates where deletedCount < excessCount {
            guard !excludingBookIDs.contains(row.bookID) else { continue }
            modelContext.delete(row)
            removeFromCache(row)
            deletedCount += 1
        }
        guard deletedCount > 0 else { return }
        storage.save("pruneIfNeeded()")
    }

    // MARK: - 付け替え(O6・O7)

    /// 読書位置を `bookIDs`(古い → 新しい)のとおり付け替える。新しいパスに読書位置が既にあれば付け替えない。フォルダの本はページの鍵も付け替える(PageKeyRelocation)。
    /// アプリの中・外の移動(BookRecordRelocator)と、本を開いたときの付け替え(AppState)が呼ぶ(1 本にまとめるのは段 4 ―― V4)。
    func relocate(_ bookIDs: [String: String]) {
        guard !bookIDs.isEmpty else { return }
        // 写しから(R9。段 2 のレビュー R2-3)。書き換えた後は写しを捨てる(下)。
        let rows = Array(rowsByBookID().values)
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。
        let moves = BookRelocationPlan(bookIDs: bookIDs, directoryBookIDs: []).moves(present: Set(rows.map(\.bookID)))
        var changed = false
        for row in rows {
            guard let new = moves[row.bookID] else { continue }
            if let key = row.lastPageKey.flatMap({ PageKeyRelocation.relocated($0, fromBookID: row.bookID, toBookID: new) }) {
                row.lastPageKey = key
            }
            row.bookID = new
            changed = true
        }
        guard changed else { return }
        // 鍵(本の ID)を書き換えたので写しは作り直す。
        cachedRowsByBookID = nil
        storage.save("relocate()")
    }

    // MARK: - 保存データの JSON(O9・O10)

    /// 書き出す値(本の ID の順)。
    func exportValues() -> [Value] {
        // 写しから(R9。段 2 のレビュー R2-3)。
        rowsByBookID().values.map(Value.init).sorted { $0.bookID < $1.bookID }
    }

    /// 読み込みの 1 冊ぶん。行があれば `overwrite` のときだけ書き換え(その場で ―― 開いているビューアは気づかず次のページ送りで位置を書き戻す。表 B の E8 上書き)、
    /// 無ければ作る。書いたら true。保存は `saveImported` でまとめて。
    /// - Returns: (書いたか, 上書きで表示設定(読み方向・見開き)が変わったか ―― 変わった本は `saveImported` の後に知らせる。V2)。
    func applyImported(_ value: Value, overwrite: Bool) -> (written: Bool, displayChanged: Bool) {
        if let row = rowsByBookID()[value.bookID] {
            guard overwrite else { return (false, false) }
            let displayChanged = row.displayModeRaw != value.displayModeRaw || row.readingDirectionRaw != value.readingDirectionRaw
            write(value, into: row)
            return (true, displayChanged)
        }
        _ = create(value)
        return (true, false)
    }

    /// 読み込みの途中・最後の保存(途中で譲るたびに保存する ―― 譲っている間のビューアの書き込みも一緒に書かれる。以前と同じ)。
    func saveImported() {
        storage.save("applyImported()")
    }

    // MARK: - 内部

    private func write(_ value: Value, into row: BookReadingState) {
        row.lastPageIndex = value.lastPageIndex
        row.lastPageKey = value.lastPageKey
        row.displayModeRaw = value.displayModeRaw
        row.readingDirectionRaw = value.readingDirectionRaw
        row.scalingModeRaw = value.scalingModeRaw
        row.updatedAt = value.updatedAt
        row.recordedPageCount = value.recordedPageCount
        row.recordedSourceModificationDate = value.recordedSourceModificationDate
        row.recordedSourceFileSize = value.recordedSourceFileSize
        row.isAtLastPage = value.isAtLastPage
    }

    private func removeFromCache(_ row: BookReadingState) {
        guard let cached = cachedRowsByBookID else { return }
        if cached[row.bookID] === row {
            // 同じ本の 2 つ目の行(起こせない ―― V6)があれば、次に読むときに全件から選び直す。
            cachedRowsByBookID = nil
        }
    }

    private func postDeletion(_ bookIDs: Set<String>) {
        NotificationCenter.default.post(
            name: .bookReadingStatesDidDelete, object: nil,
            userInfo: [BookReadingStateDeletionNotification.bookIDsUserInfoKey: bookIDs]
        )
    }
}
