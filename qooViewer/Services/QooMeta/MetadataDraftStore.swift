import Foundation
import QooMetaKit

/// メタデータの編集ウインドウで**直したが、まだロック(登録)していなかった**値の置き場(2026-09-21〜22)。**今は引き継ぐだけ**。
///
/// 2026-09-21〜22 は「ロック = 登録」で、ロックしていない本の直した値は DB に書かず、ここ(コンテナの
/// Application Support/qooMeta/drafts.json。**蔵書の名前が入る**)に持っていた。利用者の指示(2026-09-22)で、解析した本は
/// すべて DB に登録し、直した欄も行に持つようになった(`BookMetadata.edits`)ので、起動時に 1 度だけ DB へ移して
/// ファイルを消す(`migrate(into:records:rules:)`)。
///
/// ■ 読めないファイルは消さない
/// 読めなかった drafts.json(qooMeta の版が上がって `Confirmation` の形が変わった、など)は、隣へ写しを残す(`drafts.unreadable-<日時>.json`)。
@MainActor
final class MetadataDraftStore {
    nonisolated struct Draft: Codable, Hashable, Sendable {
        var confirmation: Confirmation
        /// 右クリックで選んだルールセット(nil なら自動)。
        var preset: String?
    }

    /// 下書きのファイル(文書の窓口。段 10)。
    let document: DocumentRef

    /// 読めなかったファイルの写しを残せなかった。このあいだは消さない(型コメント「読めないファイル」)。
    private(set) var holdsSaving = false

    init(document: DocumentRef = .metadataDrafts) {
        self.document = document
    }

    /// ファイルを読んだ結果(メインの外で作る)。
    nonisolated private enum FileRead: Sendable {
        case drafts([String: Draft])
        /// 読めなかった。写しを残した名前(残せなければ nil)。
        case unreadable(keptAs: String?)
    }

    /// 下書きを読んで DB へ移し、ファイルを消す。行の無い本はロックせずに登録し(直した欄とルールセットつき)、ロックしていない
    /// 行には直した欄とルールセットを入れる。**ロックした行は変えない**(以前から、登録した値が下書きより優先だった)。
    ///
    /// ファイルを読む・消すのはメインの外(2026-12-17 まではストアを作るときにメインで同期に読んでいた ―― 計画
    /// .claude/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。`rules` は読み終えた規則を渡す(`MetadataRulesStore.waitUntilLoaded`)。
    /// - Returns: 移した本の数。
    @discardableResult
    func migrate(into metadataStore: BookMetadataStore, records: Records, rules: CompiledRules) async -> Int {
        let document = document
        // `switch` の主語に複数の文の閉包を直接書くと、Xcode 26.3 が型を決められずビルドできない(CI の macOS 15)。先に変数へ受ける。
        let fileRead = await FileSystem.run(urgency: .soon) { (access: borrowing FileAccess) -> FileRead in
            // 下書きを読み、読めなかったら写しを隣に残す(drafts.unreadable-<日時>.json。同じ中身の写しがあれば足さない)。規則の settings.json と
            // 同じ形(文書の窓口の `keepAside`。段 10、計画の表 2 の 2 ―― 以前は写しへ移し、元のファイルは無くなった)。ファイルに触るので実行の場の上で。
            let readFile: FileRead
            if let data = document.read(using: access) {
                if let decoded = try? JSONDecoder().decode([String: Self.Draft].self, from: data) {
                    readFile = .drafts(decoded)
                } else {
                    readFile = .unreadable(keptAs: document.folder.keepAside(document.name, using: access))
                }
            } else {
                readFile = .drafts([:])
            }
            return readFile
        }
        let drafts: [String: Draft]
        switch fileRead {
        case .drafts(let read):
            drafts = read
        case .unreadable(let kept):
            if let kept {
                NSLog("qooViewer: the metadata drafts could not be read and were kept as %@", kept)
            } else {
                holdsSaving = true
                NSLog("qooViewer: the metadata drafts could not be read or kept aside; drafts are not saved")
            }
            return 0
        }
        // メタデータの表を読めなかった回は移さない(行は足されないのに記録の保存は成り、下のファイルを消していた ―― 2026-12-17 のレビュー)。
        guard !drafts.isEmpty, records.isReadable(BookMetadataRow.self) else { return 0 }
        var entries: [BookMetadataStore.BatchEntry] = []
        for (bookID, draft) in drafts.sorted(by: { $0.key < $1.key }) {
            guard metadataStore.metadata(forBookID: bookID)?.isLocked != true else { continue }
            let values = MetadataParsing.values(forBookID: bookID, edits: draft.confirmation, ruleSet: draft.preset,
                                                rules: rules)
            entries.append(BookMetadataStore.BatchEntry(
                bookID: bookID, values: values,
                state: BookMetadataRowState(isLocked: false, edits: draft.confirmation, ruleSet: draft.preset),
                recording: .kept))  // 一度きりの移し替え(今ある下書きを移すだけで、新しい痕跡ではない)
        }
        let count = metadataStore.upsertAll(entries)
        // DB への保存が失敗したら、ファイルは消さない(次の起動でもう一度移す。2026-09-22 の 2 回目の監査の 6)。
        // 保存はメインの外で走る(段 8)ので、終わるまで待って答えを見る。起動時に一度だけ、移す下書きがあるときだけ待つ。
        guard records.waitForWrites() else { return 0 }
        // 消すのは実行の場の上で(段 10 ―― 以前はメインで同期に消した)。
        await FileSystem.run(urgency: .soon) { access in document.folder.remove(document.name, using: access) }
        return count
    }
}
