import Foundation

/// 書き込みを記録するか(2026-12-16、要求 Q38。計画は .claude/plans/write-permission-plan-2026-12-16.md)。
///
/// 窓口の書く口(行の `Records.insert`・`update`、同定の記録の `ItemRecords.register`・`backfill`、文書の `DocumentFolder.write`・
/// `saveLatest`)は、これを必須の引数で受け、`.discarded` なら何も書かない。窓口は「なぜ記録しないか」を知らない ―― 値を決めるのは
/// 機能で、本の痕跡(読書位置・ブックマーク・レイアウト・メタデータ・履歴・キャッシュ)を書く所は `of` で決め、本の痕跡でない書き込み
/// (コレクションの行・規則・自動リネーム・フォルダの設定など)は常に `.kept` を渡す(依頼者「コレクションは常にシークレットではないと渡す」)。
/// 以前は書く所ごとに、シークレットウインドウ・記録を残さない本・シークレットフォルダの判定を別々に書いていた。
nonisolated enum Recording: Sendable, Equatable {
    case kept, discarded

    /// 本の痕跡を書いてよいか。`leavesNoRecord`(シークレットウインドウ・記録を残さない本 ―― 開いた時点の値。ビューアの
    /// `skipsPersistence`)か、**書く瞬間に**その本がシークレットフォルダの中なら `.discarded`(決定 A。以前は開いた時点の値で、
    /// 表示中にフォルダをシークレットにしても閉じるまで記録した)。
    static func of(bookID: String, leavesNoRecord: Bool) -> Recording {
        if leavesNoRecord { return .discarded }
        // テストの一覧(`secretFoldersForTesting`)も、`SecretFolderStore.currentAppWideMatcher` が読む(場所で断る判定と同じ読み方)。
        return SecretFolderStore.isSecretAppWide(path: bookID) ? .discarded : .kept
    }

    /// テストだけが使う、シークレットフォルダの一覧の差し替え。アプリの一覧(`SecretFolderStore.appWideMatcher`)は共有の状態なので
    /// テストは触らず、この値で自分の一覧を渡す(`UserFeedback.$recorder`・`SheetScripting.$responder` と同じ形)。アプリでは常に nil。
    /// 読むのは `SecretFolderStore.currentAppWideMatcher` だけ(FileSystem の中へは届かない ―― そこを読む所は入る前に写しを取る)。
    @TaskLocal static var secretFoldersForTesting: SecretFolderStore.Matcher?
}
