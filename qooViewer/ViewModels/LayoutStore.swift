import Foundation
import SwiftData
import Combine

/// 本の内容が前回保存時から差し替わっていそうかどうかの判定結果。
/// LayoutStore.checkContentReplacement(book:)が返す。
///
/// 設計コンセプト2.5節: ページ数が一致している場合(更新日時・ファイルサイズのみ不一致)は
/// 「そのまま適用する/破棄する」の2択、ページ数自体が異なる場合は「破棄する」のみを提示する
/// (ファイル名キーの誤対応を避けるため)。呼び出し側(ビューア起動シーケンス)がこの結果に
/// 応じて確認ダイアログの選択肢を出し分ける。
enum LayoutContentReplacementStatus: Equatable {
    /// 差し替えの疑いなし。この本にレイアウト設定自体が存在しない場合もこれを返す
    /// (保護すべきデータが無いため確認不要)。
    case unaffected
    /// 差し替えの疑いあり。
    case possiblyReplaced(pageCountMatches: Bool)
}

/// ページレイアウト設定(BookLayoutSettings: 本全体の設定、PageLayoutOverride: ページ単位の設定)の
/// 永続化・操作を、特定の本に限らず横断的に担当する。BookmarkStoreと同じ設計(SwiftDataを
/// 直接操作し、変更をNotification.Name.layoutDataDidChange経由で他のウインドウ/
/// ViewerViewModelへ伝える)を踏襲する。
///
/// このクラス自体は「本を開いているかどうか」を意識しない。今開いている本への反映は
/// ViewerViewModel側がlayoutDataDidChangeを購読して行う(Bookmark.swift/BookmarkStoreの
/// bookmarksDidChangeと同じ考え方)。
@MainActor
final class LayoutStore: ObservableObject {
    private let modelContext: ModelContext

    /// 「レイアウト情報がある本」のbookID一覧(4.1節の絞り込みドロップダウン用)。
    /// 本全体設定(BookLayoutSettings)が「実質的に空」(isBookLevelSettingEmpty)で、かつ
    /// ページ単位設定(PageLayoutOverride)も1件も無い本は含めない(EPUBロックのキャッシュだけの
    /// 行など、ユーザー由来のデータが実質無い本を「レイアウト情報がある本」として数えないため)。
    /// LayoutStoreは(BookmarkStoreと異なり)アプリ全体で共有される単一インスタンスとして
    /// ViewerViewModelにも直接渡されるため、すべての変更がこのインスタンスを経由する。
    /// そのためBookmarkStoreのような通知の自己購読は不要で、各更新メソッドの最後で
    /// (saveAndNotify経由で)refreshLayoutBookID(_:)を呼ぶだけで常に最新の状態を保てる。
    @Published private(set) var layoutBookIDs: Set<String> = []

    /// bookLayoutSettings(forBookID:)/pageOverrides(forBookID:)等が呼ばれるたびに絞り込み無しの
    /// 全件フェッチをやり直さずに済むよう、全件フェッチ結果をbookIDで引ける形にしてキャッシュ
    /// しておく。nilは「キャッシュ未構築(次回読み取り時にフェッチが必要)」を表す。
    ///
    /// このクラスがBookLayoutSettings/PageLayoutOverrideの唯一の書き込み口であり
    /// (このファイル冒頭のコメント参照。modelContextはBookmarkStore、
    /// およびContentView/ViewerViewModel側の`@Environment(\.modelContext)`とも同じ単一の
    /// ModelContext(modelContainer.mainContext)を共有しているが、BookLayoutSettings/
    /// PageLayoutOverrideへ書き込むのはこのストアだけ)、insert/deleteのたびにこのキャッシュ
    /// 自身を同じ内容へ更新している。そのため「挿入/削除した直後、save()より前に読み直す」場合
    /// (#if DEBUGの診断ログ等)も含めて、常にmodelContext.fetch()を直接呼んでいた場合と同じ
    /// 結果になる。
    ///
    /// 経緯: 以前は`[BookLayoutSettings]`/`[PageLayoutOverride]`という平坦な配列で持ち、
    /// insert/deleteのたびにinvalidateLayoutCaches()でまるごと捨てて、次のアクセスで全件を
    /// フェッチし直していた。この方式だと、ページ単位のレイアウトを1ページ書き換えるだけでも
    /// 全PageLayoutOverride行のフェッチ+SwiftDataオブジェクトの再生成が発生する。ページ単位設定を
    /// 多数持つ本が増えるほど、1回の編集操作のコストが「アプリ全体の行数」に比例して重くなって
    /// いくため、捨てて取り直すのをやめ、書き込んだぶんだけをキャッシュへ反映する形に変えた。
    /// あわせてbookIDをキーにした辞書にすることで、bookLayoutSettings(forBookID:)/
    /// pageOverrides(forBookID:)の線形探索も無くしている。
    ///
    /// なお「絞り込み無しで全件フェッチしてからSwift側で振り分ける」という方針自体は変えて
    /// いない(#Predicateでの絞り込みフェッチが誤って0件を返す不具合を避けるため。詳細は
    /// bookLayoutSettings(forBookID:)のコメント参照)。辞書はその全件フェッチ結果を
    /// Swift側で仕分けたものにすぎない。
    private var cachedSettingsByBookID: [String: BookLayoutSettings]?
    private var cachedOverridesByBookID: [String: [PageLayoutOverride]]?
    /// bookID → その本のPageRotationOverride行(ページごとの画像の向き。2026-11-23)。考え方は上の2つと同じ。
    private var cachedRotationsByBookID: [String: [PageRotationOverride]]?

    /// コレクション表紙の元画像の保管庫(CollectionCoverSourceStore)。
    /// **テストは必ず一時フォルダを指すものを渡すこと**(既定は実際のアプリの保存先)。
    let coverSourceStore: CollectionCoverSourceStore

    /// 手がかり(窓口 C の記録)。
    var records: ItemRecords { ItemRecords(modelContext: modelContext) }

    /// 保存データの行の窓口(読書位置を読む。2026-12-14 の段 1)。`records`(項目ごとの記録)とは別のもの。
    let rows: Records

    init(modelContext: ModelContext, rows: Records, coverSourceStore: CollectionCoverSourceStore = .init()) {
        self.modelContext = modelContext
        self.rows = rows
        self.coverSourceStore = coverSourceStore
        rebuildLayoutBookIDs()
    }

    /// bookID → その本のBookLayoutSettings行。同じbookIDの行が万一複数あった場合は、更新日の新しい行を採る
    /// (同じ日時なら先に読んだ行。重なった行は消さない)。行の窓口 `Records.rows` と同じ選び方(2026-12-14、計画の I10 ――
    /// 以前はフェッチ順で最初の1件で、順は決まっていないので起動ごとに変わりえた)。
    private func settingsByBookID() -> [String: BookLayoutSettings] {
        if let cachedSettingsByBookID { return cachedSettingsByBookID }
        let fetched = (try? modelContext.fetch(FetchDescriptor<BookLayoutSettings>())) ?? []
        var byBookID: [String: BookLayoutSettings] = [:]
        byBookID.reserveCapacity(fetched.count)
        for settings in fetched {
            if let chosen = byBookID[settings.bookID], chosen.updatedAt >= settings.updatedAt { continue }
            byBookID[settings.bookID] = settings
        }
        cachedSettingsByBookID = byBookID
        return byBookID
    }

    /// bookID → その本のPageLayoutOverride行(順不同)。
    private func overridesByBookID() -> [String: [PageLayoutOverride]] {
        if let cachedOverridesByBookID { return cachedOverridesByBookID }
        let fetched = (try? modelContext.fetch(FetchDescriptor<PageLayoutOverride>())) ?? []
        let grouped = Dictionary(grouping: fetched, by: \.bookID)
        cachedOverridesByBookID = grouped
        return grouped
    }

    /// bookID → その本のPageRotationOverride行(順不同)。
    private func rotationsByBookID() -> [String: [PageRotationOverride]] {
        if let cachedRotationsByBookID { return cachedRotationsByBookID }
        let fetched = (try? modelContext.fetch(FetchDescriptor<PageRotationOverride>())) ?? []
        let grouped = Dictionary(grouping: fetched, by: \.bookID)
        cachedRotationsByBookID = grouped
        return grouped
    }

    /// 絞り込み無しの全BookLayoutSettings(順不同)。特定のbookIDに閉じない横断的な検索
    /// (ファイルノード識別子での照合など)にだけ使う。bookIDが分かっている場合は
    /// bookLayoutSettings(forBookID:)を使うこと。
    private func allBookLayoutSettings() -> [BookLayoutSettings] {
        Array(settingsByBookID().values)
    }

    /// 新規insertしたBookLayoutSettingsをキャッシュへ反映する(キャッシュ未構築なら何もしない。
    /// 次回の読み取り時にフェッチで拾われるため)。
    private func cacheInsertedSettings(_ settings: BookLayoutSettings) {
        cachedSettingsByBookID?[settings.bookID] = settings
    }

    /// 新規insertしたPageLayoutOverrideをキャッシュへ反映する。
    private func cacheInsertedOverride(_ override: PageLayoutOverride) {
        guard cachedOverridesByBookID != nil else { return }
        cachedOverridesByBookID?[override.bookID, default: []].append(override)
    }

    /// deleteしたPageLayoutOverrideをキャッシュから取り除く。
    private func cacheRemovedOverrides(_ removed: [PageLayoutOverride], forBookID bookID: String) {
        guard cachedOverridesByBookID != nil, !removed.isEmpty else { return }
        let removedIdentities = Set(removed.map { ObjectIdentifier($0) })
        let remaining = (cachedOverridesByBookID?[bookID] ?? []).filter {
            !removedIdentities.contains(ObjectIdentifier($0))
        }
        cachedOverridesByBookID?[bookID] = remaining.isEmpty ? nil : remaining
    }

    /// 起動時(init)と全件削除後にだけ使う、layoutBookIDsの全件再構築。通常の書き込み経路は
    /// refreshLayoutBookID(_:)で変更のあった1冊分だけを更新する。
    private func rebuildLayoutBookIDs() {
        var ids = Set(settingsByBookID().values.filter { !$0.isBookLevelSettingEmpty }.map(\.bookID))
        ids.formUnion(overridesByBookID().keys)
        ids.formUnion(rotationsByBookID().keys)
        layoutBookIDs = ids
    }

    /// 1冊分のlayoutBookIDsへの所属を更新する。実際に所属が変わったときだけ代入することで、
    /// @Publishedによる不要な再描画も避ける。
    private func refreshLayoutBookID(_ bookID: String) {
        let hasBookLevelData = settingsByBookID()[bookID].map { !$0.isBookLevelSettingEmpty } ?? false
        let hasPageLevelData = !(overridesByBookID()[bookID] ?? []).isEmpty
            || !(rotationsByBookID()[bookID] ?? []).isEmpty
        let shouldContain = hasBookLevelData || hasPageLevelData
        guard shouldContain != layoutBookIDs.contains(bookID) else { return }
        if shouldContain {
            layoutBookIDs.insert(bookID)
        } else {
            layoutBookIDs.remove(bookID)
        }
    }

