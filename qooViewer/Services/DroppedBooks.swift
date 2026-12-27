import Foundation

/// ウインドウへ落とされた・パネルで選ばれたものを「開く」ときの下調べ(2026-09-27、ホームの操作の統一。
/// .claude/plans/home-interaction-design.md §2.4)。
///
/// 以前は `BookOpenRequest(openingCandidates:)` が先頭の 1 件だけを開き、残りを黙って捨てていた。また、開けないもの
/// (空のフォルダ・対応しないファイル)もそのまま読み込みへ回し、エラーになって**表示中の本まで閉じていた**。ここで
/// 読み込みの前に振り分ける:
///
/// - 1 件: 開いて意味があるか(`single`)。開けないと分かったら開かずに知らせる(表示中の本はそのまま)。
///   読めないフォルダ(許可が無い)は「分からない」として従来どおり開きに行く ―― アクセスを求める導線がその先にある
///   (ShelfFolderResolver.resolvedBookURL のコメント)。
/// - 複数(全部が画像のときを除く。そちらは従来どおり 1 冊にまとめる): 本だけを自然順に並べ、棚のフォルダは中の本に
///   展開して(スマートライブラリで束を展開して並びにするのと同じ)、先頭を開き、残りを「次の本・前の本」でたどれるようにする
///   (`BookSequence`。コレクション・スマートライブラリから開いたときと同じ)。本でないものは並びに入れず、数を返す。
///
/// どちらもフォルダを読むので、メインアクターの外で呼ぶこと。
nonisolated enum DroppedBooks {
    enum Single: Equatable, Sendable {
        /// 開く(本、または開いてみないと分からないもの)。
        case open
        /// 本が無い(空のフォルダ・本を含まないフォルダ・対応しないファイル)。
        case nothing
    }

    static func single(_ url: URL, order: SiblingBookOrder, access: borrowing FileAccess) -> Single {
        // 見つからないものは従来どおり開きに行く(読み込みが「見つかりません」を出す)。
        guard let kind = kind(of: url, access: access) else { return .open }
        // 画像ファイル 1 枚は、開くときだけ本になる(並びには入れない ―― `booksIn`)。
        if kind != .folder, isImageFile(url.lastPathComponent) { return .open }
        return booksIn(url, kind: kind, order: order, access: access).isEmpty ? .nothing : .open
    }

    private static func kind(of url: URL, access: borrowing FileAccess) -> ItemKind? {
        (try? access.info(url, followingLinks: true, [.kind]).get())?.kind
    }

    struct Multiple: Equatable, Sendable {
        /// 開く順の本。
        var books: [URL]
        /// 本でないので並びに入れなかった数。
        var skipped: Int
        /// 場所が応答しなくて、分からなかったもの。
        var notResponding: [URL] = []
    }

    static func multiple(_ urls: [URL], order: SiblingBookOrder) async -> Multiple {
        var seen = Set<String>()
        let unique = naturalOrderSortedByPath(urls.filter { seen.insert($0.path).inserted })
        let found = await FileSystem.each(unique, at: \.path) { url, access in
            booksIn(url, kind: kind(of: url, access: access), order: order, access: access)
        }
        return Multiple(
            books: found.flatMap { $0 ?? [] }, skipped: found.count { $0?.isEmpty == true },
            notResponding: zip(unique, found).filter { $1 == nil }.map(\.0))
    }

    /// 1 つのものから並びに入れる本。画像ファイル 1 枚は入れない(その場限りの本で、並びの 1 冊として開き直せない ――
    /// CollectionDropClassifier と同じ扱い)。
    private static func booksIn(_ url: URL, kind: ItemKind?, order: SiblingBookOrder, access: borrowing FileAccess) -> [URL] {
        guard let kind else { return [] }
        guard kind == .folder else {
            let name = url.lastPathComponent
            // StackNest の本の参照ファイルも本として開く(書庫の拡張子の一覧には入れていない。isHandoffFile)。
            return isArchiveFile(name) || isPDFFile(name) || isEpubFile(name) || isHandoffFile(name) ? [url] : []
        }
        // 画像が直下にあれば(開くフォルダの本はほとんどこれ)、名前だけの列挙で最初の画像を見つけた時点で答える。以前はどの
        // フォルダも、属性付きの一覧を「読めるか」「立ち位置」「奥の本」のために 2〜3 回作っていて、棚を落とすと何も出ないまま
        // 待った(2026-10-06 の応答性の点検 R2-6)。一覧は 1 回だけ作って立ち位置に渡す(どちらでもない中間フォルダだけは、奥の本を
        // 探すのにもう一度読む ―― `resolvedBookURL`)。
        if DirectoryBrowser.directlyContainsImageFile(url, access: access) { return [url] }
        // 読めないフォルダは「分からない」のでそのまま入れる(開いたときにアクセスを求める)。
        guard let listing = try? DirectoryBrowser.listing(in: url, sort: order.sort, access: access) else { return [url] }
        switch ShelfFolderResolver.role(of: listing, access: access) {
        case .book:
            return [url]
        case .shelf(let books) where !books.isEmpty:
            return books
        default:
            // 中間フォルダは開くときと同じく奥の最初の本(ShelfFolderResolver.resolvedBookURL)。
            let resolved = ShelfFolderResolver.resolvedBookURL(for: url, order: order, access: access)
            return resolved == url ? [] : [resolved]
        }
    }
}

