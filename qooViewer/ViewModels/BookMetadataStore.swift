import Foundation
import SwiftData
import Combine
import QooMetaKit

/// 書誌メタデータ(行の値の型 `BookMetadataRow`)の操作を、特定の本に限らず横断的に担当する。
/// 行は保存データの行の窓口(`Records`)を通して読み書きし(2026-12-14、DB 操作の共通部品化の段 4 ―― 以前はSwiftDataを直接操作し、
/// 全件の写しを自分で持っていた)、変更をNotification.Name.bookMetadataDidChange経由で他のウインドウ/ViewerViewModelへ伝える
/// (LayoutStore/BookmarkStoreと同じ設計)。
///
/// このクラス自体は「本を開いているかどうか」を意識しない。今開いている本のツールバー表示への
/// 反映は、ViewerViewModel側がbookMetadataDidChangeを購読して行う。
///
/// `modelContext` は同定の記録(`ItemRecords`)と、AppState の付け替えの候補のためだけに持つ(段 6 で記録も窓口へ移すまで。
/// アプリ全体で1つだけの`QooViewerApp.modelContainer.mainContext`を共有する ―― CLAUDE.md「SwiftData persistence」)。
@MainActor
final class BookMetadataStore: ObservableObject {
    /// 共有の 1 つ(CLAUDE.md「SwiftData persistence」)。同定の記録と、AppState が本を開いたときの付け替えの候補に使う。
    let modelContext: ModelContext
    /// 保存データの行の窓口(メタデータの表はここを通す。段 4)。
    private let rows: Records

    /// この起動の間に利用者が消した行(「メタデータを削除」・保存データの削除)。スマートライブラリはこれを作り直さない
    /// (docs/07 の約束。2026-09-22 の監査: 以前は自分がこの起動中に書いた本しか覚えておらず、削除の知らせで走った集め直しが
    /// 消した行をすぐ作り直した)。窓を開き直す・本を開くなど、ファイル名の読みだけではない書き手が書けば外れる(`applyUpsert`)。
    /// 起動し直せば空に戻る(消したことは覚えておかない ―― 利用者の指示 2026-09-22)。
    private(set) var deletedThisSession: Set<String> = []

    /// メタデータが登録されている本のbookID一覧。「メタデータの編集」ウインドウの行の
    /// 色分け、およびEPUB/PDF出力ウインドウの対象判定・インジケータ表示に使う。
    ///
    /// LayoutStore.layoutBookIDsと同じく、このストアがメタデータの表の唯一の書き込み口である
    /// ことを前提に、各更新メソッドの最後で(saveAndNotify経由で)更新する。
    @Published private(set) var registeredBookIDs: Set<String> = []

    /// 「メタデータのどれかが変わった」ことだけを表す通し番号。**値そのものに意味は無い**
    /// (CollectionStore.revisionと同じ)。
    ///
    /// DBの内容から作った値を手元に覚えている側(BookTitleResolverのタイトルのキャッシュ)が、
    /// **読むその場で**古くなっていないかを確かめるために使う。.bookMetadataDidChangeの購読でも
    /// 捨てられるが、あの通知はメインキューへ積まれる = 画面の描き直しとの前後が保証されない
    /// ため、1フレームだけ古い文字が出うる。
    @Published private(set) var revision: UInt64 = 0

    init(modelContext: ModelContext, rows: Records) {
        self.modelContext = modelContext
        self.rows = rows
        registeredBookIDs = Set(rows.all(BookMetadataRow.self).map(\.row.bookID))
    }

    // MARK: - 読み取り

    /// その本の行と id(未登録ならnil)。同じbookIDの行が万一複数あった場合は、窓口が更新日の新しい行を選ぶ(同じ日時なら先に読んだ行。
    /// 重なった行は消さない ―― 2026-12-14、計画の I10。段 4前 でこのストアに入れた選び方を、段 4 で窓口の決まりに任せた)。
    private func entry(forBookID bookID: String) -> (id: RecordID, row: BookMetadataRow)? {
        rows.rows(BookMetadataRow.self, bookID: bookID).first
    }

    /// 行のある本ごとに、選んだ 1 行(重なった行は選んだ 1 行だけ ―― 以前の全件の写しの辞書と同じ)。全部の行をなめるので、
    /// ループの中で呼ばない(起動・控えの作り直し・刈り込み・付け替えの計画の材料)。
    private func allEntries() -> [(id: RecordID, row: BookMetadataRow)] {
        Set(rows.all(BookMetadataRow.self).map(\.row.bookID)).compactMap { entry(forBookID: $0) }
    }

    func metadata(forBookID bookID: String) -> BookMetadataRow? {
        entry(forBookID: bookID)?.row
    }

