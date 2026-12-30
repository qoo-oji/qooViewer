import Foundation
import StackNestViewerKit
import os

/// 本の実体(フォルダ・書庫・PDF・EPUB)について、保存データの行を作る・照らし合わせるときに要る事実を、**メインの外で**
/// 1 度に求めたもの(2026-10-11 の規約監査)。`MangaBook.sourceFacts` に入れて運ぶ。
///
/// ■ なぜ要るか
/// レイアウト・ブックマーク・メタデータの行を作るとき、以前はその場(メイン)で元ファイルに問い合わせていた ――
/// ファイルノード識別子(`attributesOfItem` + ボリューム UUID)、差し替え検知の指紋(更新日時・大きさ)、セキュリティスコープ付き
/// ブックマークの作成。どれもボリュームへの問い合わせで、応答しない共有の上の本では 1 回ごとに最長約 30 秒メインが止まる。
/// しかも本を開くたびに指紋の stat が 1 回(`ViewerViewModel.init`)、EPUB/PDF を初めて開くときはレイアウトの取り込みで
/// さらに 3 回、最初の見開きを読む前にメインで走っていた。
///
/// いまは本を読み終えた直後(`BookOpening.open` の反映の前、レイアウトの編集ウインドウ・カバーを選ぶ画面・保存データの取り込みの
/// 読み込みの後)に `FileSystem` の上で 1 度だけ求め、書き込み側はこの値だけを使う(`MangaBook.recordBookmarkData` ほか)。
///
/// **振る舞いの変わる所**: 識別子・指紋・ブックマークは**開いた時点の値**になる。以前は指紋(ビューアの初期化)だけが開いた直後の
/// 値で、レイアウト・ブックマークの行は書く時点で問い合わせていた。開いている間に元ファイルが入れ替わっても、
/// 開いている間の記録は開いた時点の本のものとして揃う(次に開いたときに指紋で入れ替わりが分かる)。
nonisolated struct BookSourceFacts: Sendable {
    /// iノード + ボリューム(`FileNodeIdentifier.current`)。取れなければ nil。
    var fileNodeIdentifier: FileNodeIdentifier?
    /// 本がフォルダか。
    var isDirectory: Bool
    /// 元ファイル/フォルダの更新日時(差し替え検知の指紋。`ContentFingerprint`)。
    var modificationDate: Date?
    /// 元ファイルの大きさ(同上。フォルダでは取れない)。
    var fileSize: Int64?
    /// 行に添えるセキュリティスコープ付きブックマーク。記録しない本(シークレットウインドウ・記録の残らない本)では作らない。
    var bookmarkData: Data?

    /// 求める本体。**ブロッキングする**ので `FileSystem` の上で呼ぶ。サンドボックスで許可の要る場所なら、呼び出し側がスコープを開いておく
    /// (`FileNodeIdentifier.current` と同じ役割分担)。
    ///
    /// - Parameter makesBookmark: ブックマークも作るか(記録する本だけ)。
    static func probe(_ url: URL, makesBookmark: Bool, access: borrowing FileAccess) -> BookSourceFacts {
        let info = try? access.info(url, followingLinks: false, [.kind, .dates, .fileSize]).get()
        return BookSourceFacts(
            fileNodeIdentifier: FileNodeIdentifier.current(for: url, access: access),
            isDirectory: info?.kind == .folder,
            modificationDate: info?.modified,
            fileSize: info?.fileSize.map(Int64.init),
            bookmarkData: makesBookmark ? try? makeBookmark(for: url, access: access) : nil
        )
    }

    /// `FileSystem` の上で求める。
    static func gather(_ url: URL, makesBookmark: Bool) async -> BookSourceFacts {
        await FileSystem.run { access in probe(url, makesBookmark: makesBookmark, access: access) }
    }

    /// 事実を持たない本で、代わりの道へ落ちた(ブックマークは作らない、識別子はその場で問い合わせる ―― 段 4 で決める。Debug ビルドのアプリだけで知らせる。テストは事実の無い本を
    /// わざと組むので数えない)。アプリの中でここへ来るのは、本を組み直した所が `sourceFacts` を引き継ぎ忘れたとき
    /// (2026-10-11 のレビューで、ビューアの `ViewerViewModel.init` が落としていた)。落とすのではなくログに出す ―― 書き込み自体は正しく済む。
    static func noteMissingFacts(_ book: MangaBook, _ caller: String) {
        #if DEBUG
        guard !RuntimeEnvironment.isRunningTests else { return }
        missingFactsLogger.fault("\(caller, privacy: .public): MangaBook has no sourceFacts")
        #endif
    }

    #if DEBUG
    private static let missingFactsLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "qooViewer", category: "BookSourceFacts")
    #endif

    /// セキュリティスコープ付きブックマークを作る(ブロッキングする)。**記録(窓口 C)に置くブックマークを作るのはここだけ**
    /// (2026-12-13。以前は履歴・最後の本・コレクション・メタデータ・外部カバー・フォルダの設定・書き出しの保存先・付け替えの計画が
    /// それぞれ自分で作っていた)。機能は `BookRowAnchors.probe` / `probeRequiringBookmark` を通す ―― ここを `fileprivate` にして、
    /// 機能が自分で作り始めるとコンパイルが通らない形にしてある。
    fileprivate static func makeBookmark(for url: URL, access: borrowing FileAccess) throws -> Data {
        try access.bookmark(for: url, use: .reopenLater)
    }
}

