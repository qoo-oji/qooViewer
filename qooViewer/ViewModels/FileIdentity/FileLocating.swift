import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// **「場所を指定…」**(2026-12-06、計画の段 4。仕様 docs/plans/file-identity-spec-2026-12-06.md §6)。見つからない本に、新しい場所を
/// 教え直す操作。どこから呼んでも同じこれ 1 つ(コレクションの「見つかりません」のダイアログ・見つからない本の一覧・保存データの削除の
/// ウインドウ・メタデータの編集)。
///
/// 流れ:
/// 1. 開くパネル(初期位置は、記録のブックマークが覚えている最後の場所の、在るいちばん近い上のフォルダ)。種類で絞る ―― フォルダの本は
///    フォルダだけ、ファイルの本は本のファイルだけを選べる(仕様の「種類が合わなければ断る」を、断る場面を作らない形で)。
/// 2. 登録の確かめ(`FileRegistration.inspect`。ゴミ箱の中・リンクは理由を添えて断る)。
/// 3. 同じフォルダに在った、ほかの見つからない本のうち、新しいフォルダに同じ名前で在るものを 1 回尋ねる(一覧つき)。それ以上は探さない。
/// 4. 付け替えは、アプリの中の移動と同じ 1 本の入口(`FileRecordStore.relocateAtUserRequest` → `FileSystemChangeCenter`)。
/// 5. 選んだ先の本がすでにコレクションに入っていて付け替えられなかった本は、黙って外さず、理由を添えた一覧で外すかを尋ねる
///    (利用者の決まり 2026-12-06。付け替えの決まり `BookRelocationPlan.moves` は、移った先に行がある表を付け替えない)。
///
/// 取り消し(⌘Z)の対象にしない(保存データの削除ではない。もう一度「場所を指定…」できる ―― 仕様 §6)。外した本は今までどおり取り消せる。
/// シークレットウインドウでは呼ばない(呼び出し側が淡色にする)。
///
/// ■ メインの負担(書いた時点の確かめ)
/// ファイルに触るのは FileIO の上だけ(初期位置・確かめ・ほかの本の確かめ、どれも期限つき)。メインでするのは、判定の答えの写し
/// (`statusByPath`)を 1 回なめることと、コレクションの本の索引(`items(forBookID:)`)を本ごとに 2 回引くこと(コレクション機能が ON のときだけ)。保存は付け替えの入口で
/// まとめて 1 回(アプリの中の移動と同じ)。
@MainActor
struct FileLocating {
    let fileRecords: FileRecordStore
    /// 付け替えられなかったコレクションの本を尋ねるため(無ければ尋ねない)。
    let collectionStore: CollectionStore?
    /// 外したときの取り消しの積み場所。
    weak var undo: DataUndoStack?
    let locale: Locale

    enum Outcome: Equatable {
        /// 付け替えを流した(冊数と、指した 1 冊の新しい実体のパスと、付け替えた物すべての元のパス ――「ほかの N 冊」を含む。一覧が
        /// 行を消すのに使う。2026-12-06 の実機確認: 指した 1 冊の行しか消さず、一緒に付け替えた本が「見つからない」のまま残った)。
        case relocated(count: Int, destination: String, from: [String])
        case cancelled
        /// 断った・できなかった(理由はもう知らせてある)。
        case refused

        var isRelocated: Bool { relocatedCount != nil }

        var relocatedCount: Int? {
            if case .relocated(let count, _, _) = self { return count }
            return nil
        }

        /// 付け替えた物の元のパス(付け替えなかったときは空)。
        var relocatedFromPaths: Set<String> {
            if case .relocated(_, _, let from) = self { return Set(from.map(MountTable.normalized)) }
            return []
        }
    }

    /// FileIO の上の確かめを待つ長さ(応答しない共有の上では待つのをやめる ―― 判定の束の期限と同じ)。
    nonisolated static let probeLimit: Duration = .seconds(5)

    /// 「ほかの本」の登録の確かめ(**テストの口**。既定は共通の登録)。テストホストはアプリの入れ物の中の一時フォルダを使うので、いつも
    /// ブックマークを作れる ―― 作れなかった本を外すこと(`otherBooks`)を確かめるテストが差し替える。
    var inspectOther: @Sendable (URL) -> FileRegistration.Outcome = { FileRegistration.inspect($0, makesBookmark: true) }