    /// 登録済みのメタデータ全件(順不同)。JSONエクスポートなど、横断的に扱う経路でのみ使う。
    func allMetadata() -> [BookMetadataRow] {
        allEntries().map(\.row)
    }

    /// その本の行を、qooMeta との受け渡しの形で(ロックと直した欄つき)。
    func record(forBookID bookID: String) -> BookMetadataRecord? {
        metadata(forBookID: bookID)?.record
    }

    /// すべての行を、qooMeta との受け渡しの形で。
    ///
    /// **`revision` が同じ間は作り直さない**(2026-09-25 の監査)。行ごとに 10 余りの欄を読み、直した欄の JSON を解くので、数千行で
    /// 数十ミリ秒かかる。メタデータ生成は 1 回の読み直しで 2〜3 回、スマートライブラリは集め直すたびに呼ぶ。行の中身(値・ロック・
    /// 直した欄・ルールセット)と行の出入り・付け替えは、どれもこのストアの書き込み口を通り、最後に `revision` を進める
    /// (識別子・ブックマーク・取り込みの印だけを書く口は進めないが、それらは受け渡しの形に入っていない)。
    func allRecords() -> [String: BookMetadataRecord] {
        if let cachedRecords, cachedRecords.revision == revision { return cachedRecords.records }
        let records = Dictionary(allEntries().map { ($0.row.bookID, $0.row.record) }, uniquingKeysWith: { chosen, _ in chosen })
        cachedRecords = (revision, records)
        return records
    }

    /// `allRecords()` の控え(作った時点の `revision` と一緒に)。
    private var cachedRecords: (revision: UInt64, records: [String: BookMetadataRecord])?

    /// この本にメタデータが登録されているか。
    func isRegistered(bookID: String) -> Bool {
        registeredBookIDs.contains(bookID)
    }

    // MARK: - 書き込み

    /// メタデータを登録(既に登録済みなら上書き)する。
    ///
    /// 4項目すべてが空の内容で登録しようとした場合は、行を作らず(既にあれば削除して)
    /// 未登録状態へ戻す。「登録済みだが中身が何も無い」行は、一覧の色分け上は登録済みに
    /// 見えるのに実際には何の情報も持たないという分かりにくい状態になるため。
    ///
    /// - Parameter anchors: 分かる場合は本の場所の手がかり(セキュリティスコープ付きブックマークとファイルノード識別子)。
    ///   **メインの外で作ってから渡す**(`BookRowAnchors.gather` / `MangaBook.recordAnchors`。2026-10-11 の規約監査 ―― 以前は
    ///   本の URL を受け取り、ここでメインで作っていた)。一覧から登録する場合など、手元に無い場合はnilでよい。
    @discardableResult
    func upsert(bookID: String, values: BookMetadataValues, anchors: BookRowAnchors? = nil,
                fieldsVersion: Int = BookMetadataRow.currentFieldsVersion) -> BookMetadataRow? {
        switch applyUpsert(bookID: bookID, values: values, anchors: anchors, fieldsVersion: fieldsVersion) {
        case .updated(let metadata):
            saveAndNotify(bookID: bookID)
            return metadata
        case .removed:
            saveAndNotify(bookID: bookID)
            return nil
        case .noChange:
            return nil
        }
    }

    /// 従来の 4 つの欄だけを登録する入り口(EPUB/PDF/ComicInfo からの取り込みなど、4 つの欄しか持たない経路)。
    /// **ほかの欄(ジャンル・原作・2 人目以降の著者など)は、既にある行の値を保つ**(4 つの欄の取り込みで消さない)。
    ///
    /// `volumeSort` は巻数(並べ替え用)。EPUB/PDF/ComicInfo からの取り込みは、ファイルに書かれた巻数が
    /// 「シリーズの中の位置」の数なので、それを渡す(書き出しは並べ替え用の数を書くため、書き出したファイルを
    /// 読み込み直したときに並べ替え用の数として戻す。BookMetadataRow.exportableVolumeSort)。nil なら、巻数が
    /// 変わったときに捨てるだけ。
    @discardableResult
    func upsert(
        bookID: String,
        author: String,
        title: String,
        series: String,
        seriesIndex: String,
        volumeSort: Double? = nil,
        anchors: BookRowAnchors? = nil
    ) -> BookMetadataRow? {
        // 4 つの欄だけの登録は、以前の版の欄の登録と同じ扱い(空の欄を埋めるかを、メタデータの編集ウインドウで尋ねる)。
        // 既にいまの版の行なら、その版のまま。
        upsert(bookID: bookID, values: mergedLegacyValues(bookID: bookID, author: author, title: title,
                                                         series: series, seriesIndex: seriesIndex,
                                                         volumeSort: volumeSort),
               anchors: anchors, fieldsVersion: metadata(forBookID: bookID)?.fieldsVersion ?? 0)
    }