    /// bookIDからこの本のURLを解決する(セキュリティスコープ付きブックマークがあればそれを解決し、実際にファイル/
    /// フォルダがまだ存在するか確認する。無ければbookIDの素のパスへフォールバックする)。
    ///
    /// ブックマークの解決と存在確認は、対象が未接続の外付け/ネットワークボリュームを
    /// 指していると秒単位ブロックしうるため、**`FileIO` の上から呼ぶ**(`nonisolated`に
    /// してある(このプロジェクトの既定のアクター隔離はMainActorのため、明示しないと
    /// メインアクター限定になってしまう。Services/ArchiveReading.swift冒頭のコメント参照)。
    /// DBを読む部分(bookLayoutSettings)は呼び出し側がメインアクターで済ませ、ここへは
    /// Sendableな値だけを渡す。メインから同期に解く版(`resolvedURL(forBookID:)`)は、呼び出し元がすべて `FileIO` へ移ったので
    /// 2026-10-11 の規約監査で外した(ほかのストアの同期の解決 ―― `resolvedURL(matching:)` など ―― も同じ)。
    ///
    /// `purpose`: 利用者が開く操作なら `.userOpen`(繋がっていないボリュームへ繋ぎに行く)。既定は繋ぎに行かない(BookmarkResolution)。
    /// `volumeUUID`: 記録したボリューム(繋がっていなければ記録したパスに触らない)。何冊も続けて解くときは `volumes` を 1 つ作って渡す。
    nonisolated static func resolvedURL(
        bookmarkData: Data?, bookID: String, volumeUUID: String? = nil, purpose: BookmarkResolution.Purpose = .background,
        volumes: ItemStatus.Volumes = .current()
    ) -> URL? {
        // 場所の割り出しは窓口 C(`BookURLResolver` と同じ写し方)。
        BookURLResolver.resolvedURL(
            .init(bookID: bookID, bookmark: bookmarkData, volumeUUID: volumeUUID), purpose: purpose, volumes: volumes)
    }

    /// ユーザー要望: レイアウト設定が付いている本が、同一ボリューム内で移動・リネームされた
    /// 場合でも設定を引き継げるようにしたい(ボリュームを跨いだ移動は諦める)。
    ///
    /// 現在のbookID(パス)でBookLayoutSettingsが1件でも見つかれば、移動していない(または
    /// 既に追従済み)とみなして何もしない。見つからない場合、この本のファイルノード識別子と
    /// 一致するBookLayoutSettingsを探し、見つかればそのbookIDと、同じ旧bookIDを持つ
    /// PageLayoutOverride(ページ単位設定)のbookIDをまとめて現在のパスへ書き換える。
    /// AppState.open(url:)から、本を開くたびに呼ばれる想定。
    /// - Returns: 付け替えた元の `bookID`(複数あれば 1 つ)。付け替えなかったら nil。AppState が読書位置を同じ先へ付け替えるのに使う。
    @discardableResult
    /// - Parameter candidates: この本と同じファイルノードを指す記録の鍵(呼び出し側が窓口 C の `ItemRecords.keys(sharing:)` で
    ///   1 回だけ引いて、4 つのストアへ同じ値を渡す)。以前は各ストアが自分の行の識別子の写しと比べていた。
    func reconcileBookIDIfMoved(book: MangaBook, candidates: [String]) -> String? {
        guard bookLayoutSettings(forBookID: book.id) == nil else { return nil }
        // 候補が複数ある(同じiノードを指す行が、過去のパスぶん複数残っている)場合に備えて、
        // 最後に使われた行(updatedAtが最新のもの)を選ぶ。以前は全件フェッチ結果の先頭を
        // 採っていたが、キャッシュを辞書にした結果この順序が不定になったため、明示的な基準に
        // 置き換えている。
        let settings = settingsByBookID()
        guard let matched = candidates.filter({ $0 != book.id }).compactMap({ settings[$0] })
            .max(by: { $0.updatedAt < $1.updatedAt })
        else { return nil }

        let oldBookID = matched.bookID
        let movedOverrides = overridesByBookID()[oldBookID] ?? []
        let movedRotations = rotationsByBookID()[oldBookID] ?? []
        matched.bookID = book.id
        // 更新日は進めない(付け替えは利用者の編集ではない。アプリの中の移動の `applyBookRelocation` と行の窓口の `rekeyBooks` と同じ ――
        // 2026-12-14、計画の I11。以前は今にしていて、「ブックマーク・レイアウトの編集」の一覧のこの本の日付が開いた時刻に変わった)。
        // フォルダの本はページの鍵も付け替える(PageKeyRelocation の型コメント)。
        Self.relocatePageKeys(of: matched, fromBookID: oldBookID, toBookID: book.id)
        for override in movedOverrides {
            override.bookID = book.id
            if let key = PageKeyRelocation.relocated(override.pageKey, fromBookID: oldBookID, toBookID: book.id) {
                override.pageKey = key
            }
            override.compositeKey = PageLayoutOverride.makeCompositeKey(bookID: book.id, pageKey: override.pageKey)
        }
        for rotation in movedRotations {
            rotation.bookID = book.id
            if let key = PageKeyRelocation.relocated(rotation.pageKey, fromBookID: oldBookID, toBookID: book.id) {
                rotation.pageKey = key
            }
        }
        // bookIDはキャッシュ辞書のキーそのものなので、書き換えたぶんを旧キーから新キーへ移す
        // (行の追加・削除と違い、ここだけはキーの引っ越しになる)。
        cachedSettingsByBookID?[oldBookID] = nil
        cachedSettingsByBookID?[book.id] = matched
        if cachedOverridesByBookID != nil, !movedOverrides.isEmpty {
            cachedOverridesByBookID?[oldBookID] = nil
            cachedOverridesByBookID?[book.id, default: []].append(contentsOf: movedOverrides)
        }
        if cachedRotationsByBookID != nil, !movedRotations.isEmpty {
            cachedRotationsByBookID?[oldBookID] = nil
            cachedRotationsByBookID?[book.id, default: []].append(contentsOf: movedRotations)
        }
        // 旧bookIDも「レイアウト情報がある本」から外す必要があるため、saveAndNotifyが面倒を見る
        // 新bookIDとは別に明示的に更新する。
        refreshLayoutBookID(oldBookID)
        saveAndNotify(bookID: book.id)
        return oldBookID
    }

    /// 本ごとの設定が持つページの鍵(書き出し用のカバー・コレクション表紙・ページの並べ替え)を付け替える。
    ///
    /// 並べ替え(`pageOrderOverride`)は 2026-09-21 の最初の版で漏れていた(同日の監査の M1)。鍵が合わないと EffectivePageOrder が
    /// 黙って正準順へ戻し、ページ単位の見開きの指定(こちらは付いてくる)が別の並びに当たって組み合わせが崩れた。
    private static func relocatePageKeys(of row: BookLayoutSettings, fromBookID old: String, toBookID new: String) {
        if let key = row.coverPageKey.flatMap({ PageKeyRelocation.relocated($0, fromBookID: old, toBookID: new) }) {
            row.coverPageKey = key
        }
        if let key = row.shelfCoverPageKey.flatMap({ PageKeyRelocation.relocated($0, fromBookID: old, toBookID: new) }) {
            row.shelfCoverPageKey = key
        }
        rewritePageOrder(of: row) { PageKeyRelocation.relocated($0, fromBookID: old, toBookID: new) }
    }

    /// 並べ替えの鍵を 1 つずつ書き換える(`rewrite` が nil を返した鍵はそのまま)。何も変わらなければ書かない。
    /// 書き換えた結果が既にある鍵と重なったら、先に出てきたほうを残す(並びに同じページが 2 回出ないように)。
    private static func rewritePageOrder(of row: BookLayoutSettings, _ rewrite: (String) -> String?) {
        guard let order = row.pageOrderOverride else { return }
        var changed = false
        var seen: Set<String> = []
        var rewritten: [String] = []
        rewritten.reserveCapacity(order.count)
        for key in order {
            let new = rewrite(key) ?? key
            if new != key { changed = true }
            if seen.insert(new).inserted {
                rewritten.append(new)
            } else {
                changed = true
            }
        }
        guard changed else { return }
        row.pageOrderOverride = rewritten
    }

