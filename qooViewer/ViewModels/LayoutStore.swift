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
    /// 「レイアウト情報がある本」のbookID一覧(4.1節の絞り込みドロップダウン用)。
    /// 本全体設定(BookLayoutSettings)が「実質的に空」(isBookLevelSettingEmpty)で、かつ
    /// ページ単位設定(PageLayoutOverride)も1件も無い本は含めない(EPUBロックのキャッシュだけの
    /// 行など、ユーザー由来のデータが実質無い本を「レイアウト情報がある本」として数えないため)。
    /// LayoutStoreは(BookmarkStoreと異なり)アプリ全体で共有される単一インスタンスとして
    /// ViewerViewModelにも直接渡されるため、すべての変更がこのインスタンスを経由する。
    /// そのためBookmarkStoreのような通知の自己購読は不要で、各更新メソッドの最後で
    /// (notifyChanged経由で)refreshLayoutBookID(_:)を呼ぶだけで常に最新の状態を保てる。
    @Published private(set) var layoutBookIDs: Set<String> = []

    // 3 つの表(本の設定・ページ単位のレイアウト・画像の向き)は行の窓口 `Records` が持つ(2026-12-14、DB 操作の共通部品化の段 3)。
    // 以前はここが全件を読んで bookID で引ける写し 3 つを持ち、書くたびに写しを直していた(挿入・削除・鍵の引っ越し)。写しは窓口へ移した。
    //
    // 「絞り込み無しで全件読んでから Swift 側で振り分ける」方針は窓口でも同じ(#Predicate での絞り込みが誤って 0 件を返す不具合を
    // 避けるため。bookLayoutSettings(forBookID:)のコメント参照)。

    /// コレクション表紙の元画像の保管庫(CollectionCoverSourceStore)。
    /// **テストは必ず一時フォルダを指すものを渡すこと**(既定は実際のアプリの保存先)。
    let coverSourceStore: CollectionCoverSourceStore

    /// 手がかり(窓口 C の記録)。
    var records: ItemRecords { ItemRecords(records: rows) }

    /// 保存データの行の窓口(読書位置を読む。2026-12-14 の段 1)。`records`(項目ごとの記録)とは別のもの。
    let rows: Records

    init(rows: Records, coverSourceStore: CollectionCoverSourceStore = .init()) {
        self.rows = rows
        self.coverSourceStore = coverSourceStore
        rebuildLayoutBookIDs()
    }

    /// 一緒に付け替える 3 つの表(移った先に 1 つの表でも行があれば、どれも動かさない ―― 窓口の `rekeyBooks`)。
    private static var layoutKinds: [any RecordRow.Type] {
        [BookLayoutRow.self, PageLayoutRow.self, PageRotationRow.self]
    }

    /// その本の設定の行と id。
    private func settingsEntry(forBookID bookID: String) -> (id: RecordID, row: BookLayoutRow)? {
        rows.rows(BookLayoutRow.self, bookID: bookID).first
    }

    /// 本ごとの設定の行。特定のbookIDに閉じない横断的な一覧にだけ使う。bookIDが分かっている場合は
    /// bookLayoutSettings(forBookID:)を使うこと。
    private func allBookLayoutSettings() -> [BookLayoutRow] {
        rows.all(BookLayoutRow.self).map(\.row)
    }

    /// 起動時(init)と全件削除後にだけ使う、layoutBookIDsの全件再構築。通常の書き込み経路は
    /// refreshLayoutBookID(_:)で変更のあった1冊分だけを更新する。
    private func rebuildLayoutBookIDs() {
        var ids = Set(allBookLayoutSettings().filter { !$0.isBookLevelSettingEmpty }.map(\.bookID))
        ids.formUnion(rows.all(PageLayoutRow.self).map(\.row.bookID))
        ids.formUnion(rows.all(PageRotationRow.self).map(\.row.bookID))
        layoutBookIDs = ids
    }

    /// 1冊分のlayoutBookIDsへの所属を更新する。実際に所属が変わったときだけ代入することで、
    /// @Publishedによる不要な再描画も避ける。
    private func refreshLayoutBookID(_ bookID: String) {
        let hasBookLevelData = bookLayoutSettings(forBookID: bookID).map { !$0.isBookLevelSettingEmpty } ?? false
        let hasPageLevelData = !rows.rows(PageLayoutRow.self, bookID: bookID).isEmpty
            || !rows.rows(PageRotationRow.self, bookID: bookID).isEmpty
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
    /// 指していると秒単位ブロックしうるため、**`FileSystem` の上から呼ぶ**(`nonisolated`に
    /// してある(このプロジェクトの既定のアクター隔離はMainActorのため、明示しないと
    /// メインアクター限定になってしまう。Services/Archives/ArchiveReading.swift冒頭のコメント参照)。
    /// DBを読む部分(bookLayoutSettings)は呼び出し側がメインアクターで済ませ、ここへは
    /// Sendableな値だけを渡す。メインから同期に解く版(`resolvedURL(forBookID:)`)は、呼び出し元がすべて `FileSystem` へ移ったので
    /// 2026-10-11 の規約監査で外した(ほかのストアの同期の解決 ―― `resolvedURL(matching:)` など ―― も同じ)。
    ///
    /// `purpose`: 利用者が開く操作なら `.userOpen`(繋がっていないボリュームへ繋ぎに行く)。既定は繋ぎに行かない(窓口の `resolveBookmark`)。
    /// `volumeUUID`: 記録したボリューム(繋がっていなければ記録したパスに触らない)。何冊も続けて解くときは `volumes` を 1 つ作って渡す。
    nonisolated static func resolvedURL(
        bookmarkData: Data?, bookID: String, volumeUUID: String? = nil, purpose: BookmarkPurpose = .background,
        volumes: ItemStatus.Volumes = .current(), access: borrowing FileAccess
    ) -> URL? {
        // 場所の割り出しは窓口 C(`BookURLResolver` と同じ写し方)。
        BookURLResolver.resolvedURL(
            .init(bookID: bookID, bookmark: bookmarkData, volumeUUID: volumeUUID), purpose: purpose, volumes: volumes,
            access: access)
    }

    /// ユーザー要望: レイアウト設定が付いている本が、同一ボリューム内で移動・リネームされた
    /// 場合でも設定を引き継げるようにしたい(ボリュームを跨いだ移動は諦める)。
    ///
    /// 現在のbookID(パス)でBookLayoutSettingsが1件でも見つかれば、移動していない(または
    /// 既に追従済み)とみなして何もしない。見つからない場合、この本のファイルノード識別子と
    /// 一致するBookLayoutSettingsを探し、見つかればそのbookIDと、同じ旧bookIDを持つ
    /// PageLayoutOverride(ページ単位設定)のbookIDをまとめて現在のパスへ書き換える。
    /// AppState.open(url:)から、本を開くたびに呼ばれる想定。
    /// - Returns: 付け替えた元の `bookID`(複数あれば 1 つ)。付け替えなかったら nil。AppState がこの元のパスで、4 つのストア・読書位置・記録をまとめて付け替える(`BookRecordRelocator.relocate`)。
    @discardableResult
    /// - Parameter candidates: この本と同じファイルノードを指す記録の鍵(呼び出し側が窓口 C の `ItemRecords.keys(sharing:)` で
    ///   1 回だけ引いて、4 つのストアへ同じ値を渡す)。以前は各ストアが自分の行の識別子の写しと比べていた。
    func reconcileBookIDIfMoved(book: MangaBook, candidates: [String]) -> String? {
        guard bookLayoutSettings(forBookID: book.id) == nil else { return nil }
        // 候補が複数ある(同じiノードを指す行が、過去のパスぶん複数残っている)場合に備えて、
        // 最後に使われた行(updatedAtが最新のもの)を選ぶ。以前は全件フェッチ結果の先頭を
        // 採っていたが、キャッシュを辞書にした結果この順序が不定になったため、明示的な基準に
        // 置き換えている。
        guard let matched = candidates.filter({ $0 != book.id }).compactMap({ bookLayoutSettings(forBookID: $0) })
            .max(by: { $0.updatedAt < $1.updatedAt })
        else { return nil }

        let oldBookID = matched.bookID
        // 3 つの表を一緒に付け替える(窓口の `rekeyBooks`)。フォルダの本はページの鍵も付け替える(PageKeyRelocation の型コメント)。
        // 移った先に 1 つの表でも行があれば動かさない(窓口の決まり。2026-12-14 の段 3 から ―― 本の設定の行の無い本にページ単位の
        // 行だけが残っていた場合。以前はそれでも動かし、2 つの本の行が混ざった)。
        rows.rekeyBooks([oldBookID: book.id], in: Self.layoutKinds)
        guard let moved = settingsEntry(forBookID: book.id) else { return nil }
        // 開いたときの付け替えは本の設定の行の更新日を今にする(以前と同じ。「ブックマーク・レイアウトの編集」の一覧のこの本の
        // 日付が開いた時刻になる)。アプリの中の移動(`applyBookRelocation`)は以前から進めない。
        rows.update(BookLayoutRow.self, id: moved.id, recording: .kept) { $0.updatedAt = Date() }
        // 旧bookIDも「レイアウト情報がある本」から外す必要があるため、notifyChangedが面倒を見る
        // 新bookIDとは別に明示的に更新する。
        refreshLayoutBookID(oldBookID)
        notifyChanged(bookID: book.id, recording: .kept)
        return oldBookID
    }

    /// 付け替え漏れのページの鍵を直す(`PageKeyRelocation.repairs`。2026-09-21 より前に移したフォルダの本)。本を開いてページが分かった
    /// 時点で呼ぶ(AppState.open)。直すものが無ければ何も書かない。
    func repairStalePageKeys(forBookID bookID: String, currentPageKeys: [String]) {
        let settings = settingsEntry(forBookID: bookID)
        let row = settings?.row
        // 開くたびに呼ばれるので、直すものがあるときだけ書く。
        let keys = rows.rows(PageLayoutRow.self, bookID: bookID).map(\.row.pageKey)
            + rows.rows(PageRotationRow.self, bookID: bookID).map(\.row.pageKey)
            + [row?.coverPageKey, row?.shelfCoverPageKey].compactMap { $0 } + (row?.pageOrderOverride ?? [])
        let repairs = PageKeyRelocation.repairs(forStaleKeys: keys, bookID: bookID, currentPageKeys: currentPageKeys)
        guard !repairs.isEmpty else { return }
        // 直した先の鍵にもう行があるページは触らない(同じページの行を作らない)。
        let overrides = rows.rows(PageLayoutRow.self, bookID: bookID)
        var taken = Set(overrides.map(\.row.pageKey))
        for entry in overrides {
            guard let key = repairs[entry.row.pageKey], !taken.contains(key) else { continue }
            taken.insert(key)
            rows.update(PageLayoutRow.self, id: entry.id, recording: .kept) { $0.pageKey = key }
        }
        let rotations = rows.rows(PageRotationRow.self, bookID: bookID)
        var takenByRotations = Set(rotations.map(\.row.pageKey))
        for entry in rotations {
            guard let key = repairs[entry.row.pageKey], !takenByRotations.contains(key) else { continue }
            takenByRotations.insert(key)
            rows.update(PageRotationRow.self, id: entry.id, recording: .kept) { $0.pageKey = key }
        }
        if let settings {
            rows.update(BookLayoutRow.self, id: settings.id, recording: .kept) { row in
                if let key = row.coverPageKey.flatMap({ repairs[$0] }) { row.coverPageKey = key }
                if let key = row.shelfCoverPageKey.flatMap({ repairs[$0] }) { row.shelfCoverPageKey = key }
                row.rewritePageOrder { repairs[$0] }
            }
        }
        notifyChanged(bookID: bookID, recording: .kept)
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    /// `layoutBookIDs` は「空でない本の設定か、ページ単位の行がある本」なので、本の設定の行のある本を足せば行のある本の全部になる
    /// (ページ単位の行を全部なめずに済む)。
    var knownBookIDs: Set<String> {
        layoutBookIDs.union(rows.all(BookLayoutRow.self).map(\.row.bookID))
    }

    /// アプリ自身が移した・名前を変えた本のレイアウト(本ごとの設定とページ単位の指定)を新しいパスへ付け替える
    /// (BookRelocationPlan の型コメント)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。窓口の
        // `rekeyBooks` も同じ規則(3 つの表の和)で動かす組を決めるので、ここでは知らせに載せる組を求めるだけ(ページの鍵の書き換えも
        // 窓口が行う)。付け替え先の手がかり(`plan.locators`)は記録の側(`ItemRecords.rekey`)が 1 回で書く。
        let moves = plan.moves(present: knownBookIDs)
        guard !moves.isEmpty else { return 0 }
        rows.rekeyBooks(moves, in: Self.layoutKinds)
        for (old, new) in moves {
            refreshLayoutBookID(old)
            refreshLayoutBookID(new)
        }
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: self,
            userInfo: [BookRelocationPlan.relocatedBookIDsUserInfoKey: BookRelocationPlan.relocatedBookIDs(moves)]
        )
        return moves.count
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
    /// 統一することで確実に回避する(全件読んだ結果を bookID で引ける写しにしてあるだけで、
    /// SwiftDataへ絞り込みを任せていない点は変わらない。2026-12-14 から写しは行の窓口 `Records` が持つ)。
    func bookLayoutSettings(forBookID bookID: String) -> BookLayoutRow? {
        settingsEntry(forBookID: bookID)?.row
    }

    /// この本を最後にビューアでどう表示していたか(`BookReadingState` の読み方向・見開き/単ページ)。行が無ければ nil。
    ///
    /// ビューアの読み方向・見開きの切り替えは、本ごとの上書き(`BookLayoutSettings`)が**既にある本にしか**書き戻さず、
    /// 無い本では `BookReadingState` にだけ保存する(`ViewerViewModel.toggleReadingDirection()`)。本を開いていない場所
    /// ―― 書き出しウインドウ・ブックマークとレイアウトの編集ウインドウ ―― が「上書きが無ければ環境設定の既定」で済ませると、
    /// r キーで左開きに直して読んでいた本が既定の右開きとして扱われる(2026-09-26 の点検で見つけた)。その間に挟むための値。
    /// 行は窓口の写しから。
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
    /// 戻り値は行の id(行の窓口。2026-12-14 の段 3 から ―― 以前は挿入済み・未保存のモデルを返し、呼ぶ側が欄を書き換えた)。
    ///
    /// かつてここには、同じbookIDの行が重複していないかを確認するための診断用ログ
    /// (全BookLayoutSettings行のbookID一覧を毎回joinして出力するもの)を仕込んでいたが、
    /// 疑っていた「フェッチが直前の挿入を見落とす」という筋ではなく@Attribute(.unique)が
    /// 真因だったと判明し(notifyChangedのコメント参照)、既に対処済みのため撤去した。
    /// 呼ばれるたびに全行を走査して文字列を組み立てる計装だったため、残しておくと
    /// DEBUGビルドでの編集操作がデータ量に比例して重くなる。
    private func existingOrNewSettings(for book: MangaBook, recording: Recording) -> RecordID {
        if let existing = settingsEntry(forBookID: book.id) {
            return existing.id
        }
        // 識別子・指紋・ブックマークは、本を開いたときにメインの外で求めたもの(`MangaBook.sourceFacts`。2026-10-11 の規約監査 ――
        // 以前はここでメインで 3 回元ファイルに問い合わせ、EPUB/PDF を初めて開くときは最初の見開きを読む前に走っていた)。
        var created = BookLayoutRow(bookID: book.id)
        // 指紋の無い本(事実を持たない本)では記録しない(比べようがない ―― ContentFingerprint.current)。
        if let fingerprint = ContentFingerprint.current(for: book) {
            created.recordedPageCount = fingerprint.pageCount
            created.recordedSourceModificationDate = fingerprint.modificationDate
            created.recordedSourceFileSize = fingerprint.fileSize
        }
        // セキュリティスコープ付きブックマークを一緒に保存しておく(ViewerViewModel.addBookmarkと
        // 同じ理由。「ブックマーク・レイアウトの編集」ウインドウから、ブックマークを1件も
        // 持たない本のサムネイルを読み込むために必要。今この本を開けている=このURLへの
        // アクセス権を持っている、という前提で開いたときに作ってある)。手がかりは行ではなく記録へ(窓口 C。札は行を作る口が付ける ―― 段 8)。
        // 保存は窓口が書いた回の終わりに 1 回。
        return rows.insert(created, anchors: book.recordAnchors, recording: recording)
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
    private func existingOrNewSettings(forBookID bookID: String, anchors: BookRowAnchors?, recording: Recording) -> RecordID {
        if let existing = settingsEntry(forBookID: bookID) {
            return existing.id
        }
        // 手がかりは行ではなく記録へ(窓口 C。札は行を作る口が付ける ―― 段 8)。
        return rows.insert(BookLayoutRow(bookID: bookID), anchors: anchors, recording: recording)
    }

    /// その本の設定の行(無ければ作る)へ `change` を当てる(保存は窓口が書いた回の終わりに 1 回)。
    private func updateSettings(for book: MangaBook, recording: Recording, _ change: (inout BookLayoutRow) -> Void) {
        rows.update(BookLayoutRow.self, id: existingOrNewSettings(for: book, recording: recording), recording: recording, change)
    }

    /// カバーの切り出し位置(始端/中央/終端、nil = そのライブラリの設定に従う)を本ごとに
    /// 記録する(ユーザー要望 2026-09-09。BookLayoutSettings.coverCropAnchorRawのコメント参照)。
    ///
    /// カバー画像そのものの指定(setCoverPageKey/setExternalCover)とは独立していて、
    /// 「カバーを既定に戻す」(clearCoverOverride)でも消えない。
    ///
    /// この変更で**カバーを作り直す必要は無い** ―― 保存してあるのは切っていない画像で、
    /// 枠へ合わせるのは表示のたびに行う(CoverImageResolver.cropped(_:to:anchor:)のコメント参照)。
    func setCoverCropAnchor(forBookID bookID: String, anchors: BookRowAnchors?, anchor: CoverCropAnchor?, recording: Recording) {
        // 「自動のままにする」という指定で、まだ1行も無い本に空の行を作らない。
        guard anchor != nil || bookLayoutSettings(forBookID: bookID) != nil else { return }
        let id = existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: recording)
        guard rows.row(BookLayoutRow.self, id: id)?.coverCropAnchor != anchor else { return }
        rows.update(BookLayoutRow.self, id: id, recording: recording) {
            $0.coverCropAnchor = anchor
            $0.updatedAt = Date()
        }
        notifyChanged(bookID: bookID, recording: recording)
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
            chosenImage: settings?.shelfCoverImageFileName
                .flatMap { coverSourceStore.document(forFileName: $0) }.map { .stored($0) },
            pageOrderOverride: settings?.pageOrderOverride,
            excludedKeys: excludedKeys,
            pageRotations: pageRotations(forBookID: bookID)
        )
    }

    func setReadingDirectionOverride(for book: MangaBook, _ direction: ReadingDirection?, recording: Recording) {
        updateSettings(for: book, recording: recording) {
            $0.readingDirectionOverride = direction
            $0.updatedAt = Date()
        }
        notifyChanged(bookID: book.id, recording: recording)
    }

    func setForcedDisplayMode(for book: MangaBook, _ mode: DisplayMode?, recording: Recording) {
        updateSettings(for: book, recording: recording) {
            $0.forcedDisplayMode = mode
            $0.updatedAt = Date()
        }
        notifyChanged(bookID: book.id, recording: recording)
    }

    /// ユーザー要望: 古いスキャン本(紙の黄ばみ等)を、きっちりした白黒に見えるよう補正する機能の
    /// 本単位でのON/OFF。ViewerViewModel.toggleContrastCorrectionから呼ばれる。
    func setContrastCorrectionEnabled(for book: MangaBook, _ enabled: Bool, recording: Recording) {
        updateSettings(for: book, recording: recording) {
            $0.contrastCorrectionEnabled = enabled
            $0.updatedAt = Date()
        }
        notifyChanged(bookID: book.id, recording: recording)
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
    func pinPageOrderIfNeeded(for book: MangaBook, allPageKeys: [String], recording: Recording) {
        guard book.pageOrderSource == .fileName else { return }
        guard bookLayoutSettings(forBookID: book.id)?.pageOrderOverride == nil else { return }
        guard PageOrder.differsByOrderSetting(keys: allPageKeys) else { return }
        let pinned = allPageKeys.sorted { compareCanonicalPageOrder($0, $1) == .orderedAscending }
        setPageOrderOverride(for: book, pinned, recording: recording)
    }

    func setPageOrderOverride(for book: MangaBook, _ order: [String]?, recording: Recording) {
        updateSettings(for: book, recording: recording) {
            $0.pageOrderOverride = order
            $0.updatedAt = Date()
        }
        notifyChanged(bookID: book.id, recording: recording)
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
    func importSourceLayoutIfNeeded(for book: MangaBook, recording: Recording) {
        let hint = book.sourceLayoutHint
        let spreadPages = book.pages.filter { $0.epubSpreadPosition != nil }
        let hasSomethingToImport = hint?.pageProgressionDirection != nil
            || hint?.forcedDisplayMode != nil
            || !spreadPages.isEmpty
        guard hasSomethingToImport else { return }
        // 既に取り込み済みなら何もしない(この判定のためだけに行を新規作成はしない)。
        if let existing = bookLayoutSettings(forBookID: book.id), existing.didImportSourceLayout { return }

        let settingsID = existingOrNewSettings(for: book, recording: recording)
        guard rows.row(BookLayoutRow.self, id: settingsID)?.didImportSourceLayout == false else { return }

        // ページ単位の見開き配置。既にその本・そのページの行がある場合は触らない
        // (ユーザーが先に設定していた内容を、ファイル側の指定で上書きしないため)。
        if !spreadPages.isEmpty {
            var existingKeys = Set(pageOverrides(forBookID: book.id).map(\.pageKey))
            for page in spreadPages {
                guard let state = page.epubSpreadPosition.map(PageLayoutState.init(epubSpreadPosition:)),
                      !existingKeys.contains(page.sortKey)
                else { continue }
                rows.insert(PageLayoutRow(bookID: book.id, pageKey: page.sortKey, state: state), recording: recording)
                existingKeys.insert(page.sortKey)
            }
        }

        rows.update(BookLayoutRow.self, id: settingsID, recording: recording) { settings in
            if settings.readingDirectionOverrideRaw == nil, let direction = hint?.pageProgressionDirection {
                settings.readingDirectionOverride = direction
            }
            if settings.forcedDisplayModeRaw == nil, let mode = hint?.forcedDisplayMode {
                settings.forcedDisplayMode = mode
            }
            settings.didImportSourceLayout = true
            settings.updatedAt = Date()
        }
        notifyChanged(bookID: book.id, recording: recording)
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
    func setCoverPageKey(for book: MangaBook, pageKey: String, displayName: String, recording: Recording) {
        applyCoverPageKey(
            to: existingOrNewSettings(for: book, recording: recording), bookID: book.id,
            pageKey: pageKey, displayName: displayName, recording: recording
        )
    }

    /// 上の、**本を読み込まずに**書く版(コレクションのメタデータ編集シート・「メタデータの編集」
    /// ウインドウのカバー列から使う。existingOrNewSettings(forBookID:anchors:)のコメント参照)。
    ///
    /// MangaBook版と別の入り口にしてあるのは、行を新しく作るときに差し替え検知の指紋を
    /// 記録できるかどうかだけが違うため ―― 本を開いている呼び出し元からその機会を奪わないよう、
    /// 実際の書き込みだけを下のapplyCoverPageKeyへ寄せてある。
    func setCoverPageKey(
        forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String, recording: Recording
    ) {
        applyCoverPageKey(
            to: existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: recording), bookID: bookID,
            pageKey: pageKey, displayName: displayName, recording: recording
        )
    }

    private func applyCoverPageKey(
        to settingsID: RecordID, bookID: String, pageKey: String, displayName: String, recording: Recording
    ) {
        rows.update(BookLayoutRow.self, id: settingsID, recording: recording) { settings in
            settings.coverPageKey = pageKey
            settings.coverPageDisplayName = displayName
            settings.externalCoverPath = nil
            settings.externalCoverBookmarkData = nil
            settings.externalCoverFileName = nil
            settings.updatedAt = Date()
        }
        notifyChanged(bookID: bookID, recording: recording)
    }

    /// 本に含まれない専用ファイルをカバーに指定する。このファイルは本の一部として扱わない
    /// (LayoutStore/BookLoaderのどこからも参照しない)ため、ビューアのページ一覧には現れない。
    /// **本を読み込まずに**書く(setCoverPageKey(forBookID:anchors:pageKey:displayName:)と同じ事情)。画像のブックマークもメインの
    /// 外で作る(2026-10-11 の規約監査。呼び出し元の無かった MangaBook 版はこのとき外した)。
    func setExternalCover(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL, recording: Recording) async throws {
        // 手がかりは記録の共通の手順で作る。作れなければその理由を投げる(カバーを選ぶ画面が知らせる)。
        let coverAnchors = try await FileSystem.run { access in try BookRowAnchors.probeRequiringBookmark(fileURL, access: access) }
        applyExternalCover(
            to: existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: recording), bookID: bookID,
            fileURL: fileURL, coverAnchors: coverAnchors, recording: recording
        )
    }

    /// 画像のブックマークは項目ごとの記録(窓口 C、札 `.externalCover`)へ、行には画像のパスだけ(`externalCoverPath`)。
    private func applyExternalCover(
        to settingsID: RecordID, bookID: String, fileURL: URL, coverAnchors: BookRowAnchors, recording: Recording
    ) {
        records.register(fileURL.path, anchors: coverAnchors, owner: .externalCover, recording: recording)
        rows.update(BookLayoutRow.self, id: settingsID, recording: recording) { settings in
            settings.externalCoverPath = fileURL.path
            settings.externalCoverBookmarkData = nil
            settings.externalCoverFileName = fileURL.lastPathComponent
            settings.coverPageKey = nil
            settings.coverPageDisplayName = nil
            settings.updatedAt = Date()
        }
        notifyChanged(bookID: bookID, recording: recording)
    }

    /// カバーの上書きを解除し、既定(本の実質的な先頭ページ)に戻す。
    func clearCoverOverride(forBookID bookID: String) {
        guard let entry = settingsEntry(forBookID: bookID), entry.row.hasCoverOverride else { return }
        // 解除は今ある指定を消すだけ(新しい痕跡を作らない)なので、消す口と同じく記録する側で書く。
        rows.update(BookLayoutRow.self, id: entry.id, recording: .kept) { settings in
            settings.coverPageKey = nil
            settings.coverPageDisplayName = nil
            settings.externalCoverPath = nil
            settings.externalCoverBookmarkData = nil
            settings.externalCoverFileName = nil
            settings.updatedAt = Date()
        }
        notifyChanged(bookID: bookID, recording: .kept)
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
    /// 失敗を空に潰したまま渡すと「参照が1つも無い」と見なして全部消してしまう ―― しかもこれは作り直せない絵だ。
    /// 2026-12-14(段 3)から行は窓口が読み、窓口は読めなかった表を空として答えるので、参照が 1 つも無いときは掃除しない(下)。
    ///
    /// 参照の無いファイルも、すぐには消さずに30日隔離する(CollectionCoverSourceStore.sweepOrphans。
    /// 2026-09-11に参照のほうが間違って消え、この掃除が元画像を131枚消した)。
    ///
    /// 保管庫の走査・隔離は FileSystem の上で(起動時に呼ばれ、画像の枚数ぶんの列挙・属性の問い合わせ・移動がメインで走っていた。
    /// 2026-10-11 の規約監査)。参照の一覧はここ(メイン)で写し取る。走っている間に作った新しい表紙は `recentFileGrace` が守る。
    /// 走っている間に古い画像が参照され直した(保存データの読み込み・取り消し)場合は隔離されうるが、隔離は 30 日消さず、次の起動の
    /// 掃除が参照の戻ったものを戻す(`CollectionCoverSourceStore.sweepOrphans` の 1)―― 受け入れた幅。
    /// - Returns: 掃除の仕事(テストが待つための口)。
    @discardableResult
    func sweepOrphanedShelfCoverImages() -> Task<Void, Never>? {
        // 表を読めなかった回は掃除しない(「参照が 1 つも無い」に化けると、使っている元画像まで隔離する)。
        guard let all = rows.allIfReadable(BookLayoutRow.self) else { return nil }
        let names = Set(all.compactMap(\.row.shelfCoverImageFileName))
        let store = coverSourceStore
        return Task { await FileSystem.run(urgency: .soon) { access in store.sweepOrphans(keeping: names, access: access) } }
    }

    /// 本に含まれる既存ページを表紙にする。displayNameはsetCoverPageKeyと同じ扱い
    /// (選んだ時点の「本の中での相対パス」を、本を読み直さずに一覧へ出すためのキャッシュ)。
    func setShelfCoverPageKey(
        forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String, recording: Recording
    ) {
        guard recording == .kept else { return }  // 記録しないなら、下で表紙の複製を消す仕事もしない
        let settingsID = existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: recording)
        // 画像指定から切り替えるときは、参照が外れる複製を、差し替えを保存した後で消す
        // (残すと二度と参照されないJPEGが保管庫に溜まる)。
        let replaced = rows.row(BookLayoutRow.self, id: settingsID)?.shelfCoverImageFileName
        rows.update(BookLayoutRow.self, id: settingsID, recording: recording) { settings in
            settings.shelfCoverImageFileName = nil
            settings.shelfCoverPageKey = pageKey
            settings.shelfCoverPageDisplayName = displayName
            settings.updatedAt = Date()
        }
        removeShelfCoverImageAfterSaving(replaced)
        notifyChanged(bookID: bookID, recording: recording)
    }

    /// 利用者が用意した画像を表紙にする。**画像はアプリの中へ複製する**
    /// (CollectionCoverSourceStoreの型コメント参照)。呼び出し側は、セキュリティスコープが
    /// 要るURLならあらかじめアクセスを開始しておくこと。
    /// 復号と再エンコードはメインアクターの外で行う(大きな画像を指定されても画面が
    /// 止まらないように。CollectionCoverSourceStore.store(imageAt:)参照)。
    func setShelfCoverImage(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL, recording: Recording) async throws {
        guard recording == .kept else { return }  // 記録しないなら画像の複製も作らない(参照の無い複製が保管庫に残る)
        let scope = FileSystem.beginAccess(fileURL)
        defer { scope.end() }
        // 先に複製を作る ―― 途中で失敗したときに、いま出ている表紙を壊さないため。
        let storedName = try await coverSourceStore.store(imageAt: fileURL)
        replaceShelfCoverImage(forBookID: bookID, anchors: anchors, with: storedName, recording: recording)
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
    func setShelfCoverImage(
        forBookID bookID: String, anchors: BookRowAnchors?, data: Data, recording: Recording
    ) async throws -> Bool {
        guard recording == .kept else { return false }  // 記録しないなら画像の複製も作らない(上と同じ)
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
           let existingDocument = coverSourceStore.document(forFileName: existing),
           let existingData = await FileSystem.run(urgency: .soon, { access in existingDocument.read(mapped: true, using: access) }),
           existingData == data {
            return false
        }

        let outcome = await CollectionCoverSourceStore.inspectAndStore(
            imported: data, into: coverSourceStore
        )
        let stored = try outcome.get()
        replaceShelfCoverImage(forBookID: bookID, anchors: anchors, with: stored.fileName, recording: recording)
        return stored.wasReencoded
    }

    /// 表紙の上書きを解除して既定(実質的な先頭ページ)に戻す。切り出し位置は消さない
    /// (clearCoverOverrideと同じ理由)。
    func clearShelfCover(forBookID bookID: String) {
        guard let entry = settingsEntry(forBookID: bookID), entry.row.hasShelfCoverOverride
        else { return }
        // 解除は消す側(clearCoverOverride と同じ)。
        rows.update(BookLayoutRow.self, id: entry.id, recording: .kept) { settings in
            settings.shelfCoverImageFileName = nil
            settings.shelfCoverPageKey = nil
            settings.shelfCoverPageDisplayName = nil
            settings.updatedAt = Date()
        }
        removeShelfCoverImageAfterSaving(entry.row.shelfCoverImageFileName)
        notifyChanged(bookID: bookID, recording: .kept)
    }

    /// 表紙を保管庫の画像 `fileName` に替える(前の画像の複製は、差し替えを保存した後で消す)。上の 2 つの setShelfCoverImage の書き込み。
    private func replaceShelfCoverImage(
        forBookID bookID: String, anchors: BookRowAnchors?, with fileName: String, recording: Recording
    ) {
        let settingsID = existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: recording)
        let replaced = rows.row(BookLayoutRow.self, id: settingsID)?.shelfCoverImageFileName
        rows.update(BookLayoutRow.self, id: settingsID, recording: recording) { settings in
            settings.shelfCoverImageFileName = fileName
            settings.shelfCoverPageKey = nil
            settings.shelfCoverPageDisplayName = nil
            settings.updatedAt = Date()
        }
        removeShelfCoverImageAfterSaving(replaced)
        notifyChanged(bookID: bookID, recording: recording)
    }

    /// 行が参照をやめた表紙の元画像を、行の保存が済んでから消す(2026-12-17 のレビュー。以前は保存より先に消していて、その間に
    /// 落ちる・保存に失敗すると、保存データが消えた画像を指したまま残った)。保存できなかったら消さない(参照の外れた画像は起動時の
    /// 掃除が隔離する)。
    private func removeShelfCoverImageAfterSaving(_ fileName: String?) {
        guard let fileName else { return }
        let store = coverSourceStore
        rows.afterSaving { saved in
            if saved { store.remove(fileName: fileName) }
        }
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
                  let source = coverSourceStore.document(forFileName: storedName)
            else { continue }
            let fileName = ShelfCoverArchive.uniqueFileName(
                forBaseName: MetadataRulesStore.baseName(forBookID: settings.bookID),
                extension: source.fileExtension.isEmpty ? "jpg" : source.fileExtension,
                used: &used
            )
            entries.append(
                ShelfCoverArchive.Entry(
                    fileName: fileName, bookID: settings.bookID, source: source
                )
            )
        }
        return entries
    }

    // MARK: - カバー画像と表紙の分離(2026-09-11の一度きりの移行)

    /// 分離の移行で、絵を引き取る本(外部ファイルのカバーの指定があり、まだ棚側の指定が無い)。行を読めなければ nil。
    /// 移行は絵をメインの外で写してから `migrateCoverSeparation` を呼ぶ(CollectionCoverExtractor.migrateShelfCoverSeparation)。
    func booksAwaitingShelfCoverSeparation() -> [String]? {
        rows.allIfReadable(BookLayoutRow.self)?
            .filter { !$0.row.hasShelfCoverOverride && $0.row.externalCoverBookmarkData != nil }
            .map(\.row.bookID)
    }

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
    ///   ―― sweepOrphanedShelfCoverImagesがフェッチの失敗を区別しているのと同じ理由。行は窓口(`Records`)から読み、読めなかった回は
    ///   `allIfReadable` の nil で区別する(2026-12-15、段 3後)。
    func migrateCoverSeparation(
        storeImage: (String) -> String?
    ) -> (images: Int, pages: Int, completed: Bool) {
        guard let all = rows.allIfReadable(BookLayoutRow.self) else {
            NSLog("%@", "qooViewer: LayoutStore.migrateCoverSeparation fetch failed")
            return (0, 0, false)
        }
        var images = 0
        var pages = 0
        for (id, settings) in all {
            guard !settings.hasShelfCoverOverride else { continue }
            if settings.externalCoverBookmarkData != nil {
                guard let storedName = storeImage(settings.bookID) else { continue }
                rows.update(BookLayoutRow.self, id: id, recording: .kept) { row in  // 一度きりの移し替え
                    row.shelfCoverImageFileName = storedName
                    row.shelfCoverPageKey = nil
                    row.shelfCoverPageDisplayName = nil
                    row.externalCoverBookmarkData = nil
                    row.externalCoverFileName = nil
                    row.updatedAt = Date()
                }
                images += 1
            } else if let pageKey = settings.coverPageKey {
                rows.update(BookLayoutRow.self, id: id, recording: .kept) { row in
                    row.shelfCoverPageKey = pageKey
                    row.shelfCoverPageDisplayName = settings.coverPageDisplayName
                    row.updatedAt = Date()
                }
                pages += 1
            }
        }
        guard images + pages > 0 else { return (0, 0, true) }
        // 起動直後の一度きりなので、保存も通知もまとめて1回だけ(markAllCoversPendingと同じ判断)。保存の失敗の中身は窓口が記録する。
        // 保存はメインの外で走る(段 8)ので、移し終えたかの答えは保存を待って見る(移す行があるときの一度きり)。
        let completed = rows.waitForWrites()
        if !completed {
            NSLog("%@", "qooViewer: LayoutStore.migrateCoverSeparation save failed (the row window logged the error)")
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
        let url = await FileSystem.run(urgency: .soon) { (access: borrowing FileAccess) -> URL? in
            // 場所の割り出しは窓口 C(`ItemStatus.judge`。ゴミ箱の中の画像も以前どおり使う)。
            switch ItemStatus.judge(.init(recordedPath: nil, bookmark: data), volumes: .current(), access: access) {
            case .present(let url), .inTrash(let url): return url
            default: return nil
            }
        }
        if let legacy, let url, let entry = settingsEntry(forBookID: bookID),
           entry.row.externalCoverPath == nil, entry.row.externalCoverBookmarkData == legacy {
            // 以前の列から記録への移し替え(新しい痕跡ではない)なので、記録する側で書く。
            records.register(url.path, anchors: BookRowAnchors(bookmarkData: legacy), owner: .externalCover, recording: .kept)
            // 今すぐ保存する(記録の登録も一緒に)。更新日は進めない(以前と同じ)。
            rows.update(BookLayoutRow.self, id: entry.id, recording: .kept) { row in
                row.externalCoverPath = url.path
                row.externalCoverBookmarkData = nil
            }
        }
        return url
    }

    /// 専用ファイルのカバーに指定した画像のパス(記録の片付け `ItemRecords.keep` に渡す)。
    var externalCoverPaths: Set<String> {
        Set(allBookLayoutSettings().compactMap(\.externalCoverPath))
    }

    // MARK: - ページ単位の設定(PageLayoutOverride)

    /// 指定した本のページ単位設定をすべて取得する(順不同)。
    ///
    /// bookLayoutSettings(forBookID:)と同じ理由(コメント参照)で、#Predicateでの絞り込みを
    /// 使わず、絞り込み無しで全件取得してからSwift側で振り分ける方式にしている。
    /// この関数はlayoutBookIDsの再構築と組み合わせて実機で問題が確認された、まさにその関数
    /// (レイアウト変更直後にこの関数の絞り込みフェッチだけが0件を返す一方、絞り込み無しの
    /// 全件フェッチでは正しく該当行が見つかっていた)。
    func pageOverrides(forBookID bookID: String) -> [PageLayoutRow] {
        rows.rows(PageLayoutRow.self, bookID: bookID).map(\.row)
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
    func pageOverride(forBookID bookID: String, pageKey: String) -> PageLayoutRow? {
        pageOverrides(forBookID: bookID).first { $0.pageKey == pageKey }
    }

    /// その本のページ単位の行を pageKey で引ける辞書にする(書き込む所が既存の行を探すため)。同じpageKeyの行が複数あった場合は、
    /// 先に現れた1件を採用する(以前と同じ基準)。
    ///
    /// 経緯: 以前は Dictionary(uniqueKeysWithValues:) を使っていたが、これは重複キーがあると実行時にトラップする(クラッシュする)。
    /// PageLayoutOverride.compositeKeyには当初@Attribute(.unique)が付いていて重複はありえない前提だったが、その制約自体がデータ消失の
    /// 原因と判明して外してある(PageLayoutOverride.swift参照)。その不具合が起きていた時期に作られた重複行が残っている環境では
    /// ここでクラッシュしうるので、重複があっても最初の1件を使う。
    private func pageEntriesByKey<R: RecordRow>(_ type: R.Type, bookID: String, pageKey: KeyPath<R, String>)
        -> [String: (id: RecordID, row: R)]
    {
        Dictionary(rows.rows(type, bookID: bookID).map { ($0.row[keyPath: pageKey], $0) }, uniquingKeysWith: { chosen, _ in chosen })
    }

    /// 指定した1ページの設定を書き換える。stateがnilなら「レイアウトなし」に戻す
    /// (行自体を削除する。詳細はPageLayoutState.swiftのコメント参照)。
    ///
    /// existingOrNewSettingsと同じく、ここにあった診断用ログ(呼び出しのたびにこの本の
    /// PageLayoutOverride全件のpageKeyをsort+joinして出力するものが、書き込み前・insert直後・
    /// save後の3箇所)も、真因(@Attribute(.unique))の判明・対処に伴って撤去した。
    func setPageLayoutState(for book: MangaBook, pageKey: String, state: PageLayoutState?, recording: Recording) {
        let bookID = book.id
        let existing = rows.rows(PageLayoutRow.self, bookID: bookID).first { $0.row.pageKey == pageKey }
        if let state {
            if let existing {
                rows.update(PageLayoutRow.self, id: existing.id, recording: recording) { $0.state = state }
            } else {
                // ページ単位のデータを新規に書き込むタイミングでも、本全体の指紋アンカー
                // (BookLayoutSettings行)が存在することを保証しておく(差し替え検知の対象を
                // 本全体設定だけでなくページ単位設定も含めるため)。
                _ = existingOrNewSettings(for: book, recording: recording)
                rows.insert(PageLayoutRow(bookID: bookID, pageKey: pageKey, state: state), recording: recording)
            }
            notifyChanged(bookID: bookID, recording: recording)
        } else if let existing {
            rows.delete([existing.id])  // 消すのは記録するかに関わらない(窓口の消す口)
            notifyChanged(bookID: bookID, recording: .kept)
        }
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
    func setPageLayoutStates(for book: MangaBook, _ changes: [String: PageLayoutState], recording: Recording) {
        guard !changes.isEmpty else { return }
        let bookID = book.id
        if writePageStates(changes, forBookID: bookID, recording: recording) {
            // setPageLayoutStateと同じく、新規行を書き込む場合は本全体の指紋アンカーの存在を
            // 保証しておく。
            _ = existingOrNewSettings(for: book, recording: recording)
        }
        notifyChanged(bookID: bookID, recording: recording)
    }

    /// ページ単位の状態を書き込む(既存の行は書き換え、無いページは足す。知らせは呼び出し側)。
    /// - Returns: 行を足したか。
    private func writePageStates(
        _ changes: [String: PageLayoutState], forBookID bookID: String, recording: Recording
    ) -> Bool {
        let existingByKey = pageEntriesByKey(PageLayoutRow.self, bookID: bookID, pageKey: \.pageKey)
        var inserted = false
        for (pageKey, state) in changes {
            if let existing = existingByKey[pageKey] {
                rows.update(PageLayoutRow.self, id: existing.id, recording: recording) { $0.state = state }
            } else {
                rows.insert(PageLayoutRow(bookID: bookID, pageKey: pageKey, state: state), recording: recording)
                inserted = true
            }
        }
        return inserted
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
        rotationChanges: [String: Int] = [:],
        recording: Recording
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
        updateSettings(for: book, recording: recording) { settings in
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
        }
        if !pageChanges.isEmpty {
            _ = writePageStates(pageChanges, forBookID: bookID, recording: recording)
        }
        writeRotations(rotationChanges, forBookID: bookID, recording: recording)
        notifyChanged(bookID: bookID, recording: recording)
    }

    // MARK: - ページごとの画像の向き(PageRotationOverride、2026-11-23)

    /// この本のページごとの画像の向き(pageKey → 元の画素から見た時計回りの回転)。記録の無いページは入らない(ファイルの向きに従う)。
    func pageRotations(forBookID bookID: String) -> [String: Int] {
        // 同じページの行が万一複数あれば、先に現れたものを採る(pageEntriesByKey と同じ基準)。
        pageEntriesByKey(PageRotationRow.self, bookID: bookID, pageKey: \.pageKey).mapValues { PageRotation.normalized($0.row.rotation) }
    }

    /// 1 ページの向きを記録する(nil なら記録を消して、ファイルの向きに戻す)。
    func setPageRotation(for book: MangaBook, pageKey: String, rotation: Int?, recording: Recording) {
        let bookID = book.id
        let existing = rows.rows(PageRotationRow.self, bookID: bookID).filter { $0.row.pageKey == pageKey }
        if let rotation {
            let value = PageRotation.normalized(rotation)
            if let first = existing.first {
                guard first.row.rotation != value || existing.count > 1 else { return }
                guard recording == .kept else { return }  // 重なった行の片付けも、記録する本でだけ(書く口と一組)
                rows.update(PageRotationRow.self, id: first.id, recording: recording) {
                    $0.rotation = value
                    $0.updatedAt = Date()
                }
                rows.delete(existing.dropFirst().map(\.id))
            } else {
                // ページ単位のデータを新しく書くときは、本全体の指紋アンカー(BookLayoutSettings行)を必ず作る
                // (setPageLayoutState と同じ。差し替え検知と、移動したときの付け替え ―― reconcileBookIDIfMoved は行を手がかりにする)。
                _ = existingOrNewSettings(for: book, recording: recording)
                rows.insert(PageRotationRow(bookID: bookID, pageKey: pageKey, rotation: value), recording: recording)
            }
            notifyChanged(bookID: bookID, recording: recording)
        } else {
            guard !existing.isEmpty else { return }
            rows.delete(existing.map(\.id))  // 消すのは記録するかに関わらない
            notifyChanged(bookID: bookID, recording: .kept)
        }
    }

    /// 取り込み(applyImportedLayout)の向きを書き込む(知らせは呼び出し側)。
    private func writeRotations(_ changes: [String: Int], forBookID bookID: String, recording: Recording) {
        guard !changes.isEmpty else { return }
        let existingByKey = pageEntriesByKey(PageRotationRow.self, bookID: bookID, pageKey: \.pageKey)
        for (pageKey, rotation) in changes {
            let value = PageRotation.normalized(rotation)
            if let existing = existingByKey[pageKey] {
                rows.update(PageRotationRow.self, id: existing.id, recording: recording) {
                    $0.rotation = value
                    $0.updatedAt = Date()
                }
            } else {
                rows.insert(PageRotationRow(bookID: bookID, pageKey: pageKey, rotation: value), recording: recording)
            }
        }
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
        let existing = rows.rows(PageLayoutRow.self, bookID: bookID).filter { pageKeys.contains($0.row.pageKey) }
        guard !existing.isEmpty else { return }
        rows.delete(existing.map(\.id))
        notifyChanged(bookID: bookID, recording: .kept)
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
        guard let current = currentFingerprint ?? ContentFingerprint.current(for: book) else { return .unaffected }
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
    func acceptCurrentContent(book: MangaBook, recording: Recording, fingerprint given: ContentFingerprint.Snapshot? = nil) {
        guard let entry = settingsEntry(forBookID: book.id) else { return }
        guard let fingerprint = given ?? ContentFingerprint.current(for: book) else { return }
        rows.update(BookLayoutRow.self, id: entry.id, recording: recording) { settings in
            settings.recordedPageCount = fingerprint.pageCount
            settings.recordedSourceModificationDate = fingerprint.modificationDate
            settings.recordedSourceFileSize = fingerprint.fileSize
        }
        notifyChanged(bookID: book.id, recording: recording)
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
        let settings = settingsEntry(forBookID: bookID)
        // 消すものが無ければ、save()も変更通知も出さずに帰る。
        // 「本ごとの保存データを削除」ウインドウの一括削除は、レイアウトを持たない本に対しても
        // この経路を通るため、早期リターンが無いと本の件数ぶんの空のsave()と
        // layoutDataDidChange通知が出る(通知1件ごとに、それを購読している各ウインドウの
        // reload()が走る。LibraryCleanupViewModel.deleteAllData参照)。
        guard settings != nil || hasPageRows(forBookID: bookID) else { return }
        if let settings {
            rows.delete([settings.id])
        }
        // ページ単位の行は全部(窓口の eraseBooks は本の行を全部消す)。
        rows.eraseBooks([bookID], in: [PageLayoutRow.self, PageRotationRow.self])
        notifyChanged(bookID: bookID, recording: .kept)
    }

    private func hasPageRows(forBookID bookID: String) -> Bool {
        !rows.rows(PageLayoutRow.self, bookID: bookID).isEmpty || !rows.rows(PageRotationRow.self, bookID: bookID).isEmpty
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
        guard let entry = settingsEntry(forBookID: bookID), entry.row.holdsNonExportedData
        else {
            deleteLayoutRow(forBookID: bookID)
            return
        }
        let settings = entry.row
        guard !settings.isBookLevelSettingEmpty || settings.didImportSourceLayout || hasPageRows(forBookID: bookID)
        else { return }
        // 消す側(新しい痕跡を作らない)。
        rows.update(BookLayoutRow.self, id: entry.id, recording: .kept) { settings in
            settings.readingDirectionOverrideRaw = nil
            settings.forcedDisplayModeRaw = nil
            settings.pageOrderOverrideJSON = nil
            settings.didImportSourceLayout = false
            settings.updatedAt = Date()
        }
        rows.eraseBooks([bookID], in: [PageLayoutRow.self, PageRotationRow.self])
        notifyChanged(bookID: bookID, recording: .kept)
    }

    // MARK: - 内部処理

    /// 操作の終わりに 1 回だけ知らせる。保存は窓口が書いた回の終わりに 1 回送り、失敗の記録も窓口の 1 か所(I1。2026-12-14 の段 3、
    /// 段 8 で保存の呼び出しをここから窓口へ移した)。
    ///
    /// 経緯(以前ここにあった `lastSaveErrorMessage` のコメントから): LayoutStoreの書き込みは一貫して`try? modelContext.save()`で
    /// エラーを黙って握りつぶしていた。「あるページのレイアウトを変更すると無関係な既存のページの設定まで消えて見える」という不具合
    /// (ユーザー報告)の調査の過程で、save()自体が実は失敗しているのにtry?がそれを隠している可能性を切り分けるため、失敗時に
    /// ログを残すようにした。最終的にこの不具合の真因は、PageLayoutOverride.compositeKey/BookLayoutSettings.bookIDに付けていた
    /// @Attribute(.unique)にあったと判明した(詳細はPageLayoutOverride.swift/BookLayoutSettings.swiftのコメント参照)。調査の途中で
    /// 疑った複数ウインドウ間の通知の再入(reentrancy)や複数ModelContextへの分裂は、いずれも無関係だったことが確認済み。
    /// 失敗の文言を持っていた `lastSaveErrorMessage` は、読む所が無かったので段 3 で外した(窓口のログに替えた)。
    /// 記録しなかった書き込み(`.discarded`)では何も変わっていないので知らせない(知らせを受けて書く所 ―― 表紙の作り直しの記録など ――
    /// を、記録しない本のために動かさない。以前は呼ぶ側がストアを呼ばずに止めていた)。
    private func notifyChanged(bookID: String, recording: Recording) {
        guard recording == .kept else { return }
        refreshLayoutBookID(bookID)
        NotificationCenter.default.post(
            name: .layoutDataDidChange, object: self, userInfo: ["bookID": bookID]
        )
    }
}