    /// 4 つの欄を、既にある行のほかの欄に重ねたもの。
    private func mergedLegacyValues(bookID: String, author: String, title: String, series: String,
                                    seriesIndex: String, volumeSort: Double?) -> BookMetadataValues {
        var values = metadata(forBookID: bookID)?.values ?? BookMetadataValues()
        var authors = values.authors
        let trimmedAuthor = author.trimmingCharacters(in: .whitespaces)
        if trimmedAuthor.isEmpty {
            authors = []
        } else if authors.first != trimmedAuthor {
            authors = [trimmedAuthor] + authors.dropFirst()
        }
        values.authors = authors
        values.title = title
        values.series = series
        if values.volume != seriesIndex.trimmingCharacters(in: .whitespaces) { values.volumeSort = nil }
        values.volume = seriesIndex
        if let volumeSort { values.volumeSort = volumeSort }
        return values
    }

    /// まとめて登録するための入り口(JSONインポート用)。取り込んだ件数を返す。
    ///
    /// upsert(...)を1件ずつ呼ぶと、そのたびにsave()とbookMetadataDidChange通知が出る。
    /// 通知1件につき、それを購読しているウインドウ(「メタデータの編集」「EPUB出力」「PDF出力」・
    /// 開いている本のビューア)のreload()が1回走り、EPUB/PDF出力のreload()は対象の本ごとに
    /// セキュリティスコープ付きブックマークの解決まで行うため、件数の二乗に比例したディスクI/Oに
    /// なっていた。save()も通知もそれぞれ1回にまとめる
    ///
    /// `values` が nil の件は登録を外す(メタデータの編集ウインドウの「登録を外す」と取り消し)。
    @discardableResult
    func upsertAll(_ entries: [BatchEntry]) -> Int {
        var changedBookIDs: [String] = []
        var importedCount = 0
        for entry in entries {
            let outcome: UpsertOutcome
            if let values = entry.values {
                outcome = applyUpsert(bookID: entry.bookID, values: values, anchors: entry.anchors,
                                      fieldsVersion: entry.fieldsVersion, state: entry.state,
                                      onlyIfUnlocked: entry.onlyIfUnlocked)
            } else if let existing = self.entry(forBookID: entry.bookID) {
                rows.delete([existing.id], deferred: true)
                deletedThisSession.insert(entry.bookID)
                outcome = .removed
            } else {
                outcome = .noChange
            }
            switch outcome {
            case .updated:
                importedCount += 1
                changedBookIDs.append(entry.bookID)
            case .removed:
                changedBookIDs.append(entry.bookID)
            case .noChange:
                break
            }
        }
        guard !changedBookIDs.isEmpty else { return 0 }

        save("upsertAll() for \(changedBookIDs.count) book(s)")
        // `registeredBookIDs` は写しの上で直してから 1 度だけ差し替える(`@Published` の集合へ 1 件ずつ入れると、そのたびに
        // 知らせが飛ぶ。2,207 件の初回登録でここだけ 76 ms だった ―― 2026-09-22 の 2 回目の監査の実測)。
        var registered = registeredBookIDs
        for bookID in changedBookIDs {
            if entry(forBookID: bookID) != nil {
                registered.insert(bookID)
            } else {
                registered.remove(bookID)
            }
        }
        if registered != registeredBookIDs { registeredBookIDs = registered }
        advanceRevision(changing: changedBookIDs)
        // どの本かを特定しない通知として1回だけ投げる(全件リセットと同じ形。
        // 購読側は"bookID"が無い通知を「本を問わず対象」として扱う。BookMetadata.swift参照)。
        // 1 冊だけのときは、その本の通知にする(開いている本のビューアが、自分の本かどうかを見分けられるように)。
        let userInfo: [String: Any]? = changedBookIDs.count == 1 ? ["bookID": changedBookIDs[0]] : nil
        NotificationCenter.default.post(name: .bookMetadataDidChange, object: self, userInfo: userInfo)
        return importedCount
    }

    /// 画面を持たない自動の登録(スマートライブラリ・メタデータの編集ウインドウを開いたとき)を区切る件数
    /// (`upsertAllInBatches`)。
    nonisolated static let registrationBatchSize = 500

