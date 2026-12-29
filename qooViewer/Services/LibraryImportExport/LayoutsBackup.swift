import Foundation
import SwiftData

/// 保存データのレイアウト設定(書き出しと読み込み)。
extension LibraryImportExportService {
    static func applyLayouts(
        _ layouts: [ExportedBookLayoutEntry], policy: ImportPolicy,
        stores: Stores,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        let follower = BookIDFollower()  // ほかの本を読み込んでいる間に移った本は、移った先へ
        for entry in layouts {
            // 本を読み込めないとき(見つからない本・ファイルでない本)は、JSON の鍵のまま足す(読書状態と同じ形。2026-12-21 ―― 以前は
            // 飛ばしていた)。指紋は記録せず、ブックマークの振り直しもしない(本を開いたときに既存の経路が埋める)。
            let (bookID, book) = await loadBook(
                bookID: follower.current(of: entry.bookID), fileNodeIdentifier: entry.fileNodeIdentifier,
                stores: stores,
                cachesPageList: cachesPageList, makesBookmark: true
            )
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbookID(実際の現在のパス)を使う。
            // シークレットフォルダの本は、上書きで消す前に飛ばす(ブックマークと同じ)。
            let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
            guard recording == .kept else {
                summary.secretFolderSkippedBookIDs.insert(bookID)
                continue
            }
            let layout = entry.layout
            // 差し替え検知(2.5節)の指紋を正しく記録するため、必ず実ファイルを読み込んだ
            // MangaBook(book)を使う(ページを持たないスタブでは指紋が不正確になり、次に
            // この本を開いたときに誤って「差し替えられた」と判定されてしまう)。
            let existingSettings = stores.layouts.bookLayoutSettings(forBookID: bookID)
            // 手元のブックマークのうち鍵を持たない古い行(1.36 以前)の番号は、取り込む前の並びの従来順で数えたもの。並びを
            // 書き換える前に、その従来順の鍵を控えておく(下の振り直し。鍵を持つ行しか無ければ作らない ―― 並べ直しが要るので)。
            let legacyKeysBeforeImport: [String] = book.flatMap { book in
                stores.bookmarks.bookmarks(forBookID: bookID).contains { $0.pageKey == nil }
                    ? EffectivePageOrder.legacyOrderedPageKeys(
                        for: book, pageOrderOverride: existingSettings?.pageOrderOverride,
                        excludedKeys: stores.layouts.excludedPageKeys(forBookID: bookID)
                    )
                    : nil
            } ?? []

            if policy == .overwrite {
                // 行ごとは消さない ―― JSONに無いコレクション表紙・カバー画像などが同居している
                // (LayoutStore.discardPageLayoutのコメント参照)。
                stores.layouts.discardPageLayout(forBookID: bookID)
            }

            // マージ時、本全体の設定(読み方向・見開き強制・ページ順)は「まだ何も設定されて
            // いない場合にのみ」まとめて適用する(一部の項目だけ穴埋めするのではなく、
            // 「本全体設定」を1つの単位として扱う。既存の一部だけを上書きして中途半端な
            // 組み合わせになるのを避けるため)。
            let hasExistingBookLevelSettings = policy == .merge && existingSettings?.isBookLevelSettingEmpty == false
            let readingDirection = hasExistingBookLevelSettings
                ? nil : layout.readingDirection.flatMap(ReadingDirection.init(stableID:))
            let forcedDisplayMode = hasExistingBookLevelSettings
                ? nil : layout.forcedDisplayMode.flatMap(DisplayMode.init(stableID:))
            // フォルダの本の鍵は絶対パスなので、書き出した後に本が動いていれば鍵の頭も付け替える(ブックマークと同じ。
            // 2026-09-22 の監査。PageKeyRelocation)。
            let relocatedKey = { (key: String) in
                PageKeyRelocation.relocated(key, fromBookID: entry.bookID, toBookID: bookID) ?? key
            }
            // 重なった鍵はここでは落とさない(本の側に同じ sortKey のページが 2 枚ある本では正しい並びの一部。数は読む側の
            // EffectivePageOrder がページ数までに抑える ―― 2026-10-25 の監査 A1-6)。
            let pageOrder = hasExistingBookLevelSettings
                ? nil : layout.pageOrder.flatMap { $0.isEmpty ? nil : $0.map(relocatedKey) }

            // 経緯(ユーザー報告): JSONインポートが非常に遅い。Xcodeのコンソールを見る限りJSONを
            // 1行読むたびにSQLiteへの書き込みが起きているように見える、との指摘。実際、以前は
            // 本全体設定を最大3回、ページ単位設定をpages.countぶんループしてそれぞれ
            // setReadingDirectionOverride等/setPageLayoutStateを個別に呼んでおり、そのたびに
            // 同期save()+reloadLayoutBookIDs()(全件フェッチ)+通知が走っていた(ページ単位設定は
            // 本によっては数百〜数千件になる)。ここでは反映すべき変更をpageChangesへ集計するに
            // とどめ、実際の書き込みはapplyImportedLayout(_:)へまとめて渡すことで、この本につき
            // 保存・再フェッチ・通知を1回にまとめる。
            var pageChanges: [String: PageLayoutState] = [:]
            if let pages = layout.pages {
                let existingKeys = policy == .merge
                    ? Set(stores.layouts.pageOverrides(forBookID: bookID).map(\.pageKey))
                    : []
                for (exportedKey, pageState) in pages {
                    let pageKey = relocatedKey(exportedKey)
                    if policy == .merge, existingKeys.contains(pageKey) { continue }
                    guard let state = PageLayoutState(rawValue: pageState.state) else { continue }
                    pageChanges[pageKey] = state
                }
            }

            // ページごとの画像の向き(2026-11-23)。マージ時は、手元に記録のあるページを上書きしない(ページ単位の設定と同じ)。
            var rotationChanges: [String: Int] = [:]
            if let rotations = layout.rotations {
                let existingKeys = policy == .merge ? Set(stores.layouts.pageRotations(forBookID: bookID).keys) : []
                for (exportedKey, rotation) in rotations {
                    let pageKey = relocatedKey(exportedKey)
                    if policy == .merge, existingKeys.contains(pageKey) { continue }
                    rotationChanges[pageKey] = PageRotation.normalized(rotation)
                }
            }

            stores.layouts.applyImportedLayout(
                forBookID: bookID, book: book, anchors: BookRowAnchors(name: entry.name),
                readingDirection: readingDirection,
                forcedDisplayMode: forcedDisplayMode,
                pageOrder: pageOrder,
                pageChanges: pageChanges,
                rotationChanges: rotationChanges,
                recording: recording
            )
            // 並び(並べ替え・除外)が変わったので、手元のブックマークの番号を今の並びへ振り直す(ビューアが開いていなくても ――
            // docs/07「ページの鍵」。2026-10-04 のレビューの R2-7: 以前は振り直さず、次に本を開くまで、ブックマーク一覧の番号・
            // 一括リネームの連番・「次のブックマーク」が古い並びのページを見た)。JSON のブックマークはこの後 `applyBookmarks` が
            // 取り込んだ後の並びで数えて足す。
            if let book {
                let importedSettings = stores.layouts.bookLayoutSettings(forBookID: bookID)
                let currentOrderedKeys = EffectivePageOrder.pageKeys(
                    for: book, pageOrderOverride: importedSettings?.pageOrderOverride,
                    excludedKeys: stores.layouts.excludedPageKeys(forBookID: bookID)
                )
                stores.bookmarks.renumberBookmarks(forBookID: bookID, currentOrderedKeys: currentOrderedKeys) {
                    legacyKeysBeforeImport
                }
            }
            summary.layoutsImportedBooks += 1
        }
    }
}
