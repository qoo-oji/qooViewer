import Foundation

/// 1 冊のページの寸法の表(ファイルのとおりの寸法。向きの記録は当てない)。`PageLoader` の中だけで使う値で、ファイルにもディスクにも
/// 触らない ―― 読むのも保存するのも PageLoader。
///
/// 幅・高さはページの内容が同じである限り不変なので、ここで素直に覚えておく。画像本体と違いメモリをほとんど使わない
/// (1ページあたり整数2つ)ため、素のDictionaryでよい。
nonisolated struct PageSizeTable {
    typealias Size = (width: Int, height: Int)

    private var sizes: [String: Size] = [:]
    /// まだディスク(BookPageListCache.Entry.pageSizes)へ書いていない寸法があるか。書くのは書庫の本のページだけ。
    private(set) var hasUnsaved = false
    /// 前回までに保存した寸法が入っていたか(`adoptSaved`)。
    private(set) var hadSaved = false

    subscript(pageID: String) -> Size? { sizes[pageID] }

    /// 分かった寸法を入れる。書庫のページの新しい寸法なら、ディスクへ書く印を付ける。
    /// - Parameter replacing: false なら、もう分かっているページは変えない。
    mutating func note(_ size: Size, forPageID pageID: String, isArchive: Bool, replacing: Bool = true) {
        let isNew = sizes[pageID] == nil
        guard isNew || replacing else { return }
        if isNew, isArchive { hasUnsaved = true }
        sizes[pageID] = size
    }

    /// 保存してあった寸法(鍵は `PageRef.sortKey`、値は [幅, 高さ])を、まだ分からないページに入れる。
    mutating func adoptSaved(_ saved: [String: [Int]], pages: [PageRef]) {
        for page in pages {
            guard sizes[page.id] == nil,
                  let value = saved[page.sortKey], value.count == 2, value[0] > 0, value[1] > 0
            else { continue }
            sizes[page.id] = (width: value[0], height: value[1])
            hadSaved = true
        }
    }

    /// ディスクへ書く寸法(分かっている書庫のページすべて。`adoptSaved` と同じ形)を渡し、印を下ろす。
    mutating func takeUnsaved(pages: [PageRef]) -> [String: [Int]] {
        hasUnsaved = false
        var unsaved: [String: [Int]] = [:]
        for page in pages {
            guard case .archive = page.source, let size = sizes[page.id] else { continue }
            unsaved[page.sortKey] = [size.width, size.height]
        }
        return unsaved
    }
}