    init(fileRecords: FileRecordStore, collectionStore: CollectionStore?, undo: DataUndoStack?, locale: Locale) {
        self.fileRecords = fileRecords
        self.collectionStore = collectionStore
        self.undo = undo
        self.locale = locale
    }

    /// 本 1 冊の新しい場所を尋ねて付け替える。
    /// - Parameters:
    ///   - bookID: 本の記録のパス(見つからない本のパス)。
    ///   - name: パネルの題に出す名前。
    ///   - window: パネルを付けるウインドウ(nil ならキーウインドウ ―― `WindowSheet`)。
    func locate(bookID: String, name: String, window: NSWindow? = nil) async -> Outcome {
        let old = MountTable.normalized(bookID)
        let probe = fileRecords.probe(forPath: old)
        let isDirectory = probe?.isDirectory ?? BookFileName.bookExtension(forBookID: old).isEmpty

        // 1. パネル。
        let bookmark = probe?.bookmark
        let initialFolder = try? await FileIO.withDeadline(Self.probeLimit) {
            await FileIO.perform { () -> URL? in
                // ブックマークのデータから最後のパスを読む(ファイルに触らない)。無ければ記録のパス。
                let last = bookmark.flatMap { URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: $0)?.path } ?? old
                return FileBrowserListing.nearestExistingAncestor(of: URL(filePath: last))
            }
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !isDirectory
        panel.canChooseDirectories = isDirectory
        panel.allowsMultipleSelection = false
        if !isDirectory {
            panel.allowedContentTypes = (archiveExtensions.sorted() + ["pdf", "epub"]).compactMap { UTType(filenameExtension: $0) }
        }
        panel.message = String(format: text("Choose the new location of “%@”."), name)
        panel.prompt = text("Choose")
        if let initialFolder = initialFolder ?? nil { panel.directoryURL = initialFolder }
        guard let chosen = await WindowSheet.chooseURLs(panel, for: window)?.first else { return .cancelled }

        // 2. 登録の確かめ。
        guard let outcome = try? await FileIO.withDeadline(Self.probeLimit, {
            await FileIO.perform { FileRegistration.inspect(chosen, makesBookmark: true) }
        }) else {
            UserFeedback.beep()
            return .refused
        }
        let chosenName = chosen.lastPathComponent
        let facts: FileRegistration.Facts
        switch outcome {
        case .accepted(let accepted):
            facts = accepted
        case .refused(.inTrash):
            refuse(String(format: text("“%@” can’t be used because it’s in the Trash."), chosenName))
            return .refused
        case .refused(.symbolicLink), .refused(.alias):
            refuse(String(format: text("“%@” can’t be used because it’s a link or an alias."), chosenName))
            return .refused
        case .notFound:
            UserFeedback.beep()
            return .refused
        }
        // パネルで種類を絞っているので、合わないのはパネルの外から来た答えだけ(念のため。黙って何もしない、にしない)。
        guard facts.isDirectory == isDirectory else {
            UserFeedback.beep()
            return .refused
        }
        // 元の場所そのもの(本が戻っていた)。付け替えるものは無い。次の判定で「在る」になるよう確かめ直す。
        if MountTable.normalized(facts.path) == old {
            fileRecords.scheduleJudgement(paths: [old])
            return .cancelled
        }

        // フォルダの本に、本でないフォルダ(棚)を指したら断る。付け替えると、次の起動の掃除(`NonBookFolderSweeper`)がその保存データを
        // 取り消せずに消す。パネルで何も選ばずに「選択」を押すと開いていたフォルダが返るので、現実に起きる(2026-12-07、PR #5 の振り分け
        // docs/plans/pr5-review-triage-2026-12-07.md の 8 回目)。判定は掃除と同じ `BookExistenceProbe.isNonBookFolder`(子をすべて読めた
        // ときだけ「本でない」)。フォルダの設定(`nonBookPaths`)はもともと本でないので確かめない。
        if isDirectory, !(fileRecords.nonBookPaths?() ?? []).contains(old) {
            let chosenPath = facts.path
            guard let isNonBook = try? await FileIO.withDeadline(Self.probeLimit, {
                await FileIO.perform { BookExistenceProbe.isNonBookFolder(at: chosenPath) }
            }) else {
                UserFeedback.beep()
                return .refused
            }
            if isNonBook {
                refuse(String(format: text("“%@” can’t be used because it isn’t a book."), chosenName))
                return .refused
            }
        }

        // 3. 同じフォルダに在った、ほかの見つからない本。
        var moves: [(from: String, to: FileRegistration.Facts)] = [(old, facts)]
        let others = await otherBooks(besides: old, movedTo: facts.path)
        if !others.isEmpty, await confirmOthers(others, folder: (facts.path as NSString).deletingLastPathComponent) {
            moves += others
        }

        // 開いている本は付け替えない(そのビューアが古いパスへ書き続ける。付け替えの入口も見送る ―― AppStores)。**付け替えの入口と
        // 同じ重なりの決まり**(`BookRecordRelocator.excludingOpenBooks`: 元か先と、開いている本のどちらかがもう一方の中)で確かめる。
        // 以前はパスが同じときだけ見ていて、フォルダの設定の先の中で本を読んでいると、ここを通り抜けて入口に断られ、理由の無いビープ
        // だけになった(2026-12-07、PR #5 のレビュー)。
        if let openPath = Self.openBookBlocking(moves.map { ($0.from, $0.to.path) }, openBookIDs: ViewerViewModel.openBookIDs) {
            refuse(String(format: text("“%@” is open in qooViewer."), (openPath as NSString).lastPathComponent))
            return .refused
        }

        // 5 の材料は付け替える前に集める(付け替えられない本は古いパスのまま残る)。コレクション機能が OFF の間は引かない・尋ねない
        // (2026-12-07、同定の外の点検表 ―― OFF の間は `CollectionItem` を引かない決まり。外さなかった本の行は古いパスに残るだけで、
        // ON に戻すと起動時の見つからない本の確認に出る)。
        let asksCollections = collectionStore?.isLibraryFeatureEnabled == true
        let blocked = moves.filter { move in
            guard asksCollections, let collectionStore else { return false }
            return !collectionStore.items(forBookID: move.from).isEmpty
                && !collectionStore.items(forBookID: MountTable.normalized(move.to.path)).isEmpty
        }.map(\.from)

        // 4. 付け替え。
        guard fileRecords.relocateAtUserRequest(moves) else {
            UserFeedback.beep()
            return .refused
        }

        // 5. 付け替えられなかったコレクションの本を、外すか尋ねる。
        if let collectionStore, collectionStore.isLibraryFeatureEnabled, !blocked.isEmpty {
            let sweep = collectionStore.alreadyInCollectionSweep(bookIDs: blocked)
            if !sweep.isEmpty { await offerRemoving(sweep, from: collectionStore) }
        }
        return .relocated(count: moves.count, destination: MountTable.normalized(facts.path), from: moves.map(\.from))
    }