    /// 付け替え漏れのページの鍵を直す(`PageKeyRelocation.repairs`。2026-09-21 より前に移したフォルダの本)。本を開いてページが分かった
    /// 時点で呼ぶ(AppState.open)。直すものが無ければ何も書かない。
    func repairStalePageKeys(forBookID bookID: String, currentPageKeys: [String]) {
        let row = bookLayoutSettings(forBookID: bookID)
        // 重なった行も含めて全部を直す(`pageOverrides(forBookID:)` はページごとに 1 行に絞るので使わない)。
        let overrides = overridesByBookID()[bookID] ?? []
        let rotations = rotationsByBookID()[bookID] ?? []
        let keys = overrides.map(\.pageKey) + rotations.map(\.pageKey)
            + [row?.coverPageKey, row?.shelfCoverPageKey].compactMap { $0 } + (row?.pageOrderOverride ?? [])
        let repairs = PageKeyRelocation.repairs(forStaleKeys: keys, bookID: bookID, currentPageKeys: currentPageKeys)
        guard !repairs.isEmpty else { return }
        // 直した先の鍵にもう行があるページは触らない(`compositeKey` が重なる)。
        var taken = Set(overrides.map(\.pageKey))
        for override in overrides {
            guard let key = repairs[override.pageKey], !taken.contains(key) else { continue }
            taken.insert(key)
            override.pageKey = key
            override.compositeKey = PageLayoutOverride.makeCompositeKey(bookID: bookID, pageKey: key)
        }
        var takenByRotations = Set(rotations.map(\.pageKey))
        for rotation in rotations {
            guard let key = repairs[rotation.pageKey], !takenByRotations.contains(key) else { continue }
            takenByRotations.insert(key)
            rotation.pageKey = key
        }
        if let row {
            if let key = row.coverPageKey.flatMap({ repairs[$0] }) { row.coverPageKey = key }
            if let key = row.shelfCoverPageKey.flatMap({ repairs[$0] }) { row.shelfCoverPageKey = key }
            Self.rewritePageOrder(of: row) { repairs[$0] }
        }
        saveAndNotify(bookID: bookID)
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> {
        Set(settingsByBookID().keys).union(overridesByBookID().keys).union(rotationsByBookID().keys)
    }

    /// アプリ自身が移した・名前を変えた本のレイアウト(本ごとの設定とページ単位の指定)を新しいパスへ付け替える
    /// (BookRelocationPlan の型コメント)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        let settings = settingsByBookID()
        let overrides = overridesByBookID()
        let rotations = rotationsByBookID()
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。
        let moves = plan.moves(
            present: Set(settings.keys).union(overrides.filter { !$0.value.isEmpty }.keys)
                .union(rotations.filter { !$0.value.isEmpty }.keys)
        )
        var relocated = 0
        for (old, new) in moves {
            if let row = settings[old] {
                row.bookID = new
                // フォルダの本はページの鍵も付け替える(PageKeyRelocation の型コメント)。
                Self.relocatePageKeys(of: row, fromBookID: old, toBookID: new)
                // 付け替え先の手がかり(`plan.locators`)は記録の側(`ItemRecords.rekey`)が 1 回で書く。
            }
            for override in overrides[old] ?? [] {
                override.bookID = new
                if let key = PageKeyRelocation.relocated(override.pageKey, fromBookID: old, toBookID: new) { override.pageKey = key }
                override.compositeKey = PageLayoutOverride.makeCompositeKey(bookID: new, pageKey: override.pageKey)
            }
            for rotation in rotations[old] ?? [] {
                rotation.bookID = new
                if let key = PageKeyRelocation.relocated(rotation.pageKey, fromBookID: old, toBookID: new) { rotation.pageKey = key }
            }
            relocated += 1
        }
        guard relocated > 0 else { return 0 }
        do {
            try modelContext.save()
            lastSaveErrorMessage = nil
        } catch {
            lastSaveErrorMessage = "qooViewer: LayoutStore.applyBookRelocation() failed: \(error)"
        }
        // 鍵(bookID)を書き換えたので、辞書のキャッシュは捨てて読み直す。
        cachedSettingsByBookID = nil
        cachedOverridesByBookID = nil
        cachedRotationsByBookID = nil
        rebuildLayoutBookIDs()
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: self,
            userInfo: [BookRelocationPlan.relocatedBookIDsUserInfoKey: BookRelocationPlan.relocatedBookIDs(moves)]
        )
        return relocated
    }

    // MARK: - 本全体の設定(BookLayoutSettings)

    /// 指定したbookIDのBookLayoutSettingsを取得する(存在しなければnil。新規作成はしない)。
    /// 「ブックマーク・レイアウトの編集」ウインドウのように、今開いていない本も含めて
    /// 読み取り専用で参照したい場合に使う。
    ///
    /// 以前は#Predicate<BookLayoutSettings> { $0.bookID == bookID }でSwiftData側に絞り込みを
    /// 任せていたが、「レイアウトを変更した直後、bookIDで絞り込んだフェッチだけが0件を返す
    /// (絞り込み無しの全件フェッチでは正しく該当行が見つかる)」という不具合が実機で確認された
    /// (ユーザー報告: 変更後も「レイアウト情報がある」の絞り込みや「レイアウトを全削除」ボタンの
    /// 有効化は正しく機能する=layoutBookIDsを組み立てる絞り込み無し全件フェッチは正しい一方、
    /// この関数のような#Predicateでの絞り込みフェッチだけが空を返す)。#Predicateのクロージャ内で
    /// キャプチャしたローカル変数(bookID)が、比較対象のモデル側プロパティ名($0.bookID)と
    /// 同名であることが関係している可能性が高い。原因の詳細な特定はできていないが、
    /// rebuildLayoutBookIDsと同じ「絞り込み無しで全件取得し、Swift側で振り分ける」方式に
    /// 統一することで確実に回避する(全件フェッチの結果をbookIDで引ける辞書にしてあるだけで、
    /// SwiftDataへ絞り込みを任せていない点は変わらない。settingsByBookID()参照)。
    func bookLayoutSettings(forBookID bookID: String) -> BookLayoutSettings? {
        settingsByBookID()[bookID]
    }

    /// この本を最後にビューアでどう表示していたか(`BookReadingState` の読み方向・見開き/単ページ)。行が無ければ nil。
    ///
    /// ビューアの読み方向・見開きの切り替えは、本ごとの上書き(`BookLayoutSettings`)が**既にある本にしか**書き戻さず、
    /// 無い本では `BookReadingState` にだけ保存する(`ViewerViewModel.toggleReadingDirection()`)。本を開いていない場所
    /// ―― 書き出しウインドウ・ブックマークとレイアウトの編集ウインドウ ―― が「上書きが無ければ環境設定の既定」で済ませると、
    /// r キーで左開きに直して読んでいた本が既定の右開きとして扱われる(2026-09-26 の点検で見つけた)。その間に挟むための値。
    /// 行は窓口の写しから(重なっていれば更新日の新しい行 ―― I10。以前は全件フェッチの最初の行)。
    func lastShownDisplaySettings(forBookID bookID: String)
        -> (readingDirection: ReadingDirection, displayMode: DisplayMode)?
    {
        guard let state = rows.rows(ReadingStateRow.self, bookID: bookID).first?.row else { return nil }
        return (state.readingDirection, state.displayMode)
    }

    /// `lastShownDisplaySettings` の値(`BookReadingState` の読み方向・見開き/単ページ)が変わった、という知らせ。userInfo の
    /// "bookID" はその本。出すのはビューア(`ViewerViewModel.persistState`)で、受けるのは本を開いていない画面(ブックマークと
    /// レイアウトの編集ウインドウの右ペイン)。2026-10-04 の監査 BE-5: `BookReadingState` には変更の知らせが無く、上書きの無い本を
    /// r キーで左開きに直しても、開いていた右ペインは「右開き」のまま、見開き右/左を右開きとして計算して書いた。
    /// `.layoutDataDidChange` は使わない ―― あちらを受けるもの(開いている全冊のビューア・書き出しウインドウの読み直し・カバー名の
    /// 控え)は、ページをめくるたびに出るこの値に関わらない。
    static let lastShownDisplaySettingsDidChange = Notification.Name("qooViewer.lastShownDisplaySettingsDidChange")

    /// bookIDに対応するBookLayoutSettingsを取得し、無ければ新規作成して返す(挿入済み、
    /// 未保存)。新規作成時は、現在のbookの指紋を記録しておく(以後の差し替え検知の基準になる)。
    /// 実際に何らかのレイアウトデータを書き込む直前にだけ呼ぶ(単に「参照したいだけ」の場合は
    /// bookLayoutSettings(forBookID:)を使う。空のBookLayoutSettings行を作るだけの副作用を
    /// 避けるため)。
    ///
    /// かつてここには、同じbookIDの行が重複していないかを確認するための診断用ログ
    /// (全BookLayoutSettings行のbookID一覧を毎回joinして出力するもの)を仕込んでいたが、
    /// 疑っていた「フェッチが直前の挿入を見落とす」という筋ではなく@Attribute(.unique)が
    /// 真因だったと判明し(lastSaveErrorMessageのコメント参照)、既に対処済みのため撤去した。
    /// 呼ばれるたびに全行を走査して文字列を組み立てる計装だったため、残しておくと
    /// DEBUGビルドでの編集操作がデータ量に比例して重くなる。
    private func existingOrNewSettings(for book: MangaBook) -> BookLayoutSettings {
        if let existing = bookLayoutSettings(forBookID: book.id) {
            return existing
        }
        // 識別子・指紋・ブックマークは、本を開いたときにメインの外で求めたもの(`MangaBook.sourceFacts`。2026-10-11 の規約監査 ――
        // 以前はここでメインで 3 回元ファイルに問い合わせ、EPUB/PDF を初めて開くときは最初の見開きを読む前に走っていた)。
        let created = BookLayoutSettings(bookID: book.id)
        let fingerprint = ContentFingerprint.current(for: book)
        created.recordedPageCount = fingerprint.pageCount
        created.recordedSourceModificationDate = fingerprint.modificationDate
        created.recordedSourceFileSize = fingerprint.fileSize
        // セキュリティスコープ付きブックマークを一緒に保存しておく(ViewerViewModel.addBookmarkと
        // 同じ理由。「ブックマーク・レイアウトの編集」ウインドウから、ブックマークを1件も
        // 持たない本のサムネイルを読み込むために必要。今この本を開けている=このURLへの
        // アクセス権を持っている、という前提で開いたときに作ってある)。手がかりは行ではなく記録へ(窓口 C)。
        ItemRecords(modelContext: modelContext).register(book.id, anchors: book.recordAnchors, owner: .layout)
        modelContext.insert(created)
        cacheInsertedSettings(created)
        return created
    }

    /// `existingOrNewSettings(for:)`の、**本を読み込まずに**行を用意する版。
    ///
    /// コレクション(改善要望5)は本を開かずにカバーの位置を指定できる ―― ウェルカム画面の
    /// メタデータ編集シートも「メタデータの編集」ウインドウも、対象の本を開かないまま
    /// 属性を書く。そのため、MangaBookを必要とする既存の版は使えない。
    ///
    /// 違いは差し替え検知の指紋(recordedPageCount等)を記録しないことだけ。ページ数は本を
    /// 読まないと分からないためで、**中途半端な指紋を書くくらいなら書かない**
    /// (指紋が無い行はcheckContentReplacementが「判定できない」として扱う。実際にその本を
    /// 開いたときに既存の経路が埋める)。
    ///
    /// 手がかり(識別子とブックマーク)は呼び出し側が**メインの外で**作って渡す(`BookRowAnchors.gather`。2026-10-11 の規約監査 ――
    /// 以前は本の URL を受け取り、ここでメインで作っていた。書き出しウインドウ・メタデータの編集ウインドウのカバー列から呼ばれ、
    /// ネットワークの本では 1 回ごとに往復を待った)。
    private func existingOrNewSettings(forBookID bookID: String, anchors: BookRowAnchors?) -> BookLayoutSettings {
        if let existing = bookLayoutSettings(forBookID: bookID) {
            return existing
        }
        let created = BookLayoutSettings(bookID: bookID)
        // 手がかりは行ではなく記録へ(窓口 C)。
        ItemRecords(modelContext: modelContext).register(bookID, anchors: anchors, owner: .layout)
        modelContext.insert(created)
        cacheInsertedSettings(created)
        return created
    }

    /// カバーの切り出し位置(始端/中央/終端、nil = そのライブラリの設定に従う)を本ごとに
    /// 記録する(ユーザー要望 2026-09-09。BookLayoutSettings.coverCropAnchorRawのコメント参照)。
    ///
    /// カバー画像そのものの指定(setCoverPageKey/setExternalCover)とは独立していて、
    /// 「カバーを既定に戻す」(clearCoverOverride)でも消えない。
    ///
    /// この変更で**カバーを作り直す必要は無い** ―― 保存してあるのは切っていない画像で、
    /// 枠へ合わせるのは表示のたびに行う(CoverImageResolver.cropped(_:to:anchor:)のコメント参照)。
    func setCoverCropAnchor(forBookID bookID: String, anchors: BookRowAnchors?, anchor: CoverCropAnchor?) {
        // 「自動のままにする」という指定で、まだ1行も無い本に空の行を作らない。
        guard anchor != nil || bookLayoutSettings(forBookID: bookID) != nil else { return }
        let settings = existingOrNewSettings(forBookID: bookID, anchors: anchors)
        guard settings.coverCropAnchor != anchor else { return }
        settings.coverCropAnchor = anchor
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// コレクション表紙の抽出(CoverImageResolver)がメインアクターの外で使う値を、DBから1つの
    /// 値へ写し取る。**読むのはshelfCover*の列**で、書き出し用のカバー画像とは無関係
    /// (2026-09-11に分離。BookLayoutSettingsの型コメント参照)。
    ///
    /// **切り出しに関する値は入らない**(読み方向も、位置の指定も)。表紙は切らずに保存し、
    /// 枠へ合わせるのは表示のたびに行うようになったため、抽出が要るのは「どの画像か」だけ。
    func shelfCoverSnapshot(forBookID bookID: String) -> CoverImageResolver.OverrideSnapshot {
        let settings = bookLayoutSettings(forBookID: bookID)
        let excludedKeys = Set(
            pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
        )
        return CoverImageResolver.OverrideSnapshot(
            coverPageKey: settings?.shelfCoverPageKey,
            imageFileURL: settings?.shelfCoverImageFileName
                .flatMap { coverSourceStore.url(forFileName: $0) },
            pageOrderOverride: settings?.pageOrderOverride,
            excludedKeys: excludedKeys,
            pageRotations: pageRotations(forBookID: bookID)
        )
    }

    func setReadingDirectionOverride(for book: MangaBook, _ direction: ReadingDirection?) {
        let settings = existingOrNewSettings(for: book)
        settings.readingDirectionOverride = direction
        settings.updatedAt = Date()
        saveAndNotify(bookID: book.id)
    }

    func setForcedDisplayMode(for book: MangaBook, _ mode: DisplayMode?) {
        let settings = existingOrNewSettings(for: book)
        settings.forcedDisplayMode = mode
        settings.updatedAt = Date()
        saveAndNotify(bookID: book.id)
    }

    /// ユーザー要望: 古いスキャン本(紙の黄ばみ等)を、きっちりした白黒に見えるよう補正する機能の
    /// 本単位でのON/OFF。ViewerViewModel.toggleContrastCorrectionから呼ばれる。
    func setContrastCorrectionEnabled(for book: MangaBook, _ enabled: Bool) {
        let settings = existingOrNewSettings(for: book)
        settings.contrastCorrectionEnabled = enabled
        settings.updatedAt = Date()
        saveAndNotify(bookID: book.id)
    }

    /// ページ順序の補正(2.3節)。nilを渡すと自然順ソートに戻す(4.3節「表示順を初期化する」)。
    /// レイアウトを保存した本の**並びを固定する**(必要なときだけ)。
    ///
    /// ページごとのレイアウト(単ページ/見開き右/見開き左)は「隣のページとの関係」で定義されて
    /// いるため、並びが変わると各ページの状態は残っていても**組み合わせが変わる**。ユーザーが
    /// 作ったレイアウトをそのまま維持するには、並び自体を固定する必要がある。
    ///
    /// 固定にはユーザーの並べ替え(pageOrderOverride)をそのまま使う。鍵の配列なので、名前の
    /// 照合が変わっても影響を受けない。解除は既存の「ページ順を初期化する」がそのまま使える。
    ///
    /// ■ 並び順の設定を撤去した後も残している理由(2026-09-13)
    /// 環境設定「並び順をFinderに揃える」が無くなり、表示順は常に正準順になった
    /// (PageOrder.swift冒頭)。それでも固定を続けるのは、正準順の照合
    /// (`localizedStandardCompare`)がロケール・OSの版に左右されうるから ―― 見開きの組み合わせを
    /// 作ったときの並びを鍵で持っておけば、照合の側が変わってもレイアウトは崩れない。
    /// 設定がOFFだった時代に焼いた固定も、そのまま効き続ける。
    ///
    /// **並びが実際に入れ替わりうる本にだけ行う。** 無関係な本にまで印を付けると「ページ順を
    /// 初期化する」が無用に有効化されたり、後から増えたページが末尾に付いたりする
    /// (PageOrder.differsByOrderSetting参照)。
    ///
    /// - Parameter allPageKeys: その本の全ページの鍵(除外ページも含む)。**順序は不問** ――
    ///   実際に焼き付ける並びは、この関数が表示順(正準順)で並べ直して決める。この関数が
    ///   動くのはpageOrderOverrideが無い本だけなので、ここで並べ直した結果は画面の並びと
    ///   必ず一致する。
    func pinPageOrderIfNeeded(for book: MangaBook, allPageKeys: [String]) {
        guard book.pageOrderSource == .fileName else { return }
        guard bookLayoutSettings(forBookID: book.id)?.pageOrderOverride == nil else { return }
        guard PageOrder.differsByOrderSetting(keys: allPageKeys) else { return }
        let pinned = allPageKeys.sorted { compareCanonicalPageOrder($0, $1) == .orderedAscending }
        setPageOrderOverride(for: book, pinned)
    }

    func setPageOrderOverride(for book: MangaBook, _ order: [String]?) {
        let settings = existingOrNewSettings(for: book)
        settings.pageOrderOverride = order
        settings.updatedAt = Date()
        saveAndNotify(bookID: book.id)
    }

    /// ユーザー要望: EPUB/PDFのファイル自身が持っているレイアウト情報を、その本を初めて開いた
    /// ときにDBへ取り込み、以降はDB上の情報に従う(ファイル側の情報はDBの初期値としてのみ扱う)。
    ///
    /// 取り込む対象は次の3つ。いずれも「まだDB側に値が無い項目だけ」を埋める(ユーザーが
    /// 先に編集ウインドウで設定していた場合、それをファイル側の値で上書きしない)。
    /// - 読み方向(EPUBのpage-progression-direction / PDFの/ViewerPreferences/Direction)
    /// - 見開き強制(EPUBのrendition:spread / PDFの/PageLayout)
    /// - EPUBのページ単位の見開き配置(spine itemrefのpage-spread-left/right、
    ///   rendition:page-spread-center)
    ///
    /// 取り込みは1冊につき1回だけ行う(BookLayoutSettings.didImportSourceLayout)。毎回行うと、
    /// ユーザーがDB側で変更した値が本を開き直すたびにファイル側の値へ戻ってしまう。
    ///
    /// 取り込むものが何も無い本(フォルダ・cbz等、ヒントもページ指定も持たない本)については、
    /// 空のBookLayoutSettings行を作らずに何もしない。「レイアウト情報がある本」の一覧
    /// (layoutBookIDs)へ、ユーザー由来のデータを持たない本が並んでしまうのを避けるため。
    ///
    /// ViewerViewModel.initの冒頭(prepareBookより前)から呼ぶこと。prepareBookはこの行の内容を
    /// 読んでページ順・除外を適用するため、取り込みが後になると初回だけ反映されない。
    func importSourceLayoutIfNeeded(for book: MangaBook) {
        let hint = book.sourceLayoutHint
        let spreadPages = book.pages.filter { $0.epubSpreadPosition != nil }
        let hasSomethingToImport = hint?.pageProgressionDirection != nil
            || hint?.forcedDisplayMode != nil
            || !spreadPages.isEmpty
        guard hasSomethingToImport else { return }
        // 既に取り込み済みなら何もしない(この判定のためだけに行を新規作成はしない)。
        if let existing = bookLayoutSettings(forBookID: book.id), existing.didImportSourceLayout { return }

        let settings = existingOrNewSettings(for: book)
        guard !settings.didImportSourceLayout else { return }

        if settings.readingDirectionOverrideRaw == nil, let direction = hint?.pageProgressionDirection {
            settings.readingDirectionOverride = direction
        }
        if settings.forcedDisplayModeRaw == nil, let mode = hint?.forcedDisplayMode {
            settings.forcedDisplayMode = mode
        }

        // ページ単位の見開き配置。既にその本・そのページの行がある場合は触らない
        // (ユーザーが先に設定していた内容を、ファイル側の指定で上書きしないため)。
        if !spreadPages.isEmpty {
            var existingKeys = Set(pageOverrides(forBookID: book.id).map(\.pageKey))
            for page in spreadPages {
                guard let state = page.epubSpreadPosition.map(PageLayoutState.init(epubSpreadPosition:)),
                      !existingKeys.contains(page.sortKey)
                else { continue }
                let override = PageLayoutOverride(bookID: book.id, pageKey: page.sortKey, state: state)
                modelContext.insert(override)
                cacheInsertedOverride(override)
                existingKeys.insert(page.sortKey)
            }
        }

        settings.didImportSourceLayout = true
        settings.updatedAt = Date()
        saveAndNotify(bookID: book.id)
    }

    // MARK: - カバー画像の上書き(EPUB出力用。ユーザー要望: カバー画像を選択・変更できるように
    // したい)

    /// カバー画像が上書き設定されている本のbookID一覧。読み方向やページ順の上書きが無くても、
    /// カバーだけ上書きしている本をEPUB出力ウインドウの対象一覧に含められるようにするため
    /// (EpubExportViewModel.reload参照。isBookLevelSettingEmptyはカバー関連のプロパティを
    /// 考慮していないため、layoutBookIDsだけでは拾えない)。
    func coverOverrideBookIDs() -> Set<String> {
        Set(allBookLayoutSettings().filter(\.hasCoverOverride).map(\.bookID))
    }

    /// 本に含まれる既存ページをカバーに指定する。displayNameは選択時点の「本の中での相対パス」
    /// (PageLocation.fullPath)を
    /// 呼び出し元(EPUB出力ウインドウのカバーピッカー)から渡してもらい、一覧のカバー列に
    /// 本を再読み込みせずに表示できるようキャッシュしておく。
    func setCoverPageKey(for book: MangaBook, pageKey: String, displayName: String) {
        applyCoverPageKey(
            to: existingOrNewSettings(for: book), bookID: book.id,
            pageKey: pageKey, displayName: displayName
        )
    }

    /// 上の、**本を読み込まずに**書く版(コレクションのメタデータ編集シート・「メタデータの編集」
    /// ウインドウのカバー列から使う。existingOrNewSettings(forBookID:anchors:)のコメント参照)。
    ///
    /// MangaBook版と別の入り口にしてあるのは、行を新しく作るときに差し替え検知の指紋を
    /// 記録できるかどうかだけが違うため ―― 本を開いている呼び出し元からその機会を奪わないよう、
    /// 実際の書き込みだけを下のapplyCoverPageKeyへ寄せてある。
    func setCoverPageKey(
        forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String
    ) {
        applyCoverPageKey(
            to: existingOrNewSettings(forBookID: bookID, anchors: anchors), bookID: bookID,
            pageKey: pageKey, displayName: displayName
        )
    }

    private func applyCoverPageKey(
        to settings: BookLayoutSettings, bookID: String, pageKey: String, displayName: String
    ) {
        settings.coverPageKey = pageKey
        settings.coverPageDisplayName = displayName
        settings.externalCoverPath = nil
        settings.externalCoverBookmarkData = nil
        settings.externalCoverFileName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// 本に含まれない専用ファイルをカバーに指定する。このファイルは本の一部として扱わない
    /// (LayoutStore/BookLoaderのどこからも参照しない)ため、ビューアのページ一覧には現れない。
    /// **本を読み込まずに**書く(setCoverPageKey(forBookID:anchors:pageKey:displayName:)と同じ事情)。画像のブックマークもメインの
    /// 外で作る(2026-10-11 の規約監査。呼び出し元の無かった MangaBook 版はこのとき外した)。
    func setExternalCover(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL) async throws {
        // 手がかりは記録の共通の手順で作る。作れなければその理由を投げる(カバーを選ぶ画面が知らせる)。
        let coverAnchors = try await FileIO.perform { try BookRowAnchors.probeRequiringBookmark(fileURL) }
        applyExternalCover(
            to: existingOrNewSettings(forBookID: bookID, anchors: anchors), bookID: bookID,
            fileURL: fileURL, coverAnchors: coverAnchors
        )
    }

    /// 画像のブックマークは項目ごとの記録(窓口 C、札 `.externalCover`)へ、行には画像のパスだけ(`externalCoverPath`)。
    private func applyExternalCover(
        to settings: BookLayoutSettings, bookID: String, fileURL: URL, coverAnchors: BookRowAnchors
    ) {
        records.register(fileURL.path, anchors: coverAnchors, owner: .externalCover)
        settings.externalCoverPath = fileURL.path
        settings.externalCoverBookmarkData = nil
        settings.externalCoverFileName = fileURL.lastPathComponent
        settings.coverPageKey = nil
        settings.coverPageDisplayName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// カバーの上書きを解除し、既定(本の実質的な先頭ページ)に戻す。
    func clearCoverOverride(forBookID bookID: String) {
        guard let settings = bookLayoutSettings(forBookID: bookID), settings.hasCoverOverride else { return }
        settings.coverPageKey = nil
        settings.coverPageDisplayName = nil
        settings.externalCoverPath = nil
        settings.externalCoverBookmarkData = nil
        settings.externalCoverFileName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    // MARK: - コレクション表紙(棚・コレクションの表示に使う絵)
    //
    // 上の「カバー画像」がEPUB/CBZ/PDFの書き出しにだけ効くのに対し、こちらは棚の表示にだけ
    // 効く。2026-09-11に分けた(理由はBookLayoutSettingsの型コメント)。書き方の形はカバー画像
    // 側とわざと揃えてある ―― 片方だけ直して他方を直し忘れる、を起こしにくくするため。

    /// コレクション表紙を上書きしている本のbookID一覧(「メタデータの編集」の一覧の母体に
    /// 加えるため。coverOverrideBookIDs()と同じ趣旨)。
    func shelfCoverBookIDs() -> Set<String> {
        Set(allBookLayoutSettings().filter(\.hasShelfCoverOverride).map(\.bookID))
    }

    /// いま参照されている表紙の元画像のファイル名(起動時の孤児掃除用)。
    func shelfCoverImageFileNames() -> Set<String> {
        Set(allBookLayoutSettings().compactMap(\.shelfCoverImageFileName))
    }

    /// 起動時に一度、どの行からも参照されていない表紙の元画像を掃除する。
    ///
    /// **フェッチに失敗したら掃除しない**(CollectionStore.sweepOrphanedCoversと同じ理由)。
    /// settingsByBookID()は失敗を空辞書に潰すので、そのまま渡すと「参照が1つも無い」と
    /// 見なして全部消してしまう ―― しかもこれは作り直せない絵だ。
    ///
    /// 参照の無いファイルも、すぐには消さずに30日隔離する(CollectionCoverSourceStore.sweepOrphans。
    /// 2026-09-11に参照のほうが間違って消え、この掃除が元画像を131枚消した)。
    ///
    /// 保管庫の走査・隔離は FileIO の上で(起動時に呼ばれ、画像の枚数ぶんの列挙・属性の問い合わせ・移動がメインで走っていた。
    /// 2026-10-11 の規約監査)。参照の一覧はここ(メイン)で写し取る。走っている間に作った新しい表紙は `recentFileGrace` が守る。
    /// 走っている間に古い画像が参照され直した(保存データの読み込み・取り消し)場合は隔離されうるが、隔離は 30 日消さず、次の起動の
    /// 掃除が参照の戻ったものを戻す(`CollectionCoverSourceStore.sweepOrphans` の 1)―― 受け入れた幅。
    /// - Returns: 掃除の仕事(テストが待つための口)。
    @discardableResult
    func sweepOrphanedShelfCoverImages() -> Task<Void, Never>? {
        guard let all = try? modelContext.fetch(FetchDescriptor<BookLayoutSettings>()) else { return nil }
        let names = Set(all.compactMap(\.shelfCoverImageFileName))
        let store = coverSourceStore
        return Task { await FileIO.perform(qos: .utility) { store.sweepOrphans(keeping: names) } }
    }

    /// 本に含まれる既存ページを表紙にする。displayNameはsetCoverPageKeyと同じ扱い
    /// (選んだ時点の「本の中での相対パス」を、本を読み直さずに一覧へ出すためのキャッシュ)。
    func setShelfCoverPageKey(
        forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String
    ) {
        let settings = existingOrNewSettings(forBookID: bookID, anchors: anchors)
        // 画像指定から切り替えるときは、参照が外れる複製を消してから差し替える
        // (残すと二度と参照されないJPEGが保管庫に溜まる)。
        coverSourceStore.remove(fileName: settings.shelfCoverImageFileName)
        settings.shelfCoverImageFileName = nil
        settings.shelfCoverPageKey = pageKey
        settings.shelfCoverPageDisplayName = displayName
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// 利用者が用意した画像を表紙にする。**画像はアプリの中へ複製する**
    /// (CollectionCoverSourceStoreの型コメント参照)。呼び出し側は、セキュリティスコープが
    /// 要るURLならあらかじめアクセスを開始しておくこと。
    /// 復号と再エンコードはメインアクターの外で行う(大きな画像を指定されても画面が
    /// 止まらないように。CollectionCoverSourceStore.store(imageAt:)参照)。
    func setShelfCoverImage(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL) async throws {
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }
        // 先に複製を作る ―― 途中で失敗したときに、いま出ている表紙を壊さないため。
        let storedName = try await coverSourceStore.store(imageAt: fileURL)
        let settings = existingOrNewSettings(forBookID: bookID, anchors: anchors)
        coverSourceStore.remove(fileName: settings.shelfCoverImageFileName)
        settings.shelfCoverImageFileName = storedName
        settings.shelfCoverPageKey = nil
        settings.shelfCoverPageDisplayName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// zipから読み込んだ画像を表紙にする(ShelfCoverImportViewModel)。
    ///
    /// **検査に通れば元のバイトのまま保存する**(CollectionCoverSourceStore.inspectAndStore →
    /// ImageIntegrityCheckの型コメント参照)。検査に落ちた画像はここで例外になり、呼び出し側が
    /// 理由を一覧に出す。
    ///
    /// - Returns: こちらで焼き直したか(上限より大きい・終端を確かめられない形式だった)。
    ///   呼び出し側はこれを結果の一覧に出して、どれが無劣化で入ったのかを分かるようにする。
    @discardableResult
    func setShelfCoverImage(forBookID bookID: String, anchors: BookRowAnchors?, data: Data) async throws -> Bool {
        // **同じ絵をもう一度読み込んだときは何もしない。**
        //
        // 検査に通った画像は元のバイトのまま保存する(ImageIntegrityCheck参照)ので、書き出した
        // zipを読み戻すと、いま持っている元画像と1バイトも違わないものが届く。それでも
        // 律儀に入れ替えると、`.layoutDataDidChange`から表示用の絵(CollectionCovers)が
        // 焼き直され、**同じzipを当てるたびにJPEGの世代が1つずつ増えていく**
        // (実測 2026-09-11: 131冊の往復で表示用の絵が131枚とも書き換わった)。
        // 中身が同じなら、そのまま黙って戻る。
        // 保管庫の画像を読むのはメインの外で(zip の読み込みでは 1 冊ずつ続く。2026-10-11 の規約監査)。
        if let existing = bookLayoutSettings(forBookID: bookID)?.shelfCoverImageFileName,
           let existingURL = coverSourceStore.url(forFileName: existing),
           let existingData = await FileIO.perform(qos: .utility, { try? Data(contentsOf: existingURL, options: .mappedIfSafe) }),
           existingData == data {
            return false
        }

        let outcome = await CollectionCoverSourceStore.inspectAndStore(
            imported: data, into: coverSourceStore
        )
        let stored = try outcome.get()
        let settings = existingOrNewSettings(forBookID: bookID, anchors: anchors)
        coverSourceStore.remove(fileName: settings.shelfCoverImageFileName)
        settings.shelfCoverImageFileName = stored.fileName
        settings.shelfCoverPageKey = nil
        settings.shelfCoverPageDisplayName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
        return stored.wasReencoded
    }

    /// 表紙の上書きを解除して既定(実質的な先頭ページ)に戻す。切り出し位置は消さない
    /// (clearCoverOverrideと同じ理由)。
    func clearShelfCover(forBookID bookID: String) {
        guard let settings = bookLayoutSettings(forBookID: bookID), settings.hasShelfCoverOverride
        else { return }
        coverSourceStore.remove(fileName: settings.shelfCoverImageFileName)
        settings.shelfCoverImageFileName = nil
        settings.shelfCoverPageKey = nil
        settings.shelfCoverPageDisplayName = nil
        settings.updatedAt = Date()
        saveAndNotify(bookID: bookID)
    }

    /// いま表紙に指定されている本の中のページ(未指定・画像指定ならnil)。
    func shelfCoverPageKey(forBookID bookID: String) -> String? {
        bookLayoutSettings(forBookID: bookID)?.shelfCoverPageKey
    }

    /// 表紙に指定されている画像の保存名(未指定・ページ指定ならnil)。
    func shelfCoverImageFileName(forBookID bookID: String) -> String? {
        bookLayoutSettings(forBookID: bookID)?.shelfCoverImageFileName
    }

    /// zipへ書き出せるコレクション表紙を集める(ShelfCoverArchive参照)。
    ///
    /// 対象は**利用者が画像を指定した表紙だけ**。本の中のページを選んだだけの表紙や既定の表紙は、
    /// その本さえあれば作り直せるので出す意味が無い。
    ///
    /// bookIDで並べてから名前を決めるのは、**同じ名前の本が複数あったときの連番を安定させる**
    /// ため ―― 辞書の列挙順のままだと、書き出すたびに`(2)`が別の本に付きうる。
    func shelfCoverArchiveEntries() -> [ShelfCoverArchive.Entry] {
        var used: Set<String> = []
        var entries: [ShelfCoverArchive.Entry] = []
        let targets = allBookLayoutSettings()
            .filter { $0.shelfCoverImageFileName != nil }
            .sorted { $0.bookID < $1.bookID }
        for settings in targets {
            guard let storedName = settings.shelfCoverImageFileName,
                  let sourceURL = coverSourceStore.url(forFileName: storedName)
            else { continue }
            let fileName = ShelfCoverArchive.uniqueFileName(
                forBaseName: MetadataRulesStore.baseName(forBookID: settings.bookID),
                extension: sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension,
                used: &used
            )
            entries.append(
                ShelfCoverArchive.Entry(
                    fileName: fileName, bookID: settings.bookID, sourceURL: sourceURL
                )
            )
        }
        return entries
    }

    // MARK: - カバー画像と表紙の分離(2026-09-11の一度きりの移行)

    /// 分離前に「カバー画像」として保存されていた指定を、コレクション表紙へ引き取る。
    ///
    /// ■ 何をするか
    /// - **外部ファイル指定**: `storeImage(bookID)`が返した保存名を表紙に設定し、書き出し用の
    ///   4列をクリアする。呼び出し側(CollectionCoverExtractor)は、その本の
    ///   `CollectionCovers/<itemID>.jpg` ―― 分離前から棚に出ていた絵そのもの ―― を保管庫へ
    ///   複製して名前を返す。元ファイルは実測で131冊すべて失われており、書き出し側は既に
    ///   黙って既定へ落ちていたので、クリアしても書き出し結果は変わらない
    /// - **本の中のページ指定**: 表紙にも同じページを設定し、書き出し側は**残す**。どちらも
    ///   壊れていないので、どちらの見え方も変えない
    ///
    /// 既に表紙側が設定されている本は触らない(何度呼んでも同じ結果になる)。
    ///
    /// - Parameter storeImage: bookIDを渡すと、その本の表紙の元画像を保管庫へ複製して保存名を
    ///   返す閉包。複製できなければnil(その本は次の起動でもう一度試される)。
    /// - Returns: 引き取った件数(画像 / ページ)と、**最後まで確かに済んだか**(`completed`)。
    ///   行のフェッチか保存に失敗したときはfalseで、呼び出し側は済み印を立てずに次の起動で
    ///   やり直す(監査で指摘 2026-09-13)。以前はallBookLayoutSettings()を通していたので、
    ///   フェッチの失敗が「行が1つも無い」に化け、移行したことにして二度と走らなかった
    ///   ―― sweepOrphanedShelfCoverImagesがフェッチの失敗を区別しているのと同じ理由。
    func migrateCoverSeparation(
        storeImage: (String) -> String?
    ) -> (images: Int, pages: Int, completed: Bool) {
        guard let all = try? modelContext.fetch(FetchDescriptor<BookLayoutSettings>()) else {
            NSLog("%@", "qooViewer: LayoutStore.migrateCoverSeparation fetch failed")
            return (0, 0, false)
        }
        var images = 0
        var pages = 0
        for settings in all {
            guard !settings.hasShelfCoverOverride else { continue }
            if settings.externalCoverBookmarkData != nil {
                guard let storedName = storeImage(settings.bookID) else { continue }
                settings.shelfCoverImageFileName = storedName
                settings.shelfCoverPageKey = nil
                settings.shelfCoverPageDisplayName = nil
                settings.externalCoverBookmarkData = nil
                settings.externalCoverFileName = nil
                settings.updatedAt = Date()
                images += 1
            } else if let pageKey = settings.coverPageKey {
                settings.shelfCoverPageKey = pageKey
                settings.shelfCoverPageDisplayName = settings.coverPageDisplayName
                settings.updatedAt = Date()
                pages += 1
            }
        }
        guard images + pages > 0 else { return (0, 0, true) }
        // 起動直後の一度きりなので、保存も通知もまとめて1回だけ(markAllCoversPendingと同じ判断)。
        var completed = true
        do {
            try modelContext.save()
        } catch {
            completed = false
            NSLog("%@", "qooViewer: LayoutStore.migrateCoverSeparation save failed: \(error)")
        }
        NotificationCenter.default.post(name: .layoutDataDidChange, object: self)
        return (images, pages, completed)
    }

    /// 専用ファイルのカバーの URL(resolvedURL(bookmarkData:bookID:)と同じ考え方)。解決と存在確認はメインの外で
    /// (2026-10-11 の規約監査。以前はメインで同期に解き、書き出しウインドウのカバーの吹き出し・書き出しの準備で待った)。
    ///
    /// ブックマークは画像の記録(窓口 C)から。以前の行(列 `externalCoverBookmarkData` にブックマークを持つ)は、ここで解けたら記録へ
    /// 移す(解けた先のパスを鍵にして行へ書き、列を空にする。2026-12-13)。解けなければ以前どおり使えないだけで、列はそのまま残る。
    func resolvedExternalCoverURL(forBookID bookID: String) async -> URL? {
        guard let settings = bookLayoutSettings(forBookID: bookID) else { return nil }
        let legacy = settings.externalCoverPath == nil ? settings.externalCoverBookmarkData : nil
        let data: Data
        if let legacy {
            data = legacy
        } else if let path = settings.externalCoverPath, let recorded = await records.anchors(for: path)?.bookmarkData {
            data = recorded
        } else {
            return nil
        }
        let url = await FileIO.perform(qos: .utility) { () -> URL? in
            // 場所の割り出しは窓口 C(`ItemStatus.judge`。ゴミ箱の中の画像も以前どおり使う)。
            switch ItemStatus.judge(.init(recordedPath: nil, bookmark: data), volumes: .current()) {
            case .present(let url), .inTrash(let url): return url
            default: return nil
            }
        }
        if let legacy, let url, let row = bookLayoutSettings(forBookID: bookID),
           row.externalCoverPath == nil, row.externalCoverBookmarkData == legacy {
            records.register(url.path, anchors: BookRowAnchors(bookmarkData: legacy), owner: .externalCover)
            row.externalCoverPath = url.path
            row.externalCoverBookmarkData = nil
            try? modelContext.save()
        }
        return url
    }

    /// 専用ファイルのカバーに指定した画像のパス(記録の片付け `ItemRecords.keep` に渡す)。
    var externalCoverPaths: Set<String> {
        Set(settingsByBookID().values.compactMap(\.externalCoverPath))
    }

    // MARK: - ページ単位の設定(PageLayoutOverride)

    /// 指定した本のページ単位設定をすべて取得する(順不同)。
    ///
    /// bookLayoutSettings(forBookID:)と同じ理由(コメント参照)で、#Predicateでの絞り込みを
    /// 使わず、絞り込み無しで全件取得してからSwift側で振り分ける方式にしている。
    /// この関数はlayoutBookIDsの再構築と組み合わせて実機で問題が確認された、まさにその関数
    /// (レイアウト変更直後にこの関数の絞り込みフェッチだけが0件を返す一方、絞り込み無しの
    /// 全件フェッチでは正しく該当行が見つかっていた)。
    ///
    /// 同じページの行が重なっていれば、更新日の新しい 1 行だけを返す(`overridesByPageKey` の選び方。2026-12-14、計画の I10 ――
    /// 以前は全部の行を返し、ビューア・編集ウインドウ・書き出しは辞書へ入れて「最後」の行、ストアの書き込みは「最初」の行、除外ページの
    /// 集合は「どれか 1 行」と、読む所ごとに違う行が効いていた)。重なった行は消さない。本のページ単位の行を**全部**扱う所(消す・
    /// 付け替える・鍵を直す)はこの口を使わず、写し(`overridesByBookID()`)を直に使う ―― 絞ると重なった行を取り残す。
    func pageOverrides(forBookID bookID: String) -> [PageLayoutOverride] {
        let rows = overridesByBookID()[bookID] ?? []
        let chosen = Self.overridesByPageKey(rows)
        guard chosen.count < rows.count else { return rows }
        let kept = Set(chosen.values.map { ObjectIdentifier($0) })
        return rows.filter { kept.contains(ObjectIdentifier($0)) }
    }

    /// 指定した1ページの設定を取得する(未設定=「レイアウトなし」ならnil)。
    ///
    /// 以前はcompositeKey(bookID+pageKeyを合成した@Attribute(.unique)のString)を対象に
    /// 個別に#Predicateでフェッチしていたが、ページのレイアウトを変更すると意図しない他の
    /// ページ(場合によっては本の全ページ)まで同じ状態に変わって見える不具合が報告された
    /// (ユーザー報告)。原因を完全に特定できてはいないが、bookIDだけで絞り込む
    /// pageOverrides(forBookID:)(こちらは他の判定(除外ページの検出等)で問題なく機能している)を
    /// 使って一度全件取得し、pageKeyの一致をSwift側で(SwiftDataの#Predicateに頼らず)判定する
    /// 形に変更することで、compositeKey列を対象にした述語評価が疑わしいケースを避ける。
    /// 呼び出し元(Pickerの表示・レイアウト変更前の既存行チェック等)はいずれも1ページずつの
    /// 呼び出しのため、ページ数が多い本でもこの線形探索によるコストは問題にならない。
    /// 重なったページでは `pageOverrides(forBookID:)` が選んだ 1 行(更新日の新しい行)を返す。
    func pageOverride(forBookID bookID: String, pageKey: String) -> PageLayoutOverride? {
        pageOverrides(forBookID: bookID).first { $0.pageKey == pageKey }
    }

    /// PageLayoutOverrideの配列を、pageKeyで引ける辞書にする。
    ///
    /// 同じpageKeyの行が複数あった場合は、更新日の新しい1件を採用する(同じ日時なら先に現れた1件。settingsByBookID()・
    /// 行の窓口 `Records.rows` と同じ基準。このストア内でどの経路から引いても同じ行が選ばれるようにするため ―― 2026-12-14、計画の I10。
    /// 以前は先に現れた1件)。
    ///
    /// 経緯: 以前はDictionary(uniqueKeysWithValues:)を使っていたが、これは重複キーがあると
    /// 実行時にトラップする(クラッシュする)。PageLayoutOverride.compositeKeyには当初
    /// @Attribute(.unique)が付いていて重複はありえない前提だったが、その制約自体がデータ消失の
    /// 原因と判明して外してある(PageLayoutOverride.swift/lastSaveErrorMessageのコメント参照)。
    /// つまり現在は重複行が存在しうる前提のコードであり、実際、その不具合が起きていた時期に
    /// 作られた重複行が残っている環境ではここでクラッシュしうる。読み取り側は
    /// 「重複があっても1件を選ぶ」形で書かれているので、ここも同じ扱いに揃える。
    private static func overridesByPageKey(_ overrides: [PageLayoutOverride]) -> [String: PageLayoutOverride] {
        Dictionary(overrides.map { ($0.pageKey, $0) }, uniquingKeysWith: { chosen, later in
            later.updatedAt > chosen.updatedAt ? later : chosen
        })
    }

    /// 指定した1ページの設定を書き換える。stateがnilなら「レイアウトなし」に戻す
    /// (行自体を削除する。詳細はPageLayoutState.swiftのコメント参照)。
    ///
    /// existingOrNewSettingsと同じく、ここにあった診断用ログ(呼び出しのたびにこの本の
    /// PageLayoutOverride全件のpageKeyをsort+joinして出力するものが、書き込み前・insert直後・
    /// save後の3箇所)も、真因(@Attribute(.unique))の判明・対処に伴って撤去した。
    func setPageLayoutState(for book: MangaBook, pageKey: String, state: PageLayoutState?) {
        let bookID = book.id
        if let state {
            if let existing = pageOverride(forBookID: bookID, pageKey: pageKey) {
                existing.state = state
            } else {
                // ページ単位のデータを新規に書き込むタイミングでも、本全体の指紋アンカー
                // (BookLayoutSettings行)が存在することを保証しておく(差し替え検知の対象を
                // 本全体設定だけでなくページ単位設定も含めるため)。
                _ = existingOrNewSettings(for: book)
                let created = PageLayoutOverride(bookID: bookID, pageKey: pageKey, state: state)
                modelContext.insert(created)
                cacheInsertedOverride(created)
            }
        } else if let existing = pageOverride(forBookID: bookID, pageKey: pageKey) {
            modelContext.delete(existing)
            cacheRemovedOverrides([existing], forBookID: bookID)
        } else {
            return
        }
        saveAndNotify(bookID: bookID)
    }

    /// 複数ページの状態を1回のトランザクションとしてまとめて書き込む(3.3節の伝播範囲。
    /// 「本全体」「このページより前/後」のようにLayoutAutoCalculator.recalculateが一度に
    /// 何十件もの結果を返すケース向け)。
    ///
    /// 以前はViewerViewModel/BookLayoutEditorViewModel側で`for (key, state) in planned`と
    /// ループし、setPageLayoutState(state:)をページ数ぶん個別に呼んでいた。この場合、対象の
    /// ページ数だけsave()・reloadLayoutBookIDs()・NotificationCenter通知が連続して発生する。
    /// 通知のたびに他ウインドウ(今開いているビューア)のlayoutDataChangeObserverが読み直しの
    /// 非同期タスクを新たに起動するため、多数の通知が短時間に連続すると、それらの再読み込み
    /// タスクが完了する順序が保証されず、古い(途中経過の)状態を反映したタスクが後から完了して
    /// 新しい状態を上書きしてしまう競合が起こりうる(ユーザー報告: 「本全体」等を選ぶと、
    /// 変更が一瞬だけ正しく反映されたように見えた直後に、すべて「レイアウトなし」の状態へ
    /// 戻ってしまう)。
    ///
    /// 対象ページの既存行を1回のフェッチでまとめて取得し、メモリ上で全件反映してから、
    /// 最後に1回だけsave・通知することで、この種の競合の余地を無くす。
    func setPageLayoutStates(for book: MangaBook, _ changes: [String: PageLayoutState]) {
        guard !changes.isEmpty else { return }
        let bookID = book.id
        let existingByKey = Self.overridesByPageKey(pageOverrides(forBookID: bookID))
        var insertedOverrides: [PageLayoutOverride] = []
        for (pageKey, state) in changes {
            if let existing = existingByKey[pageKey] {
                existing.state = state
            } else {
                let created = PageLayoutOverride(bookID: bookID, pageKey: pageKey, state: state)
                modelContext.insert(created)
                insertedOverrides.append(created)
            }
        }
        if !insertedOverrides.isEmpty {
            for created in insertedOverrides {
                cacheInsertedOverride(created)
            }
            // setPageLayoutStateと同じく、新規行を書き込む場合は本全体の指紋アンカーの存在を
            // 保証しておく。
            _ = existingOrNewSettings(for: book)
        }
        saveAndNotify(bookID: bookID)
    }

    /// JSONインポート専用: 本1冊分の本全体設定(読み方向・見開き強制・ページ順)とページ単位設定を
    /// まとめて1回のトランザクションで書き込む(LibraryImportExportService.applyLayouts参照)。
    ///
    /// 経緯(ユーザー報告): JSONインポートが非常に遅い。従来のapplyLayoutsは、本全体設定を
    /// setReadingDirectionOverride/setForcedDisplayMode/setPageOrderOverrideで最大3回、
    /// ページ単位設定をsetPageLayoutStateでページ数ぶんループしてそれぞれ個別に呼んでいた。
    /// これらはいずれも呼び出しのたびにsaveAndNotify(save()+reloadLayoutBookIDs()の全件
    /// フェッチ+NotificationCenter通知)を伴うため、ページ単位設定を数百〜数千件持つ本を
    /// 含むインポートでは、本1冊だけでそれだけの回数SQLiteへコミットしていたことになる。
    ///
    /// 対応: setPageLayoutStates(複数ページ分をまとめて1回で保存する既存メソッド)と同じ考え方を
    /// 本全体設定にも広げ、本全体設定+全ページ単位設定を1回のsave・再フェッチ・通知にまとめる。
    /// readingDirection/forcedDisplayMode/pageOrderは、呼び出し側(LibraryImportExportService)が
    /// 「マージ時は既存の本全体設定が空の場合のみ適用する」等の判断を済ませた上でnilを渡すことを
    /// 想定する(3つすべてnilかつpageChangesも空の場合は何もしない)。
    func applyImportedLayout(
        for book: MangaBook,
        readingDirection: ReadingDirection?,
        forcedDisplayMode: DisplayMode?,
        pageOrder: [String]?,
        pageChanges: [String: PageLayoutState],
        rotationChanges: [String: Int] = [:]
    ) {
        let hasPageOrder = pageOrder.map { !$0.isEmpty } ?? false
        guard readingDirection != nil || forcedDisplayMode != nil || hasPageOrder || !pageChanges.isEmpty
            || !rotationChanges.isEmpty
        else {
            return
        }
        let bookID = book.id
        // 本全体設定・ページ単位設定のどちらか一方でも書き込む対象がある以上、必ず指紋アンカー
        // (BookLayoutSettings行)の存在を保証しておく(既存のsetXxxOverride系・
        // setPageLayoutState(States)系と同じ考え方)。
        let settings = existingOrNewSettings(for: book)
        if let readingDirection {
            settings.readingDirectionOverride = readingDirection
        }
        if let forcedDisplayMode {
            settings.forcedDisplayMode = forcedDisplayMode
        }
        if hasPageOrder {
            settings.pageOrderOverride = pageOrder
        }
        settings.updatedAt = Date()

        if !pageChanges.isEmpty {
            let existingByKey = Self.overridesByPageKey(pageOverrides(forBookID: bookID))
            for (pageKey, state) in pageChanges {
                if let existing = existingByKey[pageKey] {
                    existing.state = state
                } else {
                    let created = PageLayoutOverride(bookID: bookID, pageKey: pageKey, state: state)
                    modelContext.insert(created)
                    cacheInsertedOverride(created)
                }
            }
        }
        writeRotations(rotationChanges, forBookID: bookID)
        saveAndNotify(bookID: bookID)
    }

    // MARK: - ページごとの画像の向き(PageRotationOverride、2026-11-23)

    /// この本のページごとの画像の向き(pageKey → 元の画素から見た時計回りの回転)。記録の無いページは入らない(ファイルの向きに従う)。
    func pageRotations(forBookID bookID: String) -> [String: Int] {
        // 同じページの行が万一複数あれば、更新日の新しいものを採る(overridesByPageKey と同じ基準。2026-12-14、計画の I10 ――
        // 以前は先に現れたもの)。
        Self.rotationsByPageKey(rotationsByBookID()[bookID] ?? []).mapValues { PageRotation.normalized($0.rotation) }
    }

    /// PageRotationOverride の配列を pageKey で引ける辞書にする。同じページの行が重なっていれば更新日の新しい行(同じ日時なら先の行。
    /// overridesByPageKey と同じ基準)。
    private static func rotationsByPageKey(_ rows: [PageRotationOverride]) -> [String: PageRotationOverride] {
        Dictionary(rows.map { ($0.pageKey, $0) }, uniquingKeysWith: { chosen, later in
            later.updatedAt > chosen.updatedAt ? later : chosen
        })
    }

    /// 1 ページの向きを記録する(nil なら記録を消して、ファイルの向きに戻す)。
    func setPageRotation(for book: MangaBook, pageKey: String, rotation: Int?) {
        let bookID = book.id
        let existing = (rotationsByBookID()[bookID] ?? []).filter { $0.pageKey == pageKey }
        if let rotation {
            let value = PageRotation.normalized(rotation)
            // 重なっていれば、読みと同じ行(更新日の新しい行)を残して書き、ほかを消す(消すのは以前から)。
            if let kept = Self.rotationsByPageKey(existing)[pageKey] {
                guard kept.rotation != value || existing.count > 1 else { return }
                kept.rotation = value
                kept.updatedAt = Date()
                removeRotationRows(existing.filter { $0 !== kept }, forBookID: bookID)
            } else {
                // ページ単位のデータを新しく書くときは、本全体の指紋アンカー(BookLayoutSettings行)を必ず作る
                // (setPageLayoutState と同じ。差し替え検知と、移動したときの付け替え ―― reconcileBookIDIfMoved は行を手がかりにする)。
                _ = existingOrNewSettings(for: book)
                let created = PageRotationOverride(bookID: bookID, pageKey: pageKey, rotation: value)
                modelContext.insert(created)
                if cachedRotationsByBookID != nil { cachedRotationsByBookID?[bookID, default: []].append(created) }
            }
        } else {
            guard !existing.isEmpty else { return }
            removeRotationRows(existing, forBookID: bookID)
        }
        saveAndNotify(bookID: bookID)
    }

    /// 取り込み(applyImportedLayout)の向きを、保存せずに書き込む。
    private func writeRotations(_ changes: [String: Int], forBookID bookID: String) {
        guard !changes.isEmpty else { return }
        let existingByKey = Self.rotationsByPageKey(rotationsByBookID()[bookID] ?? [])
        for (pageKey, rotation) in changes {
            let value = PageRotation.normalized(rotation)
            if let existing = existingByKey[pageKey] {
                existing.rotation = value
                existing.updatedAt = Date()
            } else {
                let created = PageRotationOverride(bookID: bookID, pageKey: pageKey, rotation: value)
                modelContext.insert(created)
                if cachedRotationsByBookID != nil { cachedRotationsByBookID?[bookID, default: []].append(created) }
            }
        }
    }

    private func removeRotationRows(_ rows: [PageRotationOverride], forBookID bookID: String) {
        guard !rows.isEmpty else { return }
        for row in rows { modelContext.delete(row) }
        guard cachedRotationsByBookID != nil else { return }
        let removed = Set(rows.map { ObjectIdentifier($0) })
        let remaining = (cachedRotationsByBookID?[bookID] ?? []).filter { !removed.contains(ObjectIdentifier($0)) }
        cachedRotationsByBookID?[bookID] = remaining.isEmpty ? nil : remaining
    }

    /// 複数ページのページ単位設定をまとめて削除する(1回のトランザクション)。
    /// BookLayoutEditorViewModel.applyNewOrder(ページ並べ替え確定時、隣接関係が変わった
    /// 見開き左/右の設定を削除する処理)向け。
    ///
    /// 経緯(ユーザー報告): JSONインポートで見つかったのと同じ「1件ごとにSQLiteへコミット」の
    /// 問題が、ページ並べ替え時にも残っていた。setPageLayoutState(state: nil)を対象ページ数
    /// ぶんループで個別に呼ぶと、見開き左/右を多く手動指定している本を大きく並べ替えた際、
    /// 隣接関係が変わったページの数だけsave()+reloadLayoutBookIDs()+通知が発生してしまう。
    /// 対象行をまとめて削除し、保存・再フェッチ・通知をこの並べ替え1回につき1回にまとめる。
    func clearPageLayoutStates(for book: MangaBook, pageKeys: Set<String>) {
        guard !pageKeys.isEmpty else { return }
        let bookID = book.id
        // 重なった行も含めて全部を消す(`pageOverrides(forBookID:)` はページごとに 1 行に絞るので使わない)。
        let existing = (overridesByBookID()[bookID] ?? []).filter { pageKeys.contains($0.pageKey) }
        guard !existing.isEmpty else { return }
        for override in existing {
            modelContext.delete(override)
        }
        cacheRemovedOverrides(existing, forBookID: bookID)
        saveAndNotify(bookID: bookID)
    }

    // MARK: - 差し替え検知(2.5節)

    /// bookの指紋を、この本に記録済みのBookLayoutSettingsの指紋と比較する。
    /// BookLayoutSettings行自体が存在しない(この本にレイアウトデータが無い)場合は、
    /// 保護すべきものが無いため常に.unaffectedを返す。
    /// - Parameter currentFingerprint: 呼び出し側が既に取った今の指紋(`ContentFingerprint.current(for: book)`)。
    ///   表示の切り替えの監査の 13(2026-09-27): ビューアは本を開くたびに、ここと読書位置の照合とで同じ本の元ファイルを
    ///   2 回 stat していた(ネットワークボリュームではそれぞれが往復になる)。1 回取ったものを渡せるようにした。nil ならここで取る。
    func checkContentReplacement(
        book: MangaBook, currentFingerprint: ContentFingerprint.Snapshot? = nil
    ) -> LayoutContentReplacementStatus {
        guard let settings = bookLayoutSettings(forBookID: book.id) else { return .unaffected }
        let current = currentFingerprint ?? ContentFingerprint.current(for: book)
        let recorded = ContentFingerprint.Recorded(
            pageCount: settings.recordedPageCount,
            modificationDate: settings.recordedSourceModificationDate,
            fileSize: settings.recordedSourceFileSize
        )
        guard ContentFingerprint.looksReplaced(recorded: recorded, current: current) else { return .unaffected }
        return .possiblyReplaced(pageCountMatches: settings.recordedPageCount == current.pageCount)
    }

    /// 差し替え検知の確認で「そのまま適用する」が選ばれた場合に呼ぶ。今回の指紋を記録し直し、
    /// 次回以降の比較の基準を更新する。
    ///
    /// - Parameter fingerprint: 呼び出し側が既に取った指紋(ビューアは開いたときのもの ―― `ViewerViewModel.openedFingerprint`)。
    ///   nil ならここで取る(元ファイルへの stat。メインで呼ぶならネットワークボリュームでは往復を待つ ―― 2026-10-04 のレビュー R1-2)。
    func acceptCurrentContent(book: MangaBook, fingerprint given: ContentFingerprint.Snapshot? = nil) {
        guard let settings = bookLayoutSettings(forBookID: book.id) else { return }
        let fingerprint = given ?? ContentFingerprint.current(for: book)
        settings.recordedPageCount = fingerprint.pageCount
        settings.recordedSourceModificationDate = fingerprint.modificationDate
        settings.recordedSourceFileSize = fingerprint.fileSize
        saveAndNotify(bookID: book.id)
    }

    // MARK: - 削除

    /// 指定した本の `BookLayoutSettings` の**行ごと**と、ページ単位設定のすべてを削除する。行に同居しているコレクション表紙・
    /// 切り出し位置・書き出し用のカバー・コントラスト補正も消える。
    ///
    /// 呼ぶのは「その本の保存データをすべて消す」操作だけ(`BookSavedDataEraser` ―― 保存データの削除ウインドウ・起動時の
    /// 見つからない本の整理)。**利用者が「レイアウト」を消す操作は `discardPageLayout`**(2026-10-04 の監査 BE-2)。以前は
    /// 編集ウインドウの「レイアウトをすべて削除」「ブックマークとレイアウトをすべて削除」、差し替え検知の「設定を破棄」、書き出し後の
    /// 「保存データ」の削除もこれを呼び、確認文が「読み方向・ページ順・単ページ/見開き」と言うのに、選び直したコレクション表紙・
    /// 切り出し位置・書き出し用のカバー・補正まで黙って消していた(表紙の元画像は参照を失って掃除された。取り消しも無い)。
    func deleteLayoutRow(forBookID bookID: String) {
        let settings = bookLayoutSettings(forBookID: bookID)
        let overrides = overridesByBookID()[bookID] ?? []  // 重なった行も含めて全部(`pageOverrides(forBookID:)` は絞る)
        let rotations = rotationsByBookID()[bookID] ?? []
        // 消すものが無ければ、save()も変更通知も出さずに帰る。
        // 「本ごとの保存データを削除」ウインドウの一括削除は、レイアウトを持たない本に対しても
        // この経路を通るため、早期リターンが無いと本の件数ぶんの空のsave()と
        // layoutDataDidChange通知が出る(通知1件ごとに、それを購読している各ウインドウの
        // reload()が走る。LibraryCleanupViewModel.deleteAllData参照)。
        guard settings != nil || !overrides.isEmpty || !rotations.isEmpty else { return }

        if let settings {
            modelContext.delete(settings)
            cachedSettingsByBookID?[bookID] = nil
        }
        for override in overrides {
            modelContext.delete(override)
        }
        cachedOverridesByBookID?[bookID] = nil
        for rotation in rotations {
            modelContext.delete(rotation)
        }
        cachedRotationsByBookID?[bookID] = nil
        saveAndNotify(bookID: bookID)
    }

    /// その本の**狭義のレイアウト**だけを消す ―― 読み方向・見開き強制・ページ順と、ページ単位の設定(`PageLayoutOverride`)、
    /// ページごとの画像の向き(`PageRotationOverride`。2026-11-23。JSON の `ExportedBookLayout.rotations` もこの範囲)。
    /// 利用者が「レイアウト」を消す操作はすべてこれ(2026-10-04 の監査 BE-2。`deleteLayoutRow` のコメント):
    /// - 「ブックマーク・レイアウトの編集」の「レイアウトをすべて削除」「ブックマークとレイアウトをすべて削除」
    /// - 差し替え検知(2.5節)の「設定を破棄」(呼び出し側が続けて指紋を今の中身で記録し直す)
    /// - 本の書き出し後の「保存データ」の削除(§3 の決定 7: コレクション表紙・切り出し位置は消さない ―― コレクションの所属を
    ///   残すのと揃える)
    /// - 保存データのJSONを**上書きで**取り込む直前(LibraryImportExportService.applyLayouts)。JSONの `ExportedBookLayout` が表すのは
    ///   ちょうどこの範囲なので、「JSONが持っているレイアウト」だけを置き換えることになる(下の経緯)。
    ///
    /// 確認文・説明文(「読み方向・ページ順・単ページ/見開き・画像の向き」)はこの範囲を言っている。範囲を変えるならそちらも直す
    /// (画像の向きは 2026-11-23 に足した。BookmarkListView の 2 つの確認文)。
    ///
    /// ■ なぜ行ごと消さないのか(監査で指摘 2026-09-13。読み込みの上書きで見つかった)
    /// 以前は上書きの前にdiscardLayoutData(いまの deleteLayoutRow)で行を丸ごと消していた。ところがこの行には、JSONに
    /// **書き出されない**列が同居している ―― コレクション表紙(shelfCover*)・切り出し位置
    /// (coverCropAnchorRaw)・書き出し用のカバー画像(coverPageKey/externalCover*)・
    /// コントラスト補正。行を消すとそれらも消え、JSONからは戻らない。コレクション表紙の画像は
    /// 参照を失ったまま次の起動で隔離され、30日後に消える(CollectionCoverSourceStore.sweepOrphans)。
    /// 「バックアップから戻す」という操作が、作り直せない絵を黙って失う操作になっていた。
    ///
    /// ここで消すのはJSONのExportedBookLayoutが表すもの(読み方向・見開き強制・ページ順と、
    /// ページ単位の設定)だけ。**書き出されない列が1つも使われていない行は、従来どおり行ごと消す**
    /// (空の行を残して一覧や指紋の扱いを変えない)。行を残すときは、EPUB/PDFのファイル側の
    /// レイアウトを取り込み直せるよう`didImportSourceLayout`も戻す ―― 行を消していた頃と同じ結果。
    func discardPageLayout(forBookID bookID: String) {
        guard let settings = bookLayoutSettings(forBookID: bookID), settings.holdsNonExportedData
        else {
            deleteLayoutRow(forBookID: bookID)
            return
        }
        let overrides = overridesByBookID()[bookID] ?? []  // 重なった行も含めて全部(`pageOverrides(forBookID:)` は絞る)
        let rotations = rotationsByBookID()[bookID] ?? []
        guard !settings.isBookLevelSettingEmpty || settings.didImportSourceLayout || !overrides.isEmpty
            || !rotations.isEmpty
        else { return }
        settings.readingDirectionOverrideRaw = nil
        settings.forcedDisplayModeRaw = nil
        settings.pageOrderOverrideJSON = nil
        settings.didImportSourceLayout = false
        settings.updatedAt = Date()
        for override in overrides {
            modelContext.delete(override)
        }
        cachedOverridesByBookID?[bookID] = nil
        for rotation in rotations {
            modelContext.delete(rotation)
        }
        cachedRotationsByBookID?[bookID] = nil
        saveAndNotify(bookID: bookID)
    }

    /// すべての本のレイアウトデータを削除する。環境設定「リセット」タブ(10.1節)から呼ばれる、
    /// 緊急時向けの強力な操作。BookmarkStore.deleteAllBookmarks()と同じ考え方。
    ///
    /// 以前はここも他のメソッドと同じくtry?でエラーを黙って握りつぶしていた。「レイアウトを
    /// 全て削除」した直後のはずなのに、他の(無関係な)ページの設定が消えたり戻ったりする
    /// 不具合(ユーザー報告)の原因の1つとして、この一括削除自体が(何らかの理由で)実は
    /// 失敗しており、ユーザーが「まっさらな状態から始めたはず」と思っている実は既存の行が
    /// 残ったままだった、という可能性を切り分けるため、失敗時にログを残すようにする
    /// (saveAndNotifyのlastSaveErrorMessageのコメント参照)。
    func deleteAllLayoutData() {
        do {
            try modelContext.delete(model: PageLayoutOverride.self)
            try modelContext.delete(model: PageRotationOverride.self)
            try modelContext.delete(model: BookLayoutSettings.self)
            try modelContext.save()
            lastSaveErrorMessage = nil
        } catch {
            let message = "qooViewer: LayoutStore.deleteAllLayoutData() failed: \(error)"
            lastSaveErrorMessage = message
            #if DEBUG
            print(message)
            #endif
            NSLog("%@", message)
        }
        // 一括削除はdelete(model:)でSwiftDataに直接まとめて消させるため、どの行が消えたかを
        // 個別に追えない。キャッシュは「空」として作り直す(nilにして次回フェッチさせるのでも
        // 正しいが、削除に失敗していた場合に古い行を拾い直してしまうため、明示的に空にする。
        // 上のcatch節が示すとおり、この一括削除が実は失敗していた可能性の切り分けが必要に
        // なった経緯がある)。
        cachedSettingsByBookID = [:]
        cachedOverridesByBookID = [:]
        cachedRotationsByBookID = [:]
        layoutBookIDs = []
        NotificationCenter.default.post(name: .layoutDataDidChange, object: self, userInfo: nil)
    }

    // MARK: - 内部処理

    /// 直近のsave()が失敗した場合のエラーメッセージ(デバッグ用)。
    ///
    /// これまでLayoutStoreの書き込みは一貫して`try? modelContext.save()`でエラーを黙って
    /// 握りつぶしていた。「あるページのレイアウトを変更すると無関係な既存のページの設定まで
    /// 消えて見える」という不具合(ユーザー報告)の調査の過程で、save()自体が(例えば
    /// @Attribute(.unique)の制約違反等で)実は失敗しているのに、try?がそれを隠してしまっている
    /// 可能性を切り分けるため、失敗時にコンソールへログを残すようにした(Xcodeのデバッグ
    /// コンソール、またはConsole.appで「qooViewer」を検索すると見つかる)。
    ///
    /// 最終的にこの不具合の真因は、PageLayoutOverride.compositeKey/BookLayoutSettings.bookIDに
    /// 付けていた@Attribute(.unique)にあったと判明した(詳細はPageLayoutOverride.swift/
    /// BookLayoutSettings.swiftのコメント参照)。調査の途中で疑った複数ウインドウ間の通知の
    /// 再入(reentrancy)や複数ModelContextへの分裂は、いずれも無関係だったことが確認済み
    /// (その後、QooViewerApp.init()のコメントにある通り、コンテキスト分裂に起因する別の問題
    /// (別コンテキストのオブジェクトを渡すと削除等が静かに失敗する)を解消する目的で、改めて
    /// 全ストアを単一のModelContext(modelContainer.mainContext)に統一している。真因だった
    /// @Attribute(.unique)は既に外してあるため、この統一自体が本コメントの不具合を再発させる
    /// ものではない)。
    private(set) var lastSaveErrorMessage: String?

    private func saveAndNotify(bookID: String) {
        // 以前はここで無条件にキャッシュを捨てていたが、insert/delete箇所がその都度キャッシュへ
        // 差分を反映するようになったため不要になった(捨てると、この直後のrefreshLayoutBookID()と
        // 呼び出し元の続きの読み取りで、必ず全件フェッチが走り直してしまう)。
        do {
            try modelContext.save()
            lastSaveErrorMessage = nil
        } catch {
            let message = "qooViewer: LayoutStore.save() failed for bookID=\(bookID): \(error)"
            lastSaveErrorMessage = message
            #if DEBUG
            print(message)
            #endif
            NSLog("%@", message)
        }
        refreshLayoutBookID(bookID)
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: self, userInfo: ["bookID": bookID]
        )
    }
}