/// 保存データの行に添える居場所の手がかり(ブックマークとファイルノード識別子)。**本を開かずに**行を作る所(カバーの指定・
/// メタデータの登録)が、`FileSystem` の上で求めてから書き込み側へ渡す(`BookSourceFacts` と同じ理由)。
nonisolated struct BookRowAnchors: Sendable {
    var fileNodeIdentifier: FileNodeIdentifier?
    var bookmarkData: Data?
    /// 載っているのを見たボリューム(`VolumeTable.volumeIdentifier`。`ItemRecord.mountVolume`)。同期フォルダ・自動リネームの対象フォルダの
    /// 「記録したボリュームがその位置に繋がっているか」だけが使う。nil は「渡さない」(記録の値を変えない)。
    var mountVolume: String?
    /// 鍵が名前を持たない項目(パスでない鍵 ―― StackNest から渡された本)の、一覧に出す名前(`ItemRecord.name`)。本の題名から
    /// (`MangaBook.recordAnchors`)。nil は「渡さない」(記録の値を変えない)。
    var name: String?
    /// 渡したアプリへ渡し直しを頼む券(`ItemRecord.reopenTicket`)。ファイルの項目のブックマークに当たる。**秘密**なので、値を伏せる
    /// 部品の型で持つ(ログ・試験の失敗の文に出さない)。nil は「渡さない」(記録の値を変えない)。
    var reopenTicket: StackNestReopenTicket?

    /// 求める本体(記録の手がかりを作る共通の手順)。**ブロッキングする**ので `FileSystem` の上で呼ぶ。ブックマークを作れなければ
    /// 識別子だけ(`bookmarkData` が nil)。
    static func probe(_ url: URL, access: borrowing FileAccess) -> BookRowAnchors {
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        return BookRowAnchors(fileNodeIdentifier: FileNodeIdentifier.current(for: url, access: access),
                              bookmarkData: try? BookSourceFacts.makeBookmark(for: url, access: access))
    }

    /// ブックマークが要る所(作れなければ記録しない・失敗を知らせる)の `probe`。作れなければその理由を投げる。
    static func probeRequiringBookmark(_ url: URL, access: borrowing FileAccess) throws -> BookRowAnchors {
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        let bookmark = try BookSourceFacts.makeBookmark(for: url, access: access)
        return BookRowAnchors(fileNodeIdentifier: FileNodeIdentifier.current(for: url, access: access), bookmarkData: bookmark)
    }

    /// 手がかりが足りないか(ブックマークか、ボリューム UUID まで持つ識別子が無い)。記録(窓口 C)に足すかの判定。
    static func isIncomplete(_ anchors: BookRowAnchors?) -> Bool {
        anchors?.bookmarkData == nil || FileNodeIdentifier.needsBackfill(anchors?.fileNodeIdentifier)
    }

    /// `FileSystem` の上で求める。`url` が nil なら nil。
    static func gather(_ url: URL?) async -> BookRowAnchors? {
        guard let url else { return nil }
        return await FileSystem.read(at: url, urgency: .soon) { access in probe(url, access: access) }
    }
}

extension MangaBook {
    /// 保存データの行に添えるブックマーク。開いたときにメインの外で作ったもの(`sourceFacts`)を使う。事実を持たない本
    /// (テストが直接組んだ本・事実を落とした不具合)では作らない(nil)。2026-12-17 まではその場でメインで作っていた
    /// (要求 Q41、計画 fs-commonization の表 2 の 16。依頼者の決定)。行の記録は手がかりが足りないと判定され(`BookRowAnchors.isIncomplete`)、
    /// 後から足される。
    var recordBookmarkData: Data? {
        if let sourceFacts { return sourceFacts.bookmarkData }
        BookSourceFacts.noteMissingFacts(self, "recordBookmarkData")
        return nil
    }

    /// 保存データの行に添えるファイルノード識別子(同上。事実を持たない本では nil ―― 2026-12-17 まではその場でメインで stat していた。
    /// 計画 fs-commonization の表 2 の 19、依頼者の決定。記録は `isIncomplete` が識別子の欠けも見るので、後から足される)。
    var recordFileNodeIdentifier: FileNodeIdentifier? {
        if let sourceFacts { return sourceFacts.fileNodeIdentifier }
        BookSourceFacts.noteMissingFacts(self, "recordFileNodeIdentifier")
        return nil
    }

    /// 行を作るときの手がかり(同上)。ファイルでない本(鍵がパスでない ―― StackNest から渡された本)は、置き場所の事実を持たないのが
    /// 正しいので事実を求めず(`noteMissingFacts` も鳴らさない)、一覧に出す名前(題名。2026-12-21)と、渡し直しを頼む券だけを渡す。
    var recordAnchors: BookRowAnchors {
        guard PlaceKey.pointsToFile(id) else { return BookRowAnchors(name: title, reopenTicket: stackNestReference?.reopenTicket) }
        return BookRowAnchors(fileNodeIdentifier: recordFileNodeIdentifier, bookmarkData: recordBookmarkData)
    }
}