/// Dock・Finder から渡されたものの下調べ(AppDelegate.application(_:open:)。2026-09-27)。ウインドウへのドロップと同じ規則
/// (DroppedBooks)で、開く要求と、本でないので開かなかった数を返す。全部が画像なら従来どおり 1 冊にまとめる。
/// 「新規ウインドウで開く…」もこれを通す(2026-10-04 の監査 O-6。以前は `BookOpenRequest.sequenced` という複数のときだけの
/// 下調べで、本が 1 冊も無いと下調べ前の要求のまま窓を作ってエラーを出していた ―― それで使われなくなったので外した)。
nonisolated enum ExternalOpenPreparation {
    struct Prepared: Sendable {
        /// 開く要求。本が 1 つも無ければ nil。
        var request: BookOpenRequest?
        var skipped = 0
        /// 場所が応答しなくて、本かどうか分からなかったもの。
        var notResponding: [URL] = []

        /// 開くものが無いときの知らせ。
        func refusal(of urls: [URL], locale: Locale) -> String {
            BookOpenFailure.notRespondingMessage(notResponding, locale: locale) ?? (urls.count == 1
                ? locale.text("“%@” can’t be opened as a book.", urls[0].lastPathComponent)
                : locale.text("None of the items can be opened as a book."))
        }

        /// 複数を開いたときに、並びに入れなかったものの知らせ。無ければ nil。
        func notice(locale: Locale) -> String? {
            let skippedNotice: String? = switch skipped {
            case 0: nil
            case 1: locale.text("1 item wasn’t opened because it isn’t a book.")
            default: locale.text("%lld items weren’t opened because they aren’t books.", skipped)
            }
            let parts = [skippedNotice, BookOpenFailure.notRespondingMessage(notResponding, locale: locale)].compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    /// - Parameter routed: 先の回でシークレットウインドウへ回した本のパス(2026-10-04 の監査 O-9)。まとめ直しの回はこれを
    ///   入れない ―― 入れると、まとめ直した並びの先頭がまた回され、一緒に渡されたノーマルの本がどこにも開かれず並びにも残らなかった
    ///   (実測)。回した本はシークレットウインドウに出ている。全部が回した本なら、要求も数えた件数も無い(知らせも出さない)。
    static func prepare(
        _ urls: [URL], order: SiblingBookOrder, excluding routed: Set<String> = []
    ) async -> Prepared {
        var seen = Set<String>()
        let unique = urls.filter { !routed.contains($0.path) && seen.insert($0.path).inserted }
        guard let first = unique.first else { return Prepared() }
        if unique.allSatisfy({ isImageFile($0.lastPathComponent) }) {
            return Prepared(request: BookOpenRequest(openingCandidates: unique))
        }
        if unique.count == 1 {
            return switch await FileSystem.read(at: first, { DroppedBooks.single(first, order: order, access: $0) }) {
            case .open?: Prepared(request: BookOpenRequest(first))
            case .nothing?: Prepared(skipped: 1)
            case nil: Prepared(notResponding: [first])
            }
        }
        let found = await DroppedBooks.multiple(unique, order: order)
        // 棚を中の本に展開した結果にも、回した本は入れない(上の routed)。
        let books = found.books.filter { !routed.contains($0.path) }
        guard let book = books.first else { return Prepared(skipped: found.skipped, notResponding: found.notResponding) }
        let sequence = books.count > 1
            ? BookSequence(entries: books.map { .file(path: $0.path) }, position: 0) : nil
        return Prepared(request: BookOpenRequest(book, sequence: sequence), skipped: found.skipped, notResponding: found.notResponding)
    }

    /// 「新規ウインドウで開く…」の下調べの答え(`prepareForNewWindow`)。
    enum NewWindowOpen: Sendable {
        /// この要求で新しい窓を作る。
        case open(BookOpenRequest)
        /// 開けるものが無い。**窓を作らず**、この文で知らせる。
        case refuse(message: String)
    }

    /// 「新規ウインドウで開く…」(本の窓に焦点が無いときの ⌘O も)の下調べ。`prepare` を通し、要求が無ければ窓を作らずに知らせる文を
    /// 返す(2026-10-04 の監査 O-6)。パネルで選んだ後の決め方をここへ出したのは、テストが**メニューの通る道**で確かめられるように
    /// (2026-10-04 のレビューの R6-6 ―― 以前のテストは `prepare` の規則だけを見ていて、メニューが下調べ前の要求で窓を作る形に
    /// 戻っても通った)。本でないので並びに入れなかった数は知らせない(docs/04)。
    static func prepareForNewWindow(
        _ urls: [URL], order: SiblingBookOrder, locale: Locale
    ) async -> NewWindowOpen {
        let prepared = await prepare(urls, order: order)
        return prepared.request.map { .open($0) } ?? .refuse(message: prepared.refusal(of: urls, locale: locale))
    }

    /// シークレットウインドウへ回した要求が連れていった本のパス(`prepare` の `routed` へ足すもの)。要求の本だけでなく、**一緒に
    /// 回した並びの本すべて** ―― 回した先の窓が「次の本」でたどる(2026-10-04 のレビューの R6-3。以前は要求の本だけを控えたので、
    /// Finder でシークレットフォルダの本 2 冊とふつうの本を一緒に開くと、種類ごとに分かれて届いたまとめ直しの回で並びの 2 冊目が
    /// また回され、ふつうの本がノーマルの窓で開かれなかった)。
    static func routedPaths(of request: BookOpenRequest) -> Set<String> {
        Set(request.urls.map(\.path)).union(request.sequence?.entries.map(\.path) ?? [])
    }

    /// 外から渡された並びに、シークレットフォルダの本とそうでない本が**混ざっていれば**、シークレットの本だけの要求とそれ以外の
    /// 要求に分ける(2026-10-05 の実機確認。`application(_:open:)` のコメント)。どちらも並びの順を保ち、それぞれ先頭から開く。
    /// 混ざっていない(片方しか無い)・並びが無いなら nil(分けずに 1 つの要求のまま扱う)。パスから URL を作る(フォルダかを
    /// 確かめる)ので `FileSystem` の上で呼ぶ。
    static func splitBySecrecy(
        _ request: BookOpenRequest, isSecret: (URL) -> Bool, access: borrowing FileAccess
    ) -> (secret: BookOpenRequest, other: BookOpenRequest)? {
        guard let sequence = request.sequence else { return nil }
        let urls = sequence.entries.map { access.fileURL(path: $0.path) }
        let secret = urls.filter(isSecret)
        let other = urls.filter { !isSecret($0) }
        func make(_ books: [URL]) -> BookOpenRequest? {
            guard let first = books.first else { return nil }
            let sequence = books.count > 1 ? BookSequence(entries: books.map { .file(path: $0.path) }, position: 0) : nil
            return BookOpenRequest(first, recordsInHistory: request.recordsInHistory, sequence: sequence)
        }
        guard let secretRequest = make(secret), let otherRequest = make(other) else { return nil }
        return (secretRequest, otherRequest)
    }
}