    /// 付け替えを止める、開いている本のパス(無ければ nil)。元か先と開いている本のどちらかがもう一方の中なら止める(付け替えの入口
    /// `BookRecordRelocator.excludingOpenBooks` と同じ決まり)。**テストの口**(開いている本の表はプロセスで 1 つなので、値を渡す)。
    nonisolated static func openBookBlocking(_ moves: [(from: String, to: String)], openBookIDs: Set<String>) -> String? {
        guard !openBookIDs.isEmpty else { return nil }
        let openPaths = openBookIDs.map { URL(filePath: $0).path }.sorted()
        for move in moves {
            let urls = [URL(filePath: move.from), URL(filePath: move.to)]
            guard FileBrowserOperations.openBookConflict(among: urls, openBookPaths: openPaths) != nil else { continue }
            let keys = urls.map { FileOperationService.comparisonKey($0.path) }
            return openPaths.first { FileOperationService.overlaps(key: FileOperationService.comparisonKey($0), anyOfKeys: keys) }
                ?? move.to
        }
        return nil
    }

    // MARK: - ほかの本

    /// `old` と同じフォルダに在った見つからない本のうち、`newPath` のフォルダに同じ名前で在り、登録を受けられ、**ブックマークを作れた
    /// もの**(2026-12-06、ブランチのレビューの B1。利用者の決定)。パネルが許可を渡すのは選んだ 1 冊だけで、ほかの本のブックマークは
    /// 新しいフォルダが許可の中(フォルダのアクセス許可)のときしか作れない。作れなかった本を付け替えると「在る」と出るのに開けない
    /// (名前の変更に付いていけない exFAT・NAS では古いブックマークも解けない)ので、並べない ―― 1 冊ずつ「場所を指定…」で指せば、
    /// パネルが許可を渡す。
    private func otherBooks(besides old: String, movedTo newPath: String) async -> [(from: String, to: FileRegistration.Facts)] {
        let newFolder = (newPath as NSString).deletingLastPathComponent
        // 同じフォルダの中で名前を変えただけなら、同じ名前で探しても元の場所そのもの(見つからない)。
        guard newFolder != (old as NSString).deletingLastPathComponent else { return [] }
        let candidates = fileRecords.notFoundPaths(besides: old)
        guard !candidates.isEmpty else { return [] }
        let kinds = Dictionary(uniqueKeysWithValues: candidates.map {
            ($0, fileRecords.probe(forPath: $0)?.isDirectory ?? BookFileName.bookExtension(forBookID: $0).isEmpty)
        })
        let inspect = inspectOther
        let found = try? await FileIO.withDeadline(Self.probeLimit) {
            await FileIO.perform { () -> [(String, FileRegistration.Facts)] in
                candidates.compactMap { candidate in
                    let name = (candidate as NSString).lastPathComponent
                    let url = URL(filePath: newFolder).appending(component: name)
                    guard case .accepted(let facts) = inspect(url), facts.bookmark != nil,
                          facts.isDirectory == kinds[candidate] else { return nil }
                    return (candidate, facts)
                }
            }
        }
        // 選んだ 1 冊の先(`newPath`)へ動く候補と、先が重なる候補は並べない(2 冊を 1 つのファイルへ付け替えない ―― 付け替えは先に
        // 記録がある物を消して片方だけ残すので、2 冊の保存データが 1 つのファイルに混ざるか古いパスに取り残された。2026-12-07、PR #5 の
        // レビュー: 見つからない a を、同じフォルダに在った b の名前のファイルへ指したとき)。
        let chosen = MountTable.normalized(newPath)
        var destinations: Set<String> = [chosen]
        return (found ?? []).compactMap { candidate, facts in
            guard destinations.insert(MountTable.normalized(facts.path)).inserted else { return nil }
            return (from: candidate, to: facts)
        }
    }

