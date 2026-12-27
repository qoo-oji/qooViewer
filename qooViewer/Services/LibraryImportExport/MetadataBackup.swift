import Foundation
import SwiftData

/// 保存データの書誌メタデータ(書き出しと読み込み)。
extension LibraryImportExportService {
    /// 登録済みのメタデータをすべて書き出す。
    ///
    /// 他のカテゴリと違い「ファイルが見つからなかった本」を集めていない(ExportResultへも
    /// 積まない)。メタデータは本の中身に一切依存しない情報で、書き出すために実ファイルを
    /// 開く必要が無く、ファイルが今そこにあるかどうかは書き出せるかどうかに影響しないため。
    static func exportMetadata(stores: Stores) -> [ExportedBookMetadataEntry] {
        let rows = stores.metadata.allMetadata()
        // 識別子は項目ごとの記録(窓口 C)から 1 回の問い合わせで(読書位置・ブックマーク・レイアウトと同じ)。
        let anchors = stores.metadata.records.anchorsNow(for: rows.map(\.bookID))
        return rows
            .map { ExportedBookMetadataEntry($0, identifier: anchors[$0.bookID]?.fileNodeIdentifier) }
            // 出力の並びを安定させる(allMetadata()は辞書の値のため順不同)。同じ内容の
            // ライブラリから書き出したJSONが毎回同じ並びになり、差分を取りやすい。
            .sorted { $0.bookID < $1.bookID }
    }

    /// メタデータを取り込む。
    ///
    /// 他のカテゴリと異なり、本を読み込む必要が無い(ページキーへの変換が要らない)ため、
    /// ファイルが今そこに無い本のメタデータもそのまま取り込める。これは意図した挙動で、
    /// 「外付けボリュームを繋いでいない状態で別マシンの設定を取り込む」ような使い方ができる。
    ///
    /// - overwrite: ファイルの内容で既存の登録を置き換える。
    /// - merge: まだ登録が無い本にだけ追加する(既存の登録は一切変更しない)。
    ///
    /// ■ メインを長く止めない(2026-10-06 の応答性の点検 R4-2)
    /// 以前は 1 件ごとの場所の照合と、行ごとのブックマークの作成・識別子の stat(`upsertAll` の `sourceURL`)を、await を挟まずに
    /// メインで回していた。メタデータ生成が作った行はブックマークを持たないので、同じ Mac への復元でも行の数だけ作り、実在する本
    /// 5000 件で 8.6 秒止まった(実測。読み込み中の回転表示も止まる)。いまは照合を区切ってメインを譲り(`yieldPeriodically`)、書き込みも
    /// 区切り(`upsertAllInBatches`)、手がかり(ブックマークと識別子)は FileSystem の上でまとめて作ってから入れる(`fillLocators` ――
    /// メタデータの編集ウインドウの一括の操作と同じ)。
    static func applyMetadata(
        _ entries: [ExportedBookMetadataEntry], policy: ImportPolicy,
        stores: Stores, summary: inout ImportSummary
    ) async {
        // 1件ずつupsertせず、まとめてupsertAllへ渡す。1件ごとにsave()と変更通知が出ると、
        // 通知を購読しているウインドウのreload()が件数ぶん走り、件数の二乗に比例した
        // ディスクI/Oになる(BookMetadataStore.upsertAll(_:)のコメント参照)。
        var batch: [BookMetadataStore.BatchEntry] = []
        batch.reserveCapacity(entries.count)
        var sourceImported = Set<String>()
        // 他のカテゴリと同じく、ファイルノード識別子による照合を優先し、解決できた場合は
        // 現在のパスをbookIDとして使う(別マシン/移動後でパスが変わっていても引き継げる)。手がかりはメインで集め
        // (書き込みはループの後の upsertAll だけなので、識別子の索引を作って使う)、解決はまとめて FileSystem の上で(`locateAll`)。
        let located = await locateAll(await gatherHints(
            entries.map { ($0.bookID, $0.fileNodeIdentifier) }, records: stores.layouts.records
        ), identifies: false)
        // 手がかりを後から作る本(bookID → 見つかった場所)。
        var locatorTargets: [String: URL] = [:]
        for (index, entry) in entries.enumerated() {
            await yieldPeriodically(index)
            let resolvedURL = located[index]?.url
            let bookID = resolvedURL?.path ?? entry.bookID
            let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
            guard recording == .kept else {
                summary.secretFolderSkippedBookIDs.insert(bookID)
                continue
            }
            // 「足す」は、利用者が手を入れた行を変えない ―― 画面の約束は「既存のものは変えない」。置き換えるのはファイル名の読み
            // だけの行(`isParsedOnly`。2026-09-22 から解析した本はすべて行を持つので、それを「まだ無い」とみなす)。以前はロックした
            // 行だけを除いていて、ロックしていない行の直した欄・ルールセットが、読み込んだ値で黙って置き換わった(2026-09-22 の監査)。
            if policy == .merge, let existing = stores.metadata.metadata(forBookID: bookID), !existing.isParsedOnly { continue }
            // 書き出した版の欄の版のまま入れる。版の無い以前のファイル(formatVersion 4 以前・qooMeta の書き出し)の行は、
            // qooMeta の欄が無ければ以前の版の欄の登録として入れる(空の欄を埋めるかを尋ねる。importedFieldsVersion)。
            batch.append(BookMetadataStore.BatchEntry(bookID: bookID, values: entry.values,
                                                      fieldsVersion: entry.importedFieldsVersion,
                                                      state: entry.importedState, recording: recording))
            if let resolvedURL { locatorTargets[bookID] = resolvedURL }
            if entry.importedSourceMetadata == true { sourceImported.insert(bookID) }
        }
        // 「足す」は、照合の間(メインを譲っている間)に利用者が手を入れた行を変えない ―― 書く直前に確かめ直す(コードレビュー)。
        if policy == .merge {
            batch.removeAll { stores.metadata.metadata(forBookID: $0.bookID).map { !$0.isParsedOnly } ?? false }
        }
        // ファイルの書誌を取り込み済みの印(行の値とは別に持つので、書いた後で立てる)は、区切りごとに立てる ―― 最後にまとめて立てると、
        // 区切りの間にその本を開いたとき、ファイルの書誌を取り込み直してしまう(コードレビュー)。
        summary.metadataImportedBooks += await stores.metadata.upsertAllInBatches(batch) { written in
            stores.metadata.markSourceMetadataImported(Set(written.map(\.bookID)).intersection(sourceImported))
        }
        // 手がかりはファイルに触るので FileSystem の上でまとめて作る(上の型コメント)。書いた行のうち、まだ無いものにだけ入る。
        let written = Set(batch.map(\.bookID))
        let targets = locatorTargets.filter { written.contains($0.key) }
        if !targets.isEmpty {
            let bookIDs = Array(targets.keys)
            let locators = await FileSystem.each(bookIDs, at: \.self) { BookMetadataStore.makeLocator(for: targets[$0]!, access: $1) }
            stores.metadata.fillLocators(Dictionary(uniqueKeysWithValues: zip(bookIDs, locators).compactMap { id, locator in
                locator.map { (id, $0) }
            }))
        }

    }
}
