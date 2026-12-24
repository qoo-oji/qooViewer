import Foundation
import SwiftData

/// 本全体のレイアウトの設定(`BookLayoutSettings` の値の型。2026-12-14、DB 操作の共通部品化の段 3 ――
/// .claude/plans/db-commonization-plan-2026-12-14.md)。列の意味はモデルのコメントのとおり。計算した欄(読み方向・見開き・並び・
/// 切り出し位置と、行が何を持つかの判定)は、モデルからここへ移した(名前は同じ)。
///
/// 本ごとに 1 行(`rowsPerBook` = 1 行)。ページの鍵は書き出し用のカバー・コレクション表紙と、並び(`pageOrderOverride`、JSON の配列)に持つ。
///
/// 2026-12-13 から読み書きしない旧列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)と、使っていない
/// `hasEpubLayoutLock` は持たない。差分の書き込みは持たない列に触れないので、残っている値はそのまま(`ItemRecords.migrateIfNeeded` が読む
/// 移行の元)。`externalCoverBookmarkData` は以前の行からの移し替え(`LayoutStore.resolvedExternalCoverURL`)と表紙の分離の移行が読み書き
/// するので持つ。
nonisolated struct BookLayoutRow: Equatable {
    var bookID: String
    var readingDirectionOverrideRaw: String?
    var forcedDisplayModeRaw: String?
    var pageOrderOverrideJSON: String?
    var didImportSourceLayout: Bool
    var recordedPageCount: Int?
    var recordedSourceModificationDate: Date?
    var recordedSourceFileSize: Int64?
    var coverPageKey: String?
    var coverPageDisplayName: String?
    var externalCoverBookmarkData: Data?
    var externalCoverFileName: String?
    var externalCoverPath: String?
    var shelfCoverPageKey: String?
    var shelfCoverPageDisplayName: String?
    var shelfCoverImageFileName: String?
    var coverCropAnchorRaw: String?
    var contrastCorrectionEnabled: Bool
    var updatedAt: Date

    /// 新しい行(何も指定していない。更新日は今。モデルの init と同じ)。
    init(bookID: String) {
        self.bookID = bookID
        didImportSourceLayout = false
        contrastCorrectionEnabled = false
        updatedAt = Date()
    }

    var readingDirectionOverride: ReadingDirection? {
        get { readingDirectionOverrideRaw.flatMap(ReadingDirection.init(rawValue:)) }
        set { readingDirectionOverrideRaw = newValue?.rawValue }
    }

    var forcedDisplayMode: DisplayMode? {
        get { forcedDisplayModeRaw.flatMap(DisplayMode.init(rawValue:)) }
        set { forcedDisplayModeRaw = newValue?.rawValue }
    }

    /// 補正後のページキーの並び。未設定(nil)の間は自然順ソートのまま(BookLoader側の解釈)。
    var pageOrderOverride: [String]? {
        get {
            guard let pageOrderOverrideJSON, let data = pageOrderOverrideJSON.data(using: .utf8) else {
                return nil
            }
            return try? JSONDecoder().decode([String].self, from: data)
        }
        set {
            guard let newValue else {
                pageOrderOverrideJSON = nil
                return
            }
            pageOrderOverrideJSON = (try? JSONEncoder().encode(newValue))
                .flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// この行が「実質的に空」(読み方向・見開き強制・ページ順補正のいずれも設定されていない)かどうか。
    /// ページ単位の設定(PageLayoutOverride)はこの本に紐づく別モデルのため、この判定には含まれない
    /// (LayoutStore側で、本全体設定とページ単位設定の両方を見て「レイアウト情報がある本」かどうかを
    /// 判定する。4.1節の絞り込みドロップダウン参照)。
    var isBookLevelSettingEmpty: Bool {
        readingDirectionOverrideRaw == nil && forcedDisplayModeRaw == nil && pageOrderOverrideJSON == nil
    }

    /// カバーの切り出し位置の本ごとの上書き(nil = ライブラリの設定に従う)。
    /// BookLayoutSettings.coverCropAnchorRawのコメント参照。
    var coverCropAnchor: CoverCropAnchor? {
        get { CoverCropAnchor.stored(coverCropAnchorRaw) }
        set { coverCropAnchorRaw = newValue?.rawValue }
    }

    /// カバー画像が上書き設定されているかどうか(LayoutStore.coverOverrideBookIDs参照)。
    var hasCoverOverride: Bool {
        coverPageKey != nil || externalCoverPath != nil || externalCoverBookmarkData != nil
    }

    /// コレクション表紙を上書きしているか(既定=実質的な先頭ページ、ではないか)。
    var hasShelfCoverOverride: Bool {
        shelfCoverPageKey != nil || shelfCoverImageFileName != nil
    }

    /// 保存データのJSONへ**書き出されない**設定を持っているか(LayoutStore.
    /// discardPageLayoutのコメント参照)。上書きの取り込みでこの行を消してよいかの判定。
    /// JSONが書き出すのは狭義のレイアウトだけなので、これは「狭義のレイアウトのほかに何か持っているか」でもあり、
    /// 編集ウインドウ・差し替え検知・書き出し後の削除(discardPageLayout)が行を残すかどうかもこれで決まる(2026-10-04 の監査 BE-2)。
    ///
    /// **列を足したら、JSONへ書き出すかどうかを決めてここも見直すこと。** 書き出さない列を
    /// ここへ入れ忘れると、上書きの取り込みで黙って消える。
    var holdsNonExportedData: Bool {
        hasCoverOverride || hasShelfCoverOverride || coverCropAnchorRaw != nil
            || contrastCorrectionEnabled
    }

    /// 並べ替えの鍵を 1 つずつ書き換える(`rewrite` が nil を返した鍵はそのまま)。何も変わらなければ書かない。
    /// 書き換えた結果が既にある鍵と重なったら、先に出てきたほうを残す(並びに同じページが 2 回出ないように)。
    mutating func rewritePageOrder(_ rewrite: (String) -> String?) {
        guard let order = pageOrderOverride else { return }
        var changed = false
        var seen: Set<String> = []
        var rewritten: [String] = []
        rewritten.reserveCapacity(order.count)
        for key in order {
            let new = rewrite(key) ?? key
            if new != key { changed = true }
            if seen.insert(new).inserted {
                rewritten.append(new)
            } else {
                changed = true
            }
        }
        guard changed else { return }
        pageOrderOverride = rewritten
    }
}

nonisolated extension BookLayoutRow: OwnedRow {
    static var owner: ItemRecords.Owner { .layout }

    typealias Model = BookLayoutSettings

    /// 本ごとに 1 行(窓口の `insert` が保つ)。
    static var rowsPerBook: RowsPerBook<BookLayoutRow> { .one }

    /// 書き出し用のカバー・コレクション表紙・ページの並べ替えの鍵を書き換える。並べ替えは 2026-09-21 の最初の版で漏れていた
    /// (同日の監査の M1)。鍵が合わないと EffectivePageOrder が黙って正準順へ戻し、ページ単位の見開きの指定(こちらは付いてくる)が
    /// 別の並びに当たって組み合わせが崩れた。
    mutating func relocatePageKeys(_ relocate: (String) -> String?) {
        if let key = coverPageKey.flatMap(relocate) { coverPageKey = key }
        if let key = shelfCoverPageKey.flatMap(relocate) { shelfCoverPageKey = key }
        rewritePageOrder(relocate)
    }

    init(model: BookLayoutSettings) {
        bookID = model.bookID
        readingDirectionOverrideRaw = model.readingDirectionOverrideRaw
        forcedDisplayModeRaw = model.forcedDisplayModeRaw
        pageOrderOverrideJSON = model.pageOrderOverrideJSON
        didImportSourceLayout = model.didImportSourceLayout
        recordedPageCount = model.recordedPageCount
        recordedSourceModificationDate = model.recordedSourceModificationDate
        recordedSourceFileSize = model.recordedSourceFileSize
        coverPageKey = model.coverPageKey
        coverPageDisplayName = model.coverPageDisplayName
        externalCoverBookmarkData = model.externalCoverBookmarkData
        externalCoverFileName = model.externalCoverFileName
        externalCoverPath = model.externalCoverPath
        shelfCoverPageKey = model.shelfCoverPageKey
        shelfCoverPageDisplayName = model.shelfCoverPageDisplayName
        shelfCoverImageFileName = model.shelfCoverImageFileName
        coverCropAnchorRaw = model.coverCropAnchorRaw
        contrastCorrectionEnabled = model.contrastCorrectionEnabled
        updatedAt = model.updatedAt
    }

    func makeModel() -> BookLayoutSettings {
        BookLayoutSettings(bookID: bookID)
    }

    func write(to model: BookLayoutSettings, changedFrom old: BookLayoutRow?) {
        // 新しいモデル(old が nil)には全部を書く(任意の列は「old も nil」と比べると書かれないため)。
        let all = old == nil
        if old?.bookID != bookID { model.bookID = bookID }
        if all || old?.readingDirectionOverrideRaw != readingDirectionOverrideRaw {
            model.readingDirectionOverrideRaw = readingDirectionOverrideRaw
        }
        if all || old?.forcedDisplayModeRaw != forcedDisplayModeRaw { model.forcedDisplayModeRaw = forcedDisplayModeRaw }
        if all || old?.pageOrderOverrideJSON != pageOrderOverrideJSON { model.pageOrderOverrideJSON = pageOrderOverrideJSON }
        if old?.didImportSourceLayout != didImportSourceLayout { model.didImportSourceLayout = didImportSourceLayout }
        if all || old?.recordedPageCount != recordedPageCount { model.recordedPageCount = recordedPageCount }
        if all || old?.recordedSourceModificationDate != recordedSourceModificationDate {
            model.recordedSourceModificationDate = recordedSourceModificationDate
        }
        if all || old?.recordedSourceFileSize != recordedSourceFileSize { model.recordedSourceFileSize = recordedSourceFileSize }
        if all || old?.coverPageKey != coverPageKey { model.coverPageKey = coverPageKey }
        if all || old?.coverPageDisplayName != coverPageDisplayName { model.coverPageDisplayName = coverPageDisplayName }
        if all || old?.externalCoverBookmarkData != externalCoverBookmarkData {
            model.externalCoverBookmarkData = externalCoverBookmarkData
        }
        if all || old?.externalCoverFileName != externalCoverFileName { model.externalCoverFileName = externalCoverFileName }
        if all || old?.externalCoverPath != externalCoverPath { model.externalCoverPath = externalCoverPath }
        if all || old?.shelfCoverPageKey != shelfCoverPageKey { model.shelfCoverPageKey = shelfCoverPageKey }
        if all || old?.shelfCoverPageDisplayName != shelfCoverPageDisplayName {
            model.shelfCoverPageDisplayName = shelfCoverPageDisplayName
        }
        if all || old?.shelfCoverImageFileName != shelfCoverImageFileName {
            model.shelfCoverImageFileName = shelfCoverImageFileName
        }
        if all || old?.coverCropAnchorRaw != coverCropAnchorRaw { model.coverCropAnchorRaw = coverCropAnchorRaw }
        if old?.contrastCorrectionEnabled != contrastCorrectionEnabled {
            model.contrastCorrectionEnabled = contrastCorrectionEnabled
        }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
    }

    /// 書き出し用のカバーの指定を入れ替える(ページか、本に含まれないファイルの一方だけ。どちらも無ければ既定に戻る)。
    mutating func setCover(pageKey: String? = nil, pageDisplayName: String? = nil, file: URL? = nil) {
        coverPageKey = pageKey
        coverPageDisplayName = pageDisplayName
        externalCoverPath = file?.path
        externalCoverBookmarkData = nil
        externalCoverFileName = file?.lastPathComponent
        updatedAt = Date()
    }

    /// コレクション表紙の指定を入れ替える(ページか、保管庫の画像の一方だけ。どちらも無ければ既定に戻る)。
    mutating func setShelfCover(pageKey: String? = nil, pageDisplayName: String? = nil, imageFileName: String? = nil) {
        shelfCoverPageKey = pageKey
        shelfCoverPageDisplayName = pageDisplayName
        shelfCoverImageFileName = imageFileName
        updatedAt = Date()
    }

    /// 中身の差し替えを見分ける指紋を記録する。
    mutating func record(_ fingerprint: ContentFingerprint.Snapshot) {
        recordedPageCount = fingerprint.pageCount
        recordedSourceModificationDate = fingerprint.modificationDate
        recordedSourceFileSize = fingerprint.fileSize
    }
}