    /// `upsertAll` を `batchSize` 件ずつ、合間にメインを譲りながら書く(2026-09-22 の 2 回目の監査の 2)。
    ///
    /// 解析した本はすべて行を持つので、スマートライブラリを初めて出したとき・メタデータの編集ウインドウを初めて開いたときに、
    /// 数千冊を一度に登録する。実測(本番の写し、2,207 行): 1 回の `upsertAll` で 362 ms(適用 88 / save 191 /
    /// `registeredBookIDs` 76)、その間メインが止まった(最大 506 ms)。区切れば 1 回の止まりは 1 区切りぶんになる。
    /// 知らせは区切りごとに出る(受け手は bookID の無い知らせとして読み直す)。取り消されたら残りは書かない(次に解析された
    /// ときに書かれる ―― 登録は何度やっても同じ結果になる)。
    /// - Parameter didWrite: 1 区切りを書き終えるたびに、その区切りの件を渡す(どこまで書けたかを控える側のため)。
    @discardableResult
    func upsertAllInBatches(_ entries: [BatchEntry], batchSize: Int = registrationBatchSize,
                            didWrite: ([BatchEntry]) -> Void = { _ in }) async -> Int {
        var total = 0
        var start = 0
        while start < entries.count, !Task.isCancelled {
            let end = min(start + max(1, batchSize), entries.count)
            let batch = Array(entries[start..<end])
            total += upsertAll(batch)
            didWrite(batch)
            start = end
            // `Task.yield()` ではなく眠る: 譲った先がメインキューの同じ汲み出しの中で戻ってくると、入力の処理が挟まらない。
            if start < entries.count { try? await Task.sleep(for: .milliseconds(1)) }
        }
        return total
    }

    /// upsertAll(_:)へ渡す1件分。
    struct BatchEntry {
        let bookID: String
        /// 登録する値。nil なら登録を外す。
        let values: BookMetadataValues?
        /// 分かる場合は本の場所の手がかり(upsert(...)のanchorsと同じ意味。メインの外で作ったもの)。
        let anchors: BookRowAnchors?
        /// 欄の版(BookMetadataRow.fieldsVersion)。以前の保存データの JSON から読んだ行は 0。
        let fieldsVersion: Int
        /// ロックと直した欄。nil なら今の行のまま(新しい行は、`onlyIfUnlocked` でなければロックして作る ―― 保存データの
        /// 読み込みのように、利用者が登録した値を入れる経路)。
        var state: BookMetadataRowState?
        /// ファイル名から読み直した値を書く経路(規則の変更・スマートライブラリ)。**ロックした行には書かない**。
        /// 新しい行はロックせずに作る。
        var onlyIfUnlocked = false

        init(bookID: String, values: BookMetadataValues?, anchors: BookRowAnchors? = nil,
             fieldsVersion: Int = BookMetadataRow.currentFieldsVersion, state: BookMetadataRowState? = nil,
             onlyIfUnlocked: Bool = false) {
            self.bookID = bookID
            self.values = values
            self.anchors = anchors
            self.fieldsVersion = fieldsVersion
            self.state = state
            self.onlyIfUnlocked = onlyIfUnlocked
        }
    }

    /// 1件ぶんの登録内容を反映する。**save()も通知も行わない**(呼び出し側がまとめて行う)。
    private enum UpsertOutcome {
        case updated(BookMetadataRow)
        /// すべての欄が空だったため、既存の行を削除した。
        case removed
        /// すべての欄が空で、かつ元から行が無かった(DBに触れていない)。値が同じだった場合も。
        case noChange
    }

    private func applyUpsert(bookID: String, values: BookMetadataValues, anchors: BookRowAnchors?,
                             fieldsVersion: Int, state: BookMetadataRowState? = nil,
                             onlyIfUnlocked: Bool = false) -> UpsertOutcome {
        let values = values.trimmed
        let existing = entry(forBookID: bookID)
        if onlyIfUnlocked, existing?.row.isLocked == true { return .noChange }

        guard !values.isEmpty else {
            guard let existing else { return .noChange }
            rows.delete([existing.id], deferred: true)
            return .removed
        }

        if let existing {
            // 同じ値なら書かない(メタデータの編集ウインドウは、行が変わるたびに登録済みの本を書き直す)。
            let unchanged = existing.row.values == values && existing.row.fieldsVersion == fieldsVersion
                && (state == nil || existing.row.rowState == state)
            if !unchanged {
                rows.update(BookMetadataRow.self, id: existing.id, deferred: true) { row in
                    row.values = values
                    row.fieldsVersion = fieldsVersion
                    if let state { row.apply(state) }
                    row.updatedAt = Date()
                }
            }
            // 識別子・ブックマークは記録へ(窓口 C。識別子は持っていないときだけ書き足す決まりは記録の側)。
            let filled = anchors.map { records.register(bookID, anchors: $0, owner: .metadata) } ?? false
            return unchanged && !filled ? .noChange : .updated(metadata(forBookID: bookID) ?? existing.row)
        }

        var created = BookMetadataRow(bookID: bookID)
        records.register(bookID, anchors: anchors, owner: .metadata)
        created.values = values
        created.fieldsVersion = fieldsVersion
        created.apply(state ?? (onlyIfUnlocked ? BookMetadataRowState(isLocked: false) : .locked))
        rows.insert(created, deferred: true)
        // ファイル名の読みだけの書き手(スマートライブラリ・規則の読み直し)以外が作ったら、消した印を外す。
        if !onlyIfUnlocked { deletedThisSession.remove(bookID) }
        return .updated(created)
    }