    /// 「ほかの N 冊の場所も変えますか」を 1 回尋ねる(一覧つき。見つからない本の一覧と同じ部品)。
    private func confirmOthers(_ others: [(from: String, to: FileRegistration.Facts)], folder: String) async -> Bool {
        let rows = others.map { LocateOtherBooksSheet.Row(title: BookFileName.displayName(forBookID: $0.to.path), path: $0.to.path) }
        let folderName = (folder as NSString).lastPathComponent
        // 冊数で英語の単複が変わるので、書式ではなく埋め込みで引く(文字列カタログの plural)。
        let title = text("Change the location of \(others.count) other books to “\(folderName)” too?")
        let response = await HostedSheet.run(title: title, locale: locale) { finish in
            LocateOtherBooksSheet(title: title, rows: rows, finish: finish)
        }
        return response == .OK
    }

    // MARK: - 付け替えられなかった本

    /// 見つからない本の一覧と同じシートで、外すかを尋ねる。チェックしたものだけを外す(⌘Z で戻る)。
    private func offerRemoving(_ sweep: CollectionStore.MissingBookSweep, from store: CollectionStore) async {
        final class Choice {
            var books: Set<UUID>
            init(_ books: Set<UUID>) { self.books = books }
        }
        // 答える役が応答だけを返したとき(テスト)は、シートの既定(全部チェック)。
        let choice = Choice(Set(sweep.books.map(\.id)))
        let response = await HostedSheet.run(title: text("Remove these books from their collections?"), locale: locale) { finish in
            MissingBooksCleanupSheet(
                sweep: sweep,
                onRemove: { books, _ in
                    choice.books = books
                    finish(.OK)
                },
                onCancel: { finish(.cancel) },
                dismissesItself: false
            )
        }
        guard response == .OK, !choice.books.isEmpty else { return }
        // 尋ねている間にコレクション機能が切られたら外さない(待った後に旗を見直す決まり。項目の消えた機能のデータは書かない)。
        guard store.isLibraryFeatureEnabled else {
            UserFeedback.beep()
            return
        }
        DataUndoStack.applyMissingBookSweep(sweep, books: choice.books, collections: [], in: store, recordingOn: undo)
    }

