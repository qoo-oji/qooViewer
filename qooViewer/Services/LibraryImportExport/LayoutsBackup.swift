import Foundation
import SwiftData

/// 保存データのレイアウト設定(書き出しと読み込み)。
extension LibraryImportExportService {
    /// レイアウト設定はpageKeyをそのまま使うため、本を読み込み直す必要が無く軽量に書き出せる。
    ///
    /// ユーザー要望(後方互換性): 識別子を持たない古いBookLayoutSettings行についても、
    /// 記録の手がかり(`ItemStatus.trackedURL`。FileSystem の上)でファイルの実在が確認できる場合は、そこから
    /// 改めて識別子を取得してJSONに含める(ついでにDB側にも補完しておく。exportBookmarksの
    /// 同種の処理と同じ理由)。返るのは在ると確かめた場所だけなので、ここで本自体を読み込み直す(BookLoader)必要は無い。
    ///
    /// 存在の確かめと識別子の取得は、まとめて `FileSystem` の上で(2026-10-11 の規約監査。以前は 1 冊ごとにメインで解いていた)。
    static func exportLayouts(stores: Stores) async -> ([ExportedBookLayoutEntry], [String]) {
        // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。
        var entries: [ExportedBookLayoutEntry] = []
        var probes: [(bookmarkData: Data?, bookID: String, volumeUUID: String?, needsIdentifier: Bool)] = []
        // 手がかりは項目ごとの記録(窓口 C)から 1 回の問い合わせで。
        let anchors = stores.layouts.records.anchorsNow(for: Array(stores.layouts.layoutBookIDs))
        for bookID in stores.layouts.layoutBookIDs {
            let settings = stores.layouts.bookLayoutSettings(forBookID: bookID)
            let overrides = stores.layouts.pageOverrides(forBookID: bookID)
            let rotations = stores.layouts.pageRotations(forBookID: bookID)
            guard settings != nil || !overrides.isEmpty || !rotations.isEmpty else { continue }

            let fileNodeIdentifier = anchors[bookID]?.fileNodeIdentifier
            probes.append((anchors[bookID]?.bookmarkData, bookID, fileNodeIdentifier?.volumeUUID, fileNodeIdentifier == nil))

            var pages: [String: ExportedPageState] = [:]
            for override in overrides {
                pages[override.pageKey] = ExportedPageState(state: override.state.rawValue)
            }
            entries.append(
                ExportedBookLayoutEntry(
                    bookID: bookID,
                    inodeNumber: fileNodeIdentifier?.inodeNumber,
                    volumeDeviceNumber: fileNodeIdentifier?.volumeDeviceNumber,
                    volumeUUID: fileNodeIdentifier?.volumeUUID,
                    name: anchors[bookID]?.name,
                    layout: ExportedBookLayout(
                        readingDirection: settings?.readingDirectionOverride?.stableID,
                        forcedDisplayMode: settings?.forcedDisplayMode?.stableID,
                        pageOrder: settings?.pageOrderOverride,
                        pages: pages.isEmpty ? nil : pages,
                        rotations: rotations.isEmpty ? nil : rotations
                    )
                )
            )
        }

        // (見つかったか, 今の識別子)。識別子は記録に無い本だけ求める。
        let sendableProbes = probes
        let probed: [(found: Bool, identifier: FileNodeIdentifier?)] = await FileSystem.run(urgency: .soon) { access in
            let volumes = ItemStatus.Volumes.current()
            return sendableProbes.map { probe in
                guard let url = ItemStatus.judge(
                    .init(recordedPath: probe.bookID, bookmark: probe.bookmarkData, volumeUUID: probe.volumeUUID), volumes: volumes,
                    access: access).trackedURL else {
                    return (false, nil)
                }
                guard probe.needsIdentifier else { return (true, nil) }
                let scope = FileSystem.beginAccess(url)
                defer { scope.end() }
                return (true, FileNodeIdentifier.current(for: url, access: access))
            }
        }

        // ユーザー要望: ファイルが見つからなかった本のパスを、書き出しの画面の下にまとめて出すために
        // 集めておく(レイアウト設定自体は従来通り、実ファイルの有無に関わらずエクスポートする)。
        var skipped: [String] = []
        for (index, result) in probed.enumerated() {
            let bookID = probes[index].bookID
            if let identifier = result.identifier {
                entries[index].fileNodeIdentifier = identifier
                stores.layouts.records.backfill(bookID, identifier: identifier, recording: .kept)  // 行のある本の記録を補うだけ
            }
            // 「見つからなかったファイル」に並べるのは鍵がファイルを指す本だけ(StackNest から渡された本は置き場所を持たない)。
            if !result.found, PlaceKey.pointsToFile(bookID) {
                skipped.append(bookID)
            }
        }
        return (entries, skipped)
    }

    static func applyLayouts(
        _ layouts: [ExportedBookLayoutEntry], policy: ImportPolicy,
        stores: Stores,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        for entry in layouts {
            // 本を読み込めないとき(見つからない本・ファイルでない本)は、JSON の鍵のまま足す(読書状態と同じ形。2026-12-21 ―― 以前は
            // 飛ばしていた)。指紋は記録せず、ブックマークの振り直しもしない(本を開いたときに既存の経路が埋める)。
            let book = await loadBook(
                bookID: entry.bookID, fileNodeIdentifier: entry.fileNodeIdentifier,
                stores: stores,
                cachesPageList: cachesPageList, makesBookmark: true
            )
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbook.id(実際の現在のパス)を使う。
            let bookID = book?.id ?? entry.bookID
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