    // MARK: - ファイル名の解析・ファイルの書誌情報の登録(2026-09-22)

    /// ファイル(EPUB/PDF/ComicInfo.xml)の書誌情報を取り込む。**1 冊につき 1 度だけ、ロックしていない行にだけ**。
    /// 利用者が直した欄は変えず、それ以外をファイルの値にする(利用者の指示 2026-09-22)。取り込んだ値は直した欄として持つ
    /// (規則を変えてもファイル名の読みに戻らない。「メタデータを再生成」ではファイル名の読みに戻る)。
    /// - Returns: 取り込んだか。
    @discardableResult
    func importSourceMetadata(bookID: String, source: SourceBookMetadata, rules: CompiledRules,
                              anchors: BookRowAnchors? = nil) -> Bool {
        let row = metadata(forBookID: bookID)
        guard row?.isLocked != true, row?.didImportSourceMetadata != true else { return false }
        let current = row?.rowState ?? BookMetadataRowState(isLocked: false)
        var state = current
        state.edits = MetadataParsing.merging(source, into: current.edits)
        let values = MetadataParsing.values(forBookID: bookID, edits: state.edits, ruleSet: state.ruleSet, rules: rules)
        let outcome = applyUpsert(bookID: bookID, values: values, anchors: anchors,
                                  fieldsVersion: BookMetadataRow.currentFieldsVersion, state: state)
        guard let imported = entry(forBookID: bookID) else {
            if case .removed = outcome { saveAndNotify(bookID: bookID) }
            return false
        }
        rows.update(BookMetadataRow.self, id: imported.id, deferred: true) { $0.didImportSourceMetadata = true }
        saveAndNotify(bookID: bookID)
        return true
    }

    /// ファイルの書誌情報を取り込み済みの印を立てる(保存データの JSON の読み込み。`ExportedBookMetadataEntry.importedSourceMetadata`)。
    /// ロックした行にも立てる(外したときに取り込み直さないように)。
    func markSourceMetadataImported(_ bookIDs: Set<String>) {
        let targets = bookIDs.compactMap { entry(forBookID: $0) }.filter { !$0.row.didImportSourceMetadata }
        guard !targets.isEmpty else { return }
        for target in targets {
            rows.update(BookMetadataRow.self, id: target.id, deferred: true) { $0.didImportSourceMetadata = true }
        }
        save("markSourceMetadataImported() for \(targets.count) book(s)")
    }

    /// ほかに覚えている理由の無い、ファイル名の読みだけの行を消す(`BookMetadataRow.isParsedOnly`。2026-09-22 の 2 回目の監査の 3)。
    ///
    /// 解析した本はすべて行を持つ(本を開いた・スマートライブラリに並んだ・メタデータの編集ウインドウに並んだ)が、読書位置
    /// (「データを保持する本の数」で間引かれる)と違い、行は間引かれなかった。メタデータの編集ウインドウの一覧は「このアプリが
    /// 知っている本」(`KnownBooks`)で、そこには行を持つ本も入るので、**行があるから一覧に出て、一覧に出るから行が残る** ――
    /// 読書位置を間引かれた本・スマートライブラリの対象から外したフォルダの本・消した本の行が一覧に並び続け、窓を開くたびの
    /// 読み直し(`ProposalIndex`)と登録の量も増え続けた。
    ///
    /// 消すのは、ロックも直した欄も無く(消しても同じ行がまたできる)、`known`(行のほかに本を覚えている理由 ―― 読書位置・
    /// ブックマーク・レイアウト・コレクション)にも無く、`folders`(スマートライブラリの対象フォルダ。機能を OFF にして
    /// いても残す)の中にも無い本の行だけ。
    /// - Returns: 消した行の数。
    @discardableResult
    /// - Parameter folderBooks: 対象フォルダの中に今ある本(スマートライブラリが最後に探した一覧)。渡したときは、対象フォルダの中でも
    ///   ここに無い本の行は消す(2026-09-22 の監査。以前は対象フォルダの中の行を無条件に残し、Finder で消した・名前を変えた本の
    ///   古いパスの行がメタデータの編集ウインドウに灰色で残り続けた)。nil(一覧が無い・探しきれていない)なら今までどおり残す。
    func pruneParsedOnlyRows(keeping known: Set<String>, keepingFolders folders: [String],
                             folderBooks: Set<String>? = nil) -> Int {
        let targets = allEntries().filter { target in
            let row = target.row
            guard row.isParsedOnly, !known.contains(row.bookID) else { return false }
            guard folders.contains(where: { MountTable.path(row.bookID, isAtOrUnder: $0) }) else { return true }
            return folderBooks.map { !$0.contains(row.bookID) } ?? false
        }
        guard !targets.isEmpty else { return 0 }
        rows.delete(targets.map(\.id), deferred: true)
        save("pruneParsedOnlyRows() for \(targets.count) book(s)")
        registeredBookIDs.subtract(targets.map(\.row.bookID))
        revision &+= 1
        NotificationCenter.default.post(name: .bookMetadataDidChange, object: self, userInfo: nil)
        return targets.count
    }