    // MARK: - 付け替えが届くのを待つ

    /// 「場所を指定…」で付け替えた本の保存データが書き換わるのを待つ見張り(一覧を自分で作り直す画面 ―― 保存データの削除のウインドウ)。
    ///
    /// 付け替えは知らせの道(`FileSystemChangeCenter` のまとめる間隔 → `AppStores` → 付け替え役 → 計画作りは FileIO の上)を通って少し後に
    /// 当たり、ストアを書き換え終えた直後に付け替え役が `.booksDidRelocate`(`BookRelocationNotice`)を出す ―― 行の無い本でも出す。それが完了の
    /// 合図なので、**自分が付け替えた元のパスを含む知らせ**を待つ(2026-12-08、保存データの読み書きの共通化の段 4 で直した)。以前は
    /// `.booksDidRelocate` のどれか、または 2 秒で目を覚ましていた: ほかの本の付け替えの知らせで先に起き、付け替えの前に一覧を読み直して移した本が
    /// 古いパスのまま残った(並んで走るテストで実際に落ちた)。2 秒には根拠が無く(理由に書かれていた「行の無い本は知らせが来ない」は、付け替え役が
    /// 行の無い本にも知らせを出すようになって成り立たない)、遅いボリュームで計画作りが長引けば同じく早すぎた。期限は置かない ―― 「場所を指定…」が
    /// `.relocated` と答えるのは知らせの道へ流せたときだけで、流した付け替えは必ず付け替え役まで届く。待つ側の Task を取り消せば(画面を閉じた)
    /// すぐ戻る。
    ///
    /// **`locate` を呼ぶ前に作る。** `locate` は付け替えを流した後に、外すかを尋ねるシートを出すことがあり、その答えを待つ間に知らせが届きうる。
    /// 作った時から届いた知らせを持っておき、`wait(for:)` はすでに届いていればすぐ戻る。
    final class RelocationWatch {
        private var received: [BookRelocationNotice] = []
        /// deinit(メインの外)からも外すので `nonisolated(unsafe)`(書くのは init と stop だけ ―― どちらもメイン)。
        nonisolated(unsafe) private var token: NSObjectProtocol?
        private var pending: (targets: [String], continuation: CheckedContinuation<Void, Never>)?

        init() {
            token = NotificationCenter.default.addObserver(forName: .booksDidRelocate, object: nil, queue: .main) { [weak self] note in
                guard let notice = BookRelocationNotice(note) else { return }
                MainActor.assumeIsolated { self?.receive(notice) }
            }
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }

        /// `fromPaths`(`Outcome.relocated` の `from`)のどれかを付け替えた知らせが届くまで待つ。待つ側の Task が取り消されたら戻る。
        func wait(for fromPaths: [String]) async {
            let targets = fromPaths.map(MountTable.normalized)
            guard !targets.isEmpty, !received.contains(where: { Self.matches($0, targets) }) else { return }
            received.removeAll()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    pending = (targets, continuation)
                }
            } onCancel: {
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.finish() } }
            }
            stop()
        }

        private func receive(_ notice: BookRelocationNotice) {
            guard let pending else {
                received.append(notice)
                return
            }
            if Self.matches(notice, pending.targets) { finish() }
        }

        private func finish() {
            guard let pending else { return }
            self.pending = nil
            pending.continuation.resume()
        }

        private func stop() {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            received.removeAll()
        }

        private static func matches(_ notice: BookRelocationNotice, _ targets: [String]) -> Bool {
            targets.contains { notice.newBookID(for: $0) != nil }
        }
    }

    // MARK: -

    private func refuse(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: text("OK"))
        _ = WindowSheet.runAsFinderDialog(alert)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, language: locale)
    }
}