    /// 以前の版の欄で登録した行(`fieldsVersion` がいまより古い)の bookID。
    var outdatedFieldBookIDs: Set<String> {
        Set(allEntries().map(\.row).filter { $0.fieldsVersion < BookMetadataRow.currentFieldsVersion }.map(\.bookID))
    }

    /// 以前の版の欄で登録した行の、**空の欄だけ**をファイル名から読んだ値で埋める(登録した値はそのまま)。
    /// 埋める欄: ジャンル・イベント・原作・情報(2 つ目からの値も)と、2 人目以降の著者(先頭の著者が同じときだけ)。埋めたら今の版にする。
    /// - Returns: 版を上げた行の数。
    @discardableResult
    func fillMissingFields(of bookIDs: some Sequence<String>, reading: (String) -> BookMetadataValues) -> Int {
        var count = 0
        for bookID in bookIDs {
            guard let found = entry(forBookID: bookID), found.row.fieldsVersion < BookMetadataRow.currentFieldsVersion else { continue }
            let row = found.row
            let read = reading(bookID)
            var values = row.values
            if values.genre.isEmpty { values.genre = read.genre }
            if values.event.isEmpty { values.event = read.event }
            // 原作・情報は値をいくつも持てるので、2 つ目からの値(`moreValues`)ごと埋める(2026-10-01 のレビュー: 先頭だけを写して
            // 版を上げていたので、2 つ目からの値は二度と埋まらなかった)。
            for key in BookMetadataValues.moreValueKeys where values.allValues(key).isEmpty {
                values.setAllValues(key, to: read.allValues(key))
            }
            if values.authors.count <= 1, read.authors.count > 1, read.authors.first == values.authors.first ?? read.authors.first {
                values.authors = read.authors
            }
            rows.update(BookMetadataRow.self, id: found.id, deferred: true) {
                $0.values = values
                $0.fieldsVersion = BookMetadataRow.currentFieldsVersion
                $0.updatedAt = Date()
            }
            count += 1
        }
        guard count > 0 else { return 0 }
        save("fillMissingFields() for \(count) book(s)")
        revision &+= 1
        NotificationCenter.default.post(name: .bookMetadataDidChange, object: self, userInfo: nil)
        return count
    }

    /// 登録を解除する(未登録なら何もしない)。
    func delete(forBookID bookID: String) {
        guard let existing = entry(forBookID: bookID) else { return }
        rows.delete([existing.id], deferred: true)
        deletedThisSession.insert(bookID)
        saveAndNotify(bookID: bookID)
    }

    // MARK: - bookIDの追従・URL解決

    /// ユーザー要望(他のモデルと同様): メタデータが付いている本が、同一ボリューム内で移動・
    /// リネームされた場合でも登録内容を引き継げるようにする(ボリュームを跨いだ移動は諦める)。
    /// LayoutStore.reconcileBookIDIfMoved(book:)と同じ考え方。AppState.open(url:)から、本を
    /// 開くたびに呼ばれる想定。
    /// - Returns: 付け替えた元の `bookID`(複数あれば 1 つ)。付け替えなかったら nil。AppState が読書位置を同じ先へ付け替えるのに使う。
    @discardableResult
    ///
    /// 新しいパスに**ファイル名の読みだけの行**(`isParsedOnly`)があれば、古い行(ロック・直した欄のあるもの)で置き換える
    /// (2026-09-22、利用者の報告。解析した本はすべて登録するので、スマートライブラリやメタデータの編集ウインドウが先に新しい
    /// 名前の行を作っていると、以前は「新しいパスに行がある」で付け替えをやめ、直した値とロックが古い名前に取り残された)。
    /// - Parameter candidates: この本と同じファイルノードを指す記録の鍵(LayoutStore の同名の引数のコメント)。
    func reconcileBookIDIfMoved(book: MangaBook, candidates: [String]) -> String? {
        let current = metadata(forBookID: book.id)
        if let current, !current.isParsedOnly { return nil }
        // 同じiノードを指す行が過去のパスぶん複数残っている場合に備えて、最後に更新された
        // 行を選ぶ(LayoutStoreと同じ基準)。新しいパスに読みだけの行があるときは、読みだけではない行だけを候補にする。
        guard let matched = candidates.filter({ $0 != book.id }).compactMap({ metadata(forBookID: $0) })
            .filter({ current == nil || !$0.isParsedOnly })
            .max(by: { $0.updatedAt < $1.updatedAt })
        else { return nil }

        // 付け替えは窓口が行う(新しいパスの読みだけの行を消してから動かすのも、窓口の置き換えの決まり `yieldsToRelocatedRow`。
        // 段 4 ―― 以前はここで行を消し、`bookID` を書き換えていた)。更新日は進めない(付け替えは利用者の編集ではない。
        // アプリの中の移動の `applyBookRelocation`・LayoutStore と同じ ―― 2026-12-14、計画の I11。以前は今にしていて、
        // 次の付け替えの候補の選び方が変わった)。
        let oldBookID = matched.bookID
        guard rows.rekeyBooks([oldBookID: book.id], in: [BookMetadataRow.self])[oldBookID] == book.id else { return nil }
        if !matched.isLocked {
            NotificationCenter.default.post(name: .bookMetadataUnlockedRowsRelocated, object: self)
        }
        registeredBookIDs.remove(oldBookID)
        // `allRecords()` の控えは古いパスの項目も外す(書いた本だけを差し替える控えなので、ここで言わないと古いパスの項目が残り、
        // メタデータ生成が実在しないパスに行を作り直していた ―― 2026-10-05 のコードレビュー)。
        saveAndNotify(bookID: book.id, alsoChanging: [oldBookID])
        return oldBookID
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> { Set(rows.all(BookMetadataRow.self).map(\.row.bookID)) }

    /// アプリ自身が移した・名前を変えた本のメタデータを新しいパスへ付け替える(BookRelocationPlan の型コメント)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        // 動かす組は窓口が付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。新しいパスに
        // 読みだけの行があり、その行がこの付け替えで出ていかないなら、古い行(ロック・直した欄のあるもの)で置き換えるのも窓口の
        // 決まり(`yieldsToRelocatedRow`。reconcileBookIDIfMoved と同じ。段 4 ―― 以前はここで行を消し、`bookID` を書き換えていた)。
        let moved = rows.rekeyBooks(plan.bookIDs, in: [BookMetadataRow.self])
        guard !moved.isEmpty else { return 0 }
        let relocatedUnlocked = moved.values.contains { metadata(forBookID: $0)?.isLocked == false }
        registeredBookIDs = knownBookIDs
        revision &+= 1
        NotificationCenter.default.post(name: .bookMetadataDidChange, object: self, userInfo: nil)
        if relocatedUnlocked { NotificationCenter.default.post(name: .bookMetadataUnlockedRowsRelocated, object: self) }
        return moved.count
    }

    /// ファイルノード識別子・セキュリティスコープ付きブックマークを持たない行について、
    /// 本を開けた(=アクセス権を持っている)タイミングで補完する。
    /// ItemRecords.register の識別子の決まり(無いか UUID が無いときだけ書く)と同じ考え方。
    /// - Parameter anchors: 本を開いたときにメインの外で求めた手がかり(`MangaBook.recordAnchors`。2026-10-11 の規約監査 ――
    ///   以前は本の URL を受け取り、ここでメインでブックマークを作っていた)。
    func backfillIdentifiers(forBookID bookID: String, anchors: BookRowAnchors) {
        guard metadata(forBookID: bookID) != nil,
              records.register(bookID, anchors: anchors, owner: .metadata) else { return }
        // 行は変えない(書くのは同定の記録だけ ―― 窓口の外なので、コンテキストを直に保存する。段 6 で記録も窓口へ移すまで)。
        do {
            try modelContext.save()
            lastSaveErrorMessage = nil
        } catch {
            logSaveFailure("backfillIdentifiers() failed for bookID=\(bookID): \(error)")
        }
    }

    // MARK: - 内部処理

    /// 直近のsave()が失敗した場合のエラーメッセージ(デバッグ用)。
    /// LayoutStore.lastSaveErrorMessageと同じ目的(try?で握りつぶさず、Console.appから
    /// 追えるようにしておく)。
    private(set) var lastSaveErrorMessage: String?

    /// 本の場所の手がかり(ブックマークと識別子)。**ファイルに触る**ので、多くの本をまとめて作るときはメインの外で
    /// (`fillLocators`。2026-09-23 の 3 回目の監査の低: メタデータの編集ウインドウの一括の操作で、数千冊ぶんをメインで作っていた)。
    /// 作るのは記録の共通の手順(`BookRowAnchors.probe`)。
    nonisolated static func makeLocator(for url: URL) -> BookRowAnchors {
        BookRowAnchors.probe(url)
    }

    /// 手がかり(窓口 C の記録)。
    var records: ItemRecords { ItemRecords(modelContext: modelContext) }

    /// 手がかりの無い行に、メインの外で作った手がかりを入れる(`upsertAll` の `anchors` と同じく、まだ無いときだけ)。
    /// 行の値・形は変えないので、変更の知らせは出さない。
    func fillLocators(_ locators: [String: BookRowAnchors]) {
        let known = knownBookIDs
        var entries: [String: BookRowAnchors?] = [:]
        for (bookID, locator) in locators where known.contains(bookID) { entries[bookID] = locator }
        guard records.register(entries, owner: .metadata) else { return }
        // 書くのは同定の記録だけ(窓口の外なので、コンテキストを直に保存する。段 6 で記録も窓口へ移すまで)。
        do {
            try modelContext.save()
            lastSaveErrorMessage = nil
        } catch {
            logSaveFailure("fillLocators save() failed: \(error)")
        }
    }

    /// - Parameter alsoChanging: `bookID` のほかに行が消えた・移った本(`allRecords()` の控えの差し替えの相手。通知は `bookID` だけ)。
    private func saveAndNotify(bookID: String, alsoChanging otherBookIDs: [String] = []) {
        save("save() for bookID=\(bookID)")
        if metadata(forBookID: bookID) != nil {
            registeredBookIDs.insert(bookID)
        } else {
            registeredBookIDs.remove(bookID)
        }
        advanceRevision(changing: [bookID] + otherBookIDs)
        NotificationCenter.default.post(
            name: .bookMetadataDidChange, object: self, userInfo: ["bookID": bookID]
        )
    }

    /// `revision` を進める。`allRecords()` の控えが今の `revision` のものなら、書いた本の項目だけを差し替えて新しい `revision` の
    /// 控えにする(2026-10-05 の効率の監査 B12。以前は 1 欄直すたび・メタデータ生成が 500 件書くたびに、次の `allRecords()` が全行を
    /// 作り直した ―― 5 万行で約 0.5 秒、1 回の直しで 2 回以上)。差し替えた項目は全部を作り直したときと同じ値(`record` は行から作る)。
    /// 控えが古い(ほかの口で `revision` が進んだ後まだ作っていない)なら何もしない(次の `allRecords()` が全部作る)。
    private func advanceRevision(changing bookIDs: [String]) {
        let isMemoFresh = cachedRecords?.revision == revision
        revision &+= 1
        guard isMemoFresh, var records = cachedRecords?.records else {
            cachedRecords = nil
            return
        }
        // 控えから手放してから書き換える(辞書を写さずにその場で直す)。
        cachedRecords = nil
        for bookID in bookIDs { records[bookID] = metadata(forBookID: bookID)?.record }
        cachedRecords = (revision, records)
    }

    /// 遅らせて書いた行(窓口)と、同定の記録だけの書き込みを保存し、結果を `lastSaveErrorMessage` に残す(下書きの移行が見る)。
    /// 記録は窓口の外なので(段 6 で窓口へ移すまで)、値が変わらず記録だけが変わった回は窓口に遅らせた保存が無く、`flush()` では
    /// 保存されない ―― そのためコンテキストに変更が残っていれば直に保存する(以前の、毎回の `modelContext.save()` と同じ範囲)。
    private func save(_ detail: String) {
        guard rows.flush() else {
            logSaveFailure("\(detail) failed (the row window logged the error)")
            return
        }
        if modelContext.hasChanges {
            do {
                try modelContext.save()
            } catch {
                logSaveFailure("\(detail) failed: \(error)")
                return
            }
        }
        lastSaveErrorMessage = nil
    }

    private func logSaveFailure(_ detail: String) {
        let message = "qooViewer: BookMetadataStore.\(detail)"
        lastSaveErrorMessage = message
        #if DEBUG
        print(message)
        #endif
        NSLog("%@", message)
    }
}
