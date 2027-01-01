import Combine
import Foundation
import QooMetaKit
import QooMetaRules
import SwiftUI
import Testing

@testable import qooViewer

/// スマートライブラリ(2026-09-21)の値の計算: 条件・絞り込み・ブラウザ列・並べ替え・保存・フォルダの探し方・本の組み立て。
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct SmartLibraryTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func book(_ path: String, title: String = "", authors: [String] = [], genre: String = "", series: String = "",
                      volume: String = "", kind: SmartBookKind? = nil, added: Double? = nil, read: Double? = nil,
                      progress: Double? = nil, registered: Bool = false) -> SmartBook {
        let name = (path as NSString).lastPathComponent
        var book = SmartBook(id: path, fileName: name, kind: kind ?? SmartBookKind(fileName: name, isFolder: false),
                             metadata: BookMetadataValues(title: title, authors: authors, genre: genre, series: series,
                                                          volume: volume),
                             isRegistered: registered)
        book.dateAdded = added.map { now.addingTimeInterval(-$0 * 86_400) }
        book.lastRead = read.map { now.addingTimeInterval(-$0 * 86_400) }
        book.progress = progress
        return book
    }

    // MARK: 条件

    @Test("「すべて」は全部の条件、「いずれか」はどれか 1 つ")
    func matchAllAndAny() {
        let target = book("/b/1.zip", title: "月の庭", genre: "架空ジャンル")
        var conditions = SmartShelfConditions(match: .all, rules: [
            SmartShelfRule(field: .genre, op: .equals, text: "架空ジャンル"),
            SmartShelfRule(field: .title, op: .contains, text: "星"),
        ])
        #expect(!conditions.matches(target, now: now))
        conditions.match = .any
        #expect(conditions.matches(target, now: now))
    }

    @Test("空の「含む」は数えない(全部に当たらないように)、条件が無ければ全部")
    func emptyTextRulesAreIgnored() {
        let rule = SmartShelfRule(field: .title, op: .contains, text: "  ")
        #expect(!rule.isUsable)
        let conditions = SmartShelfConditions(match: .all, rules: [rule])
        #expect(conditions.matches(book("/b/x.zip"), now: now))
    }

    @Test("文字の比べ方は大文字小文字・全角半角を区別しない")
    func textComparisonIsFolded() {
        let target = book("/b/1.zip", authors: ["ＡＢＣ工房"])
        #expect(SmartShelfRule(field: .authors, op: .beginsWith, text: "abc").matches(target, now: now))
        #expect(SmartShelfRule(field: .authors, op: .equals, text: "abc工房").matches(target, now: now))
        #expect(!SmartShelfRule(field: .authors, op: .notContains, text: "工房").matches(target, now: now))
    }

    @Test("日付は「N 日以内」「N 日より前」、一度も読んでいない本は「より前」に入る")
    func dayRules() {
        let recent = book("/b/1.zip", added: 3, read: 1)
        let old = book("/b/2.zip", added: 100)
        let within = SmartShelfRule(field: .dateAdded, op: .within, number: 30)
        #expect(within.matches(recent, now: now))
        #expect(!within.matches(old, now: now))
        let notRecentlyRead = SmartShelfRule(field: .lastRead, op: .olderThan, number: 30)
        #expect(notRecentlyRead.matches(old, now: now))
        #expect(!notRecentlyRead.matches(recent, now: now))
    }

    @Test("読んだかどうか・種類・登録の有無")
    func choiceAndFlagRules() {
        let finished = book("/b/1.pdf", read: 1, progress: 1)
        let reading = book("/b/2.cbz", read: 1, progress: 0.3, registered: true)
        let unread = book("/b/3.rar")
        let rule = SmartShelfRule(field: .readState, op: .is, text: SmartReadState.finished.rawValue)
        #expect(rule.matches(finished, now: now))
        #expect(!rule.matches(reading, now: now))
        #expect(unread.readState == .unread)
        // 見開きの最後の画面(先のページは 90%)で閉じても、最後のページが写っていれば読み終えた。
        var lastSpread = book("/b/4.zip", read: 1, progress: 0.9)
        #expect(lastSpread.readState == .reading)
        lastSpread.isAtLastPage = true
        #expect(lastSpread.readState == .finished)
        #expect(SmartShelfRule(field: .kind, op: .is, text: SmartBookKind.rar.rawValue).matches(unread, now: now))
    }

    @Test("条件は JSON を往復する")
    func conditionsRoundTrip() throws {
        let shelf = SmartShelf(name: "架空の棚", conditions: SmartShelfConditions(match: .any, rules: [
            SmartShelfRule(field: .genre, op: .contains, text: "架空"),
            SmartShelfRule(field: .dateAdded, op: .within, number: 7),
        ]))
        let decoded = try JSONDecoder().decode(SmartShelf.self, from: JSONEncoder().encode(shelf))
        #expect(decoded == shelf)
    }

    // MARK: 絞り込み・ブラウザ列・並べ替え

    @Test("ブラウザは値ごとの冊数と「(空)」を返し、候補はほかの欄の選択で絞られる(自分の欄の選択では減らない)")
    func facetsCountFromOtherSelections() async throws {
        let suite = TestDefaultsPool.checkout()
        let defaults = suite.defaults
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: defaults)
        #expect(state.facetFields == [.genre, .authors, .series])
        state.update(books: [
            book("/b/1.zip", authors: ["著者A"], genre: "ジャンル1"),
            book("/b/2.zip", authors: ["著者B"], genre: "ジャンル1"),
            book("/b/3.zip", authors: ["著者C"], genre: "ジャンル2"),
            book("/b/4.zip", authors: ["著者C"]),
        ], shelves: [])
        state.recompute(now: now)
        #expect(state.facetValues[.genre]?.map(\.count) == [2, 1, 1])
        #expect(state.facetValues[.genre]?.last?.value == .empty)

        state.toggleFacet(.value("ジャンル1"), in: .genre)
        state.recompute(now: now)
        #expect(state.facetValues[.authors]?.map(\.value) == [.value("著者A"), .value("著者B")])
        // 自分の欄の候補は、自分の選択では減らない(2 つ目を選べる)。
        #expect(state.facetValues[.genre]?.count == 3)
        #expect(state.visibleBooks.map(\.id) == ["/b/1.zip", "/b/2.zip"])
    }

    @Test("同じ欄の中は「いずれか」、欄どうしは「すべて」")
    func facetSelectionsCombine() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.update(books: [
            book("/b/1.zip", authors: ["著者A"], genre: "ジャンル1"),
            book("/b/2.zip", authors: ["著者B"], genre: "ジャンル2"),
            book("/b/3.zip", authors: ["著者A"], genre: "ジャンル3"),
        ], shelves: [])
        state.toggleFacet(.value("ジャンル1"), in: .genre)
        state.toggleFacet(.value("ジャンル2"), in: .genre)
        state.recompute(now: now)
        #expect(state.visibleBooks.map(\.id) == ["/b/1.zip", "/b/2.zip"])
        state.toggleFacet(.value("著者A"), in: .authors)
        state.recompute(now: now)
        #expect(state.visibleBooks.map(\.id) == ["/b/1.zip"])
        // ボタンを外すと、その欄の選択も外れる。
        state.removeFacetField(.authors)
        #expect(state.facetSelection[.authors].isEmpty)
        #expect(SmartLibraryViewState(defaults: suite.defaults).facetFields == [.genre, .series])
    }

    @Test("シリーズでまとめると、2 冊以上のシリーズは最初に出てきた位置で束になり、束の中は巻の順。開くとその中の本だけ")
    func groupsBySeries() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "2"),
            book("/b/b.zip", title: "星の庭"),
            book("/b/c.zip", series: "月の庭", volume: "1"),
            book("/b/d.zip", series: "一冊だけ", volume: "1"),
        ], shelves: [])
        state.grouping = .series
        state.recompute(now: now)
        #expect(state.gridItems.map(\.id) == ["series|月の庭", "book|/b/b.zip", "book|/b/d.zip"])
        if case .group(_, _, let books) = state.gridItems.first {
            #expect(books.map(\.id) == ["/b/c.zip", "/b/a.zip"])
        } else {
            Issue.record("先頭が束になっていない")
        }
        state.openedGroup = "月の庭"
        state.recompute(now: now)
        #expect(state.gridItems.map(\.id) == ["book|/b/c.zip", "book|/b/a.zip"])
        // まとめるのをやめると、開いていたシリーズからも出る。設定は保存される。
        state.grouping = .none
        #expect(state.openedGroup == nil)
        state.grouping = .series
        #expect(SmartLibraryViewState(defaults: suite.defaults).grouping == .series)
    }

    @Test("著者でまとめると筆頭の著者で束になり、束の中はシリーズ → 巻の順")
    func groupsByAuthor() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.update(books: [
            // シリーズ名は、日本語と英語のどちらの並べ方でも「月の庭」が先になる組にする(「星」は英語の環境では「月」より前。
            // CI のテストホストは英語で動く ―― 2026-09-23 に CI でだけ落ちた)。
            book("/b/a.zip", authors: ["著者A", "著者B"], series: "雪の庭", volume: "1"),
            book("/b/b.zip", authors: ["著者B"]),
            book("/b/c.zip", authors: ["著者A"], series: "月の庭", volume: "2"),
            book("/b/d.zip", authors: ["著者A"], series: "月の庭", volume: "1"),
        ], shelves: [])
        state.grouping = .author
        state.recompute(now: now)
        // 著者B は筆頭では 1 冊だけなので束にならない(合作の本は筆頭の著者の束へ)。
        #expect(state.gridItems.map(\.id) == ["author|著者A", "book|/b/b.zip"])
        state.openedGroup = "著者A"
        state.recompute(now: now)
        #expect(state.gridItems.map(\.id) == ["book|/b/d.zip", "book|/b/c.zip", "book|/b/a.zip"])
    }

    @Test("「先頭の著者だけを使う」の間は、ブラウザ・条件・検索・並べ替えが先頭の著者だけを見る。切り替えると著者の選択は外れる")
    func firstAuthorOnly() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .authors
        let shelf = SmartShelf(name: "共著", conditions: SmartShelfConditions(rules: [
            SmartShelfRule(field: .authors, op: .equals, text: "著者B"),
        ]))
        state.update(books: [
            book("/b/1.zip", authors: ["著者A", "著者Z"]),
            book("/b/2.zip", authors: ["著者A", "著者B"]),
            book("/b/3.zip", authors: ["著者C"]),
        ], shelves: [shelf])
        state.recompute(now: now)
        // OFF(既定): 全員を見る。並べ替えは著者を全員つないだ文字で比べる。
        #expect(state.facetValues[.authors]?.map(\.value) == [.value("著者A"), .value("著者B"), .value("著者C"), .value("著者Z")])
        #expect(state.shelfCounts[shelf.id] == 1)
        #expect(state.visibleBooks.map(\.id) == ["/b/2.zip", "/b/1.zip", "/b/3.zip"])
        state.searchText = "著者Z"
        state.recompute(now: now)
        #expect(state.visibleBooks.map(\.id) == ["/b/1.zip"])
        state.searchText = ""
        state.toggleFacet(.value("著者B"), in: .authors)

        state.usesFirstAuthorOnly = true
        #expect(state.facetSelection[.authors].isEmpty)
        state.recompute(now: now)
        #expect(state.facetValues[.authors]?.map(\.value) == [.value("著者A"), .value("著者C")])
        #expect(state.facetValues[.authors]?.map(\.count) == [2, 1])
        #expect(state.shelfCounts[shelf.id] == 0)
        // 先頭の著者が同じ本は、ファイル名の順(2 人目では比べない)。
        #expect(state.visibleBooks.map(\.id) == ["/b/1.zip", "/b/2.zip", "/b/3.zip"])
        // 2 人目の著者では検索に当たらない。
        state.searchText = "著者Z"
        state.recompute(now: now)
        #expect(state.visibleBooks.isEmpty)

        // 後から届いた一覧にも当たり、OFF へ戻せば全員を見る。
        state.searchText = ""
        state.update(books: [book("/b/4.zip", authors: ["著者D", "著者E"])], shelves: [])
        #expect(state.facetValues[.authors]?.map(\.value) == [.value("著者D")])
        state.usesFirstAuthorOnly = false
        state.recompute(now: now)
        #expect(state.facetValues[.authors]?.map(\.value) == [.value("著者D"), .value("著者E")])
    }

    @Test("表紙の形: 「実際の画像に合わせる」は切らずに 2:3 の枠、ほかはライブラリのカバーの形と同じ比で切る")
    func coverShapes() {
        #expect(SmartLibraryCoverShape.matchImage.cropAspect == nil)
        #expect(SmartLibraryCoverShape.matchImage.heightRatio == 1.5)
        #expect(SmartLibraryCoverShape.portrait.cropAspect == CoverAspectRatio.portrait.value)
        #expect(SmartLibraryCoverShape.portrait.heightRatio == 1.5)
        #expect(SmartLibraryCoverShape.square.heightRatio == 1)
        #expect(abs(SmartLibraryCoverShape.landscape.heightRatio - 2.0 / 3.0) < 0.0001)
        // 保存した値の綴り(変えると利用者の設定が既定へ戻る)。
        #expect(SmartLibraryCoverShape.allCases.map(\.rawValue) == ["matchImage", "portrait", "square", "landscape"])
    }

    @Test("形の合わせ方: 「実際の画像に合わせる」はこれまでどおり下に揃え、値の綴りは変えない")
    func coverFit() {
        #expect(SmartLibraryCoverShape.landscape.uncroppedAlignment == .center)
        #expect(SmartLibraryCoverShape.matchImage.uncroppedAlignment == .bottom)
        // 保存した値の綴り(ライブラリの DB・保存データの JSON・環境設定で共通)。
        #expect(CoverFit.allCases.map(\.rawValue) == ["crop", "pad", "byOrientation"])
    }

    @Test("向きで切り替える: 枠と同じ向きの表紙は切り、違う向き・正方形の表紙は余白。比が分からなければ切る")
    func coverFitByOrientation() {
        let portrait = CoverAspectRatio.portrait.value
        let landscape = CoverAspectRatio.landscape.value
        #expect(CoverFit.byOrientation.resolved(imageAspect: 0.7, frameAspect: portrait) == .crop)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 1.5, frameAspect: portrait) == .pad)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 1.5, frameAspect: landscape) == .crop)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 0.7, frameAspect: landscape) == .pad)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 1, frameAspect: portrait) == .pad)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 1, frameAspect: landscape) == .pad)
        #expect(CoverFit.byOrientation.resolved(imageAspect: 0, frameAspect: portrait) == .crop)
        // 正方形の枠では選べない。値が残っていても切る。
        #expect(!CoverFit.allowsByOrientation(frameAspect: 1))
        #expect(CoverFit.byOrientation.resolved(imageAspect: 1.5, frameAspect: 1) == .crop)
        #expect(CoverFit.byOrientation.available(frameAspect: 1) == .crop)
        #expect(CoverFit.byOrientation.available(frameAspect: portrait) == .byOrientation)
        #expect(CoverFit.pad.available(frameAspect: 1) == .pad)
        // 切る・余白は表紙の比に関わらずそのまま。
        #expect(CoverFit.pad.resolved(imageAspect: 0.7, frameAspect: portrait) == .pad)
        #expect(CoverFit.crop.resolved(imageAspect: 1.5, frameAspect: portrait) == .crop)
    }

    @Test("スマートライブラリの形を正方形にすると、「向きで切り替える」は「切り取って埋める」へ戻る")
    func squareShapeResetsByOrientation() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let preferences = AppPreferences(defaults: suite.defaults)
        preferences.smartLibraryCoverShape = .portrait
        preferences.smartLibraryCoverFit = .byOrientation
        preferences.smartLibraryCoverShape = .landscape
        #expect(preferences.smartLibraryCoverFit == .byOrientation)
        preferences.smartLibraryCoverShape = .square
        #expect(preferences.smartLibraryCoverFit == .crop)
        // 余白を付けるは正方形でも選べるので残る。
        preferences.smartLibraryCoverFit = .pad
        preferences.smartLibraryCoverShape = .portrait
        preferences.smartLibraryCoverShape = .square
        #expect(preferences.smartLibraryCoverFit == .pad)
    }

    @Test("「シリーズでまとめる」の ON/OFF だった頃の保存値は、シリーズで束ねる設定として読む")
    func legacyGroupingIsRead() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        suite.defaults.set(true, forKey: "qooViewer.smartLibrary.groupsBySeries")
        #expect(SmartLibraryViewState(defaults: suite.defaults).grouping == .series)
    }

    @Test("シリーズで並べると シリーズ名 → 巻 の順")
    func sortBySeriesThenVolume() {
        let books = [
            book("/b/c.zip", series: "月の庭", volume: "10"),
            book("/b/a.zip", series: "月の庭", volume: "2"),
            // 日本語と英語のどちらの並べ方でも「月の庭」の後になる題(groupsByAuthor と同じ理由で「星」は使わない)。
            book("/b/b.zip", title: "雪の庭"),
        ]
        let sorted = SmartSort.sorted(books, by: .series, ascending: true)
        #expect(sorted.map(\.id) == ["/b/a.zip", "/b/c.zip", "/b/b.zip"])
    }

    @Test("前後に空白のある巻も数として並ぶ(絞り込みと同じ読み方)")
    func paddedVolumesSortAsNumbers() {
        let books = [
            book("/b/c.zip", series: "月の庭", volume: "10"),
            book("/b/a.zip", series: "月の庭", volume: " 2 "),
        ]
        #expect(SmartSort.sorted(books, by: .series, ascending: true).map(\.id) == ["/b/a.zip", "/b/c.zip"])
    }

    @Test("ピンチは今の大きさに積み上げ、範囲の端で止まる")
    func pinchAccumulatesWithinTheRange() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let range = SmartLibraryViewState.coverSizeRange
        state.coverSize = 100
        magnify(state, \.coverSize, in: range, by: 0.1)
        magnify(state, \.coverSize, in: range, by: 0.1)
        #expect(abs(state.coverSize - 121) < 0.001)
        magnify(state, \.coverSize, in: range, by: 10)
        #expect(state.coverSize == range.upperBound)
    }

    @Test("日付の無い本は、向きに関わらず後ろ")
    func booksWithoutDatesGoLast() {
        let books = [book("/b/none.zip"), book("/b/old.zip", read: 10), book("/b/new.zip", read: 1)]
        #expect(SmartSort.sorted(books, by: .lastRead, ascending: false).map(\.id) == ["/b/new.zip", "/b/old.zip", "/b/none.zip"])
        #expect(SmartSort.sorted(books, by: .lastRead, ascending: true).map(\.id) == ["/b/old.zip", "/b/new.zip", "/b/none.zip"])
    }

    /// 決まった種から作る架空の本の一覧(並べ替え・絞り込みの控えが、控えない計算と同じ答えを返すかを確かめる)。
    private func generatedBooks(count: Int, seed: UInt64) -> [SmartBook] {
        var state = seed
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        let titles = ["", "月の庭", "雪の庭", "風の町", "Alpha", "alpha", "Beta 2", "Beta 10"]
        let series = ["", "月の庭", "風の町", "Alpha"]
        let authors = [[], ["著者A"], ["著者B"], ["著者A", "著者C"], ["著者C"]]
        let genres = ["", "ジャンル1", "ジャンル2"]
        return (0..<count).map { index in
            book(
                "/b/\(["c", "a", "b"][next(3)])\(next(40)).zip-\(index).zip", title: titles[next(titles.count)],
                authors: authors[next(authors.count)], genre: genres[next(genres.count)], series: series[next(series.count)],
                volume: next(3) == 0 ? "" : "\(next(12))", added: next(4) == 0 ? nil : Double(next(60)),
                read: next(3) == 0 ? nil : Double(next(60))
            )
        }
    }

    /// 以前の形(本どうしを直接比べる)。`sortedIndices` と答えが同じことをテストが確かめる。
    private func sortedComparingBooks(_ books: [SmartBook], by key: SmartSortKey, ascending: Bool) -> [SmartBook] {
        func text(_ a: String, _ b: String) -> ComparisonResult { a.localizedStandardCompare(b) }
        func date(_ a: Date?, _ b: Date?) -> ComparisonResult {
            switch (a, b) {
            case let (a?, b?): return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            case (nil, nil): return .orderedSame
            // 日付の無い本は、向きに関わらず後ろ(下の反転の前に向きを見て入れ替える)。
            case (nil, _): return ascending ? .orderedDescending : .orderedAscending
            case (_, nil): return ascending ? .orderedAscending : .orderedDescending
            }
        }
        func volume(_ book: SmartBook) -> Double {
            let value = book.metadata.volumeSort ?? Double(book.metadata.volume) ?? .greatestFiniteMagnitude
            return value.isNaN ? .greatestFiniteMagnitude : value
        }
        return books.sorted { a, b in
            var result: ComparisonResult
            switch key {
            case .title: result = text(a.displayTitle, b.displayTitle)
            case .fileName: result = text(a.fileName, b.fileName)
            case .authors: result = text(a.metadata.authors.joined(separator: "、"), b.metadata.authors.joined(separator: "、"))
            case .series:
                let sa = a.metadata.series.isEmpty ? a.displayTitle : a.metadata.series
                let sb = b.metadata.series.isEmpty ? b.displayTitle : b.metadata.series
                result = text(sa, sb)
                if result == .orderedSame {
                    let va = volume(a), vb = volume(b)
                    result = va == vb ? .orderedSame : (va < vb ? .orderedAscending : .orderedDescending)
                }
            case .dateAdded: result = date(a.dateAdded, b.dateAdded)
            case .lastRead: result = date(a.lastRead, b.lastRead)
            case .dateModified: result = date(a.modificationDate, b.modificationDate)
            }
            if result == .orderedSame { return text(a.fileName, b.fileName) == .orderedAscending }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    @Test("位置で並べる版(sortedIndices)は、本どうしを比べる以前の版と同じ並びを返す(2026-10-05 の効率の監査)")
    func sortedIndicesMatchComparingBooks() {
        let books = generatedBooks(count: 300, seed: 7)
        for key in SmartSortKey.allCases {
            for ascending in [true, false] {
                #expect(SmartSort.sorted(books, by: key, ascending: ascending).map(\.id)
                        == sortedComparingBooks(books, by: key, ascending: ascending).map(\.id))
            }
        }
    }

    @Test("控えを使う作り直しは、棚・絞り込み・ブラウザ・検索・並べ方をどう変えても、控えずに計算した並びと冊数を返す(2026-10-05 の効率の監査)")
    func recomputeWithMemosMatchesDirectComputation() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let books = generatedBooks(count: 400, seed: 11)
        let shelves = [
            SmartShelf(name: "棚1", conditions: SmartShelfConditions(rules: [SmartShelfRule(field: .title, op: .contains, text: "庭")])),
            SmartShelf(name: "棚2", conditions: SmartShelfConditions(match: .any, rules: [
                SmartShelfRule(field: .lastRead, op: .within, number: 20), SmartShelfRule(field: .genre, op: .equals, text: "ジャンル2"),
            ])),
        ]
        state.update(books: books, shelves: shelves)
        func expectMatchesDirect(_ label: String) {
            state.recompute(now: now)
            var current = state.selectedShelf.map { shelf in books.filter { shelf.conditions.matches($0, now: now) } } ?? books
            #expect(state.shelfBookCount == current.count, "\(label)")
            if state.quickFilter.isActive { current = current.filter { state.quickFilter.matches($0, now: now) } }
            for field in state.facetFields {
                let counted = SmartFacets.counts(current.filter { state.facetSelection.matches($0, except: field) }, field: field)
                #expect(state.facetValues[field]?.map(\.value) == counted.map(\.value), "\(label)")
                #expect(state.facetValues[field]?.map(\.count) == counted.map(\.count), "\(label)")
            }
            current = current.filter { state.facetSelection.matches($0) }
            if let query = LibrarySearchQuery(state.searchText) {
                current = current.filter { book in
                    query.matches(normalized: LibrarySearchQuery.normalized(
                        ([book.fileName, book.metadata.title] + book.metadata.authors
                            + [book.metadata.series, book.metadata.genre, book.metadata.source, book.metadata.event,
                               book.metadata.info])
                            .filter { !$0.isEmpty }.joined(separator: "\n")))
                }
            }
            let expected = sortedComparingBooks(current, by: state.sortKey, ascending: state.sortAscending)
            #expect(state.visibleBooks.map(\.id) == expected.map(\.id), "\(label)")
            #expect(state.shelfCounts[nil] == books.count, "\(label)")
            for shelf in shelves {
                #expect(state.shelfCounts[shelf.id] == books.filter { shelf.conditions.matches($0, now: now) }.count, "\(label)")
            }
        }
        expectMatchesDirect("初め")
        state.selectedShelfID = shelves[0].id
        expectMatchesDirect("棚1")
        state.searchText = "庭"
        expectMatchesDirect("検索")
        state.searchText = "月の"
        expectMatchesDirect("検索の打ち直し")
        state.selectedShelfID = shelves[1].id
        expectMatchesDirect("棚2")
        state.toggleFacet(.value("著者A"), in: .authors)
        expectMatchesDirect("ブラウザ")
        state.searchText = ""
        state.sortKey = .series
        expectMatchesDirect("シリーズで並べる")
        state.sortAscending = false
        expectMatchesDirect("逆向き")
        state.quickFilter.readWithinDays = 30
        expectMatchesDirect("絞り込み")
        state.selectedShelfID = nil
        state.sortKey = .lastRead
        expectMatchesDirect("すべての本")
        // 同じ本の一覧が届いても(ホームへ戻った)、答えは同じ。
        state.update(books: books, shelves: shelves)
        expectMatchesDirect("同じ一覧")
        // 本が変われば控えは作り直す。
        let changed = Array(books.dropFirst(50))
        state.update(books: changed, shelves: shelves)
        state.recompute(now: now)
        #expect(state.shelfCounts[nil] == changed.count)
        #expect(Set(state.visibleBooks.map(\.id)).isSubset(of: Set(changed.map(\.id))))
    }

    // MARK: 選択(2026-09-22)

    @Test("クリックは 1 つ、⌘ で足す/外す、⇧ で起点からの範囲(前の範囲は置き換える)")
    func gridSelectionClicks() {
        let order = ["a", "b", "c", "d", "e"]
        var selection = SmartGridSelection()
        selection.click("b", .plain, order: order)
        #expect(selection.ids == ["b"])
        selection.click("d", .extend, order: order)
        #expect(selection.ids == ["b", "c", "d"])
        selection.click("a", .extend, order: order)
        #expect(selection.ids == ["a", "b"])
        selection.click("e", .toggle, order: order)
        #expect(selection.ids == ["a", "b", "e"])
        selection.click("e", .toggle, order: order)
        #expect(selection.ids == ["a", "b"])
        // 起点を外した後の ⇧ はふつうのクリック。
        selection.click("c", .plain, order: order)
        selection.click("c", .toggle, order: order)
        selection.click("d", .extend, order: order)
        #expect(selection.ids == ["d"])
    }

    @Test("矢印キーは未選択なら先頭、⇧ で起点からの範囲。Home / End / PageUp / PageDown")
    func gridSelectionKeys() {
        let order = (0..<10).map { "i\($0)" }
        var selection = SmartGridSelection()
        #expect(selection.move(.down, extending: false, order: order, columns: 3) == "i0")
        #expect(selection.move(.down, extending: false, order: order, columns: 3) == "i3")
        #expect(selection.move(.right, extending: true, order: order, columns: 3) == "i4")
        #expect(selection.move(.down, extending: true, order: order, columns: 3) == "i7")
        #expect(selection.ids == Set(["i3", "i4", "i5", "i6", "i7"]))
        // ⇧ を離して動くと、動いた先だけ。
        #expect(selection.move(.left, extending: false, order: order, columns: 3) == "i6")
        #expect(selection.ids == ["i6"])
        #expect(selection.jump(.pageDown(6), extending: false, order: order) == "i9")
        #expect(selection.jump(.pageUp(6), extending: true, order: order) == "i3")
        #expect(selection.ids == Set(["i3", "i4", "i5", "i6", "i7", "i8", "i9"]))
        #expect(selection.jump(.first, extending: false, order: order) == "i0")
        #expect(selection.jump(.last, extending: false, order: order) == "i9")
        var empty = SmartGridSelection()
        #expect(empty.move(.up, extending: false, order: [], columns: 3) == nil)
        var all = SmartGridSelection()
        all.selectAll(order: order)
        #expect(all.ids.count == 10)
        #expect(all.move(.right, extending: false, order: order, columns: 3) == "i1")
    }

    @Test("並びから消えた枠を選択から外す(束へ隠れた本はその束の選択に置き換える)。束から出るとその束を選ぶ。右クリックの相手は選択に入っているときだけ全部")
    func gridSelectionFollowsTheGrid() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/b.zip", title: "星の庭"),
            book("/b/c.zip", series: "月の庭", volume: "2"),
        ], shelves: [])
        state.click("book|/b/a.zip", .plain)
        state.click("book|/b/b.zip", .toggle)
        #expect(state.selectedItems.map(\.id) == ["book|/b/a.zip", "book|/b/b.zip"])
        let unselected = state.gridItems[2]
        #expect(state.contextTargets(for: unselected).map(\.id) == [unselected.id])
        #expect(state.contextTargets(for: state.gridItems[0]).count == 2)
        // メニューを組むときの「1 つだけか」は、押したときの相手の数と同じ答え。
        for item in state.gridItems {
            #expect(state.selection.isSingleContextTarget(clicked: item, among: state.gridItems) == (state.contextTargets(for: item).count == 1))
        }
        // 選んだ 2 つのうち、並びに出ているのが 1 つ・0 のとき。
        let item = state.gridItems[0]
        #expect(state.selection.isSingleContextTarget(clicked: item, among: [item]))
        #expect(!state.selection.isSingleContextTarget(clicked: item, among: []))

        state.grouping = .series
        state.recompute(now: now)
        // 束へ隠れた本の選択は、その束の選択に置き換わる(2026-10-04、監査 SL-2。以前は見えない本の選択のまま残り、
        // インスペクタとメニューバーがその本に効いた)。
        #expect(Set(state.selectedItems.map(\.id)) == ["series|月の庭", "book|/b/b.zip"])
        #expect(state.selectedBookPaths.isEmpty)
        // 束の中へ入ると、並びに無い束と b は外れる。
        state.openedGroup = "月の庭"
        state.recompute(now: now)
        #expect(state.selectedItems.isEmpty)
        state.selection.clear()
        state.openedGroup = nil
        state.recompute(now: now)
        #expect(state.selectedItems.map(\.id) == ["series|月の庭"])
        #expect(state.revealRequest?.id == "series|月の庭")
    }

    @Test("グリッドで束から出ると、束へ入る前のグリッドの位置を添えて、出てきた束を見せるよう頼む(2026-11-29)")
    func exitingAGroupRestoresTheGridPosition() {
        // 実機で測った: 束の中の位置のまま最小限に動かし、出てきた束がグリッドの一番下に来ていた。
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.viewMode = .grid
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/b.zip", title: "星の庭"),
            book("/b/c.zip", series: "月の庭", volume: "2"),
        ], shelves: [])
        state.grouping = .series
        state.recompute(now: now)
        // グリッドはスクロールのたびに、いまの場面の鍵へ位置を控える(HomeShelfGrid)。
        state.scrollMemory.save(CGPoint(x: 0, y: 480), for: state.scrollKey(for: .grid))
        state.openedGroup = "月の庭"
        state.recompute(now: now)
        state.scrollMemory.save(CGPoint(x: 0, y: 40), for: state.scrollKey(for: .grid))
        state.openedGroup = nil
        state.recompute(now: now)
        #expect(state.revealRequest?.id == "series|月の庭")
        #expect(state.revealRequest?.restoringY == 480)

        // 控えが無ければ位置は添えない(見えていなければ中央へ寄せるだけ)。控えは出たときに使い切っている。
        state.openedGroup = "月の庭"
        state.recompute(now: now)
        state.openedGroup = nil
        state.recompute(now: now)
        #expect(state.revealRequest?.restoringY == nil)
    }

    @Test("検索・絞り込み・並べ替え・棚・束ね方を変えたら、0 件を挟んでも一覧は先頭から(控えの位置を捨てる。2026-12-28)", arguments: SmartLibraryViewMode.allCases)
    func narrowingForgetsTheSavedPosition(mode: SmartLibraryViewMode) {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let shelf = SmartShelf(name: "空の棚", conditions: SmartShelfConditions(rules: [SmartShelfRule(field: .title, op: .contains, text: "無い")]))
        state.update(books: [book("/b/a.zip", title: "月の庭")], shelves: [shelf])
        let changes: [(SmartLibraryViewState) -> Void] = [
            { $0.searchText = "無い名前" }, { $0.searchText = "" }, { $0.sortAscending.toggle() }, { $0.quickFilter.addedWithinDays = 7 },
            { $0.selectedShelfID = shelf.id }, { $0.selectedShelfID = nil }, { $0.grouping = .series },
        ]
        for change in changes {
            state.scrollMemory.save(CGPoint(x: 0, y: 2_000), for: state.scrollKey(for: mode))
            change(state)
            state.recompute(now: now)
            #expect(state.scrollMemory.peek(for: state.scrollKey(for: mode)) == nil)
        }
    }

    @Test("束の中から棚を替えたら、束から出た扱いにしない(新しい棚は先頭から。控えの位置は使わず捨て、出てきた束も選ばない。2026-11-29 のレビュー)")
    func switchingShelvesInsideAGroupIsNotAGroupExit() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.viewMode = .grid
        let shelves = [
            SmartShelf(name: "棚1", conditions: SmartShelfConditions(rules: [SmartShelfRule(field: .title, op: .contains, text: "庭")])),
            SmartShelf(name: "棚2", conditions: SmartShelfConditions(rules: [SmartShelfRule(field: .title, op: .contains, text: "庭")])),
        ]
        state.update(books: [
            book("/b/a.zip", title: "月の庭 1", series: "月の庭", volume: "1"),
            book("/b/c.zip", title: "月の庭 2", series: "月の庭", volume: "2"),
        ], shelves: shelves)
        state.grouping = .series
        state.selectedShelfID = shelves[1].id
        state.recompute(now: now)
        // 棚2 のグリッドを見ていた位置(控え)。
        state.scrollMemory.save(CGPoint(x: 0, y: 1200), for: state.scrollKey(for: .grid))
        let shelf2Key = state.scrollKey(for: .grid)
        state.selectedShelfID = shelves[0].id
        state.recompute(now: now)
        state.openedGroup = "月の庭"
        state.recompute(now: now)
        let before = state.revealRequest
        let resetBefore = state.scrollResetSerial
        state.selectedShelfID = shelves[1].id
        state.recompute(now: now)
        #expect(state.openedGroup == nil)
        #expect(state.revealRequest == before)
        #expect(state.scrollResetSerial != resetBefore)
        #expect(state.scrollMemory.peek(for: shelf2Key) == nil)
    }

    @Test("リストで開いた束の中の本は選べたまま。グリッドへ移る・束を閉じると、その束の選択に置き換わる(2026-10-04、監査 SL-2)")
    func innerBookSelectionFollowsTheViewMode() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.viewMode = .list
        state.grouping = .series
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/b.zip", title: "星の庭"),
            book("/b/c.zip", series: "月の庭", volume: "2"),
        ], shelves: [])
        state.expandedListGroupIDs = ["series|月の庭"]
        state.setSelection(["book|/b/a.zip"], cursor: "book|/b/a.zip")
        #expect(state.selection.ids == ["book|/b/a.zip"])
        #expect(state.selectedBookPaths == ["/b/a.zip"])

        // アイコン表示へ。グリッドには束しか無いので、束が選ばれて見える(Return・右クリック・メニューが同じ相手を見る)。
        state.viewMode = .grid
        #expect(state.selection.ids == ["series|月の庭"])
        #expect(state.selectedItems.map(\.id) == ["series|月の庭"])
        #expect(state.selectedBookPaths.isEmpty)

        // リストで束を閉じたときも同じ。
        state.viewMode = .list
        state.setSelection(["book|/b/c.zip"], cursor: "book|/b/c.zip")
        state.expandedListGroupIDs = []
        #expect(state.selection.ids == ["series|月の庭"])
    }

    @Test("インスペクタで直している本は、絞り込み・開いた束から外れても欄に焦点がある間は残り、離れたら絞られる(2026-10-04、監査 SL-3)")
    func theBookBeingEditedStaysUntilTheFieldLosesFocus() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.grouping = .series
        state.update(books: [
            book("/b/a.zip", genre: "海", series: "月の庭", volume: "1"),
            book("/b/b.zip", genre: "海", series: "月の庭", volume: "2"),
        ], shelves: [])
        state.openedGroup = "月の庭"
        state.searchText = "海"
        state.recompute(now: now)
        state.setSelection(["book|/b/a.zip"], cursor: "book|/b/a.zip")

        // 欄に焦点が入り、ジャンルとシリーズを直した(集め直しで届いた新しい値では、検索にも束にも当たらない)。
        state.keepWhileEditing("/b/a.zip")
        state.update(books: [
            book("/b/a.zip", genre: "山", series: "別の庭", volume: "1"),
            book("/b/b.zip", genre: "海", series: "月の庭", volume: "2"),
        ], shelves: [])
        #expect(Set(state.gridItems.map(\.id)) == ["book|/b/a.zip", "book|/b/b.zip"])
        #expect(state.selection.ids == ["book|/b/a.zip"])

        // 別の本の欄の後始末は、この本を外さない。
        state.stopKeepingWhileEditing("/b/b.zip")
        #expect(state.bookKeptWhileEditing == "/b/a.zip")

        // 焦点が離れたら、ふつうに絞る(次のコマで組み直す)。
        state.stopKeepingWhileEditing("/b/a.zip")
        state.recompute(now: now)
        #expect(state.gridItems.map(\.id) == ["book|/b/b.zip"])
        #expect(state.selection.ids.isEmpty)
    }

    @Test("直している本が束へ隠れるなら、その本だけ束に入れずに出し、選択を束に替えない(2026-10-04 のレビューの R2-1)")
    func theBookBeingEditedIsNotHiddenInAGroup() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.grouping = .series
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/b.zip", series: "星の庭", volume: "1"),
            book("/b/c.zip", series: "星の庭", volume: "2"),
        ], shelves: [])
        #expect(state.gridItems.map(\.id) == ["book|/b/a.zip", "series|星の庭"])
        state.setSelection(["book|/b/a.zip"], cursor: "book|/b/a.zip")

        // アイコン表示の一番上で、a のシリーズを b・c と揃えた。束へは入れず、1 冊のまま選んでおく。
        state.keepWhileEditing("/b/a.zip")
        state.update(books: [
            book("/b/a.zip", series: "星の庭", volume: "3"),
            book("/b/b.zip", series: "星の庭", volume: "1"),
            book("/b/c.zip", series: "星の庭", volume: "2"),
        ], shelves: [])
        #expect(state.gridItems.map(\.id) == ["book|/b/a.zip", "series|星の庭"])
        #expect(state.selection.ids == ["book|/b/a.zip"])
        if case .group(_, _, let books)? = state.gridItems.last {
            #expect(books.map(\.id) == ["/b/b.zip", "/b/c.zip"])
        } else {
            Issue.record("束がありません")
        }

        // リストで開いた束の本を、閉じている束へ移したときも同じ。
        state.stopKeepingWhileEditing("/b/a.zip")
        state.viewMode = .list
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/d.zip", series: "月の庭", volume: "2"),
            book("/b/b.zip", series: "星の庭", volume: "1"),
            book("/b/c.zip", series: "星の庭", volume: "2"),
        ], shelves: [])
        state.expandedListGroupIDs = ["series|月の庭"]
        state.setSelection(["book|/b/a.zip"], cursor: "book|/b/a.zip")
        state.keepWhileEditing("/b/a.zip")
        // 束の中のまま直している間(束の鍵が変わらない)は、束から飛び出さない。
        state.update(books: [
            book("/b/a.zip", title: "新しい題", series: "月の庭", volume: "1"),
            book("/b/d.zip", series: "月の庭", volume: "2"),
            book("/b/b.zip", series: "星の庭", volume: "1"),
            book("/b/c.zip", series: "星の庭", volume: "2"),
        ], shelves: [])
        #expect(state.gridItems.map(\.id) == ["series|月の庭", "series|星の庭"])
        #expect(state.selection.ids == ["book|/b/a.zip"])
        state.update(books: [
            book("/b/a.zip", title: "新しい題", series: "星の庭", volume: "3"),
            book("/b/d.zip", series: "月の庭", volume: "2"),
            book("/b/b.zip", series: "星の庭", volume: "1"),
            book("/b/c.zip", series: "星の庭", volume: "2"),
        ], shelves: [])
        #expect(state.selection.ids == ["book|/b/a.zip"])
        #expect(state.selectableItemIDs.contains("book|/b/a.zip"))

        // 焦点が離れたら、ふつうに束ねる(隠れた本の選択は束の選択に替わる)。
        state.stopKeepingWhileEditing("/b/a.zip")
        state.recompute(now: now)
        #expect(state.selection.ids == ["series|星の庭"])
    }

    @Test("本と束をまとめて選ぶと、メニューバーの「1 冊だけ」にはならない(2026-10-04、監査 SL-11)")
    func aBookAndAGroupAreNotASingleBook() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.grouping = .series
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "1"),
            book("/b/b.zip", title: "星の庭"),
        ], shelves: [])
        state.click("book|/b/b.zip", .plain)
        #expect(state.selectedBookPaths == ["/b/b.zip"])
        state.click("series|月の庭", .toggle)
        #expect(state.selectedBookPaths.isEmpty)
        #expect(HomeMenuState(isShown: true, mode: .smart, smartBookPaths: state.selectedBookPaths).singleSmartBookTarget == nil)
    }

    @Test("type-select: 1 文字は今の選択の次から一巡、2 文字以上は先頭から。束は名前で当たる")
    func typeSelectFindsByDisplayName() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        state.update(books: [
            book("/b/1.zip", title: "Alpha"),
            book("/b/2.zip", title: "Beta"),
            book("/b/3.zip", title: "Alps"),
        ], shelves: [])
        // グリッド(HomeShelfGrid)と同じ呼び方。
        var typeSelect = TypeSelect()
        func type(_ characters: String, now: Date) -> String? {
            guard let index = typeSelect.match(
                characters, count: state.gridItems.count, current: state.selection.currentIndex(in: state.gridItemIDs), now: now,
                name: { state.displayName(of: state.gridItems[$0]) }
            ) else { return nil }
            state.selection.select(state.gridItemIDs[index])
            return state.gridItemIDs[index]
        }
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        #expect(type("a", now: t0) == "book|/b/1.zip")
        #expect(type("a", now: t0.addingTimeInterval(2)) == "book|/b/3.zip")
        #expect(type("a", now: t0.addingTimeInterval(4)) == "book|/b/1.zip")
        // 続けて打った 2 文字は先頭から探す。
        #expect(type("b", now: t0.addingTimeInterval(6)) == "book|/b/2.zip")
        #expect(type("ALP", now: t0.addingTimeInterval(8)) == "book|/b/1.zip")
        #expect(type("s", now: t0.addingTimeInterval(8.2)) == "book|/b/3.zip")
        #expect(type("zz", now: t0.addingTimeInterval(10)) == nil)
        #expect(state.selectedItems.map(\.id) == ["book|/b/3.zip"])
    }

    @Test("頭文字の起点は、最後に触ったものを ⌘ クリックで外していれば、並びの中で選んでいる最初のもの")
    func typeSelectStartsAtTheFirstSelection() {
        var selection = GridSelection<Int>()
        let order = [10, 20, 30, 40]
        #expect(selection.currentIndex(in: order) == nil)
        selection.select(40)
        #expect(selection.currentIndex(in: order) == 3)
        for id in [30, 20, 40] { selection.click(id, .toggle, order: order) }   // 40 を外した
        #expect(selection.ids == [20, 30])
        #expect(selection.currentIndex(in: order) == 1)
        var typeSelect = TypeSelect()
        #expect(typeSelect.match("a", names: ["a1", "a2", "a3", "a4"], current: selection.currentIndex(in: order)) == 2)
    }

    @Test("帯で選び直した後の起点は、前の位置が残っていればそこ、残っていなければ並びで最初に選ばれたもの")
    func replacingTheSelectionKeepsOrPicksTheStart() {
        let order = Array(0..<100)
        var selection = GridSelection<Int>()
        selection.select(3)
        selection.set(Set(40..<60), cursor: selection.cursor, order: order)
        #expect(selection.cursor == 40)
        selection.set(Set(20..<60), cursor: selection.cursor, order: order)
        #expect(selection.cursor == 40)
        #expect(selection.move(.right, extending: true, order: order, columns: 5) == 41)
        #expect(selection.ids == [40, 41])
        selection.set([], cursor: selection.cursor, order: order)
        #expect(selection.cursor == nil)
    }

    @Test("棚・束・束ね方を変えたら、並びも同じ回に入れ替わる(後から入れ替えると、どちらでもない一覧が見える)")
    func changingTheSceneReplacesTheListAtOnce() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let shelf = SmartShelf(name: "空", conditions: SmartShelfConditions())
        state.update(books: [
            book("/b/1.zip", series: "月の庭", volume: "1"), book("/b/2.zip", series: "月の庭", volume: "2"), book("/b/3.zip", title: "星の庭"),
        ], shelves: [shelf])
        #expect(state.gridItems.count == 3)
        state.grouping = .series
        #expect(state.gridItems.count == 2)
        state.openedGroup = "月の庭"
        #expect(state.gridItems.count == 2)
        #expect(state.revealRequest == nil)
        state.openedGroup = nil
        #expect(state.revealRequest?.id == SmartGridItem.groupID(.series, name: "月の庭"))
        // 棚を替えると、前の「この枠を見せて」は残らない(新しい棚の最初の位置に使われるため)。
        let before = state.scrollResetSerial
        state.selectedShelfID = shelf.id
        #expect(state.scrollResetSerial == before + 1)
        #expect(state.revealRequest == nil)
    }

    @Test("絞り込み・並べ替えを変えると先頭へ戻す合図が進み、本の一覧が届いただけでは進まない")
    func narrowingResetsTheScroll() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let books = [book("/b/1.zip", title: "月の庭"), book("/b/2.zip", title: "星の庭")]
        state.update(books: books, shelves: [])
        let start = state.scrollResetSerial
        state.update(books: books, shelves: [])
        #expect(state.scrollResetSerial == start)
        state.searchText = "星"
        state.recompute(now: now)
        #expect(state.scrollResetSerial == start + 1)
        state.sortAscending.toggle()
        state.recompute(now: now)
        #expect(state.scrollResetSerial == start + 2)
    }

    @Test("本を開くときの並びは見えている並びで、束はその位置に中の本を巻の順に展開する")
    func sequenceFlattensGroups() throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        state.sortKey = .fileName
        let second = book("/b/b.zip", title: "星の庭")
        state.update(books: [
            book("/b/a.zip", series: "月の庭", volume: "2"),
            second,
            book("/b/c.zip", series: "月の庭", volume: "1"),
        ], shelves: [])
        state.grouping = .series
        state.recompute(now: now)
        let sequence = try #require(state.sequence(opening: second))
        #expect(sequence.entries.map(\.path) == ["/b/c.zip", "/b/a.zip", "/b/b.zip"])
        #expect(sequence.position == 2)
        #expect(sequence.candidatePositions(forward: false) == [1, 0])
        #expect(sequence.candidatePositions(forward: true).isEmpty)
    }

    @Test("一覧の並びは開く要求に載って JSON を往復する(新しいウインドウへ渡る)")
    func sequenceTravelsWithTheRequest() throws {
        let entries: [BookSequence.Entry] = [.file(path: "/b/1.zip"), .collectionItem(id: UUID(), path: "/b/2.zip")]
        let request = BookOpenRequest(URL(fileURLWithPath: "/b/2.zip"),
                                      sequence: BookSequence(entries: entries, position: 1))
        let decoded = try JSONDecoder().decode(BookOpenRequest.self, from: JSONEncoder().encode(request))
        #expect(decoded == request)
        #expect(BookSequence(entries: entries, position: 2) == nil)
    }

    // MARK: 保存

    @Test("スマートシェルフ・対象フォルダ・ピン留めは保存され、フォルダはアプリ自身の移動に付いていく")
    func storePersistsAndRelocates() throws {
        let suite = TestDefaultsPool.checkout()
        let defaults = suite.defaults
        defer { suite.release() }
        let store = SmartLibraryStore(defaults: defaults)
        let shelf = store.add(SmartShelf(name: "架空の棚", conditions: SmartShelfConditions()))
        store.addFolder(URL(fileURLWithPath: "/架空/本棚"))
        store.togglePin(.value("架空ジャンル"), in: .genre)
        store.togglePin(.empty, in: .authors)
        store.togglePin(.empty, in: .authors)

        var change = FileSystemChange()
        change.relocations = [.init(from: URL(fileURLWithPath: "/架空"), to: URL(fileURLWithPath: "/別の架空"))]
        #expect(store.relocate(using: change))

        let reopened = SmartLibraryStore(defaults: defaults)
        #expect(reopened.shelves.map(\.id) == [shelf.id])
        #expect(reopened.folders.map(\.path) == ["/別の架空/本棚"])
        #expect(reopened.pins == [.genre: [.value("架空ジャンル")]])
    }

    // MARK: フォルダを探す

    @Test("フォルダの中の書庫・PDF と画像フォルダを本として数え、画像フォルダの中のフォルダは数えない")
    func scannerFindsBooks() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartScan.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("棚/画像の本/章1"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("棚/本1.cbz"))
        try Data().write(to: root.appendingPathComponent("棚/本2.pdf"))
        try Data().write(to: root.appendingPathComponent("棚/メモ.txt"))
        try Data().write(to: root.appendingPathComponent("棚/画像の本/001.jpg"))
        try Data().write(to: root.appendingPathComponent("棚/画像の本/章1/002.jpg"))

        let result = await SmartLibraryScanner.scan(roots: [root.path], protectedPrefixes: [])
        let names = Set(result.books.map { ($0.path as NSString).lastPathComponent })
        #expect(names == ["本1.cbz", "本2.pdf", "画像の本"])
        #expect(result.books.first { $0.path.hasSuffix("画像の本") }?.isFolder == true)
        // 表紙の鍵は、ファイルブラウザが項目から作る鍵と同じ(保存した一覧から引いても同じキャッシュに当たる)。
        let mountTable = FileSystem.volumes()
        for book in result.books {
            let url = URL(fileURLWithPath: book.path, isDirectory: book.isFolder)
            #expect(book.thumbnailKey == FileBrowserThumbnailKey.of(url, mountTable: mountTable))
            #expect(book.thumbnailKey != nil)
        }
    }

    @Test("章ごとに画像フォルダを分けた本は 1 冊、本のフォルダの中の書庫は別の本にしない(ほかの所と同じ決まり。2026-09-22 の監査)")
    func scannerFollowsTheAppWideBookRules() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartScanRules.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for folder in ["棚/章の本/章1", "棚/章の本/章2", "棚/混ざった本"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("棚/章の本/章1/001.jpg"))
        try Data().write(to: root.appendingPathComponent("棚/章の本/章2/001.jpg"))
        try Data().write(to: root.appendingPathComponent("棚/混ざった本/000.jpg"))
        try Data().write(to: root.appendingPathComponent("棚/混ざった本/01.cbz"))
        try Data().write(to: root.appendingPathComponent("棚/単独.cbz"))

        let result = await SmartLibraryScanner.scan(roots: [root.path], protectedPrefixes: [])
        let names = Set(result.books.map { ($0.path as NSString).lastPathComponent })
        #expect(names == ["章の本", "混ざった本", "単独.cbz"])
    }

    /// macOS 27 の列挙は、起点の途中のシンボリックリンクを解決したパスを返す(`/var` → `/private/var` も同じ)。以前は起点と
    /// 比べ損ねて、章ごとのフォルダの本が章ごとの別の本になった(2026-09-23、サンドボックスの無い CI でだけ落ちて分かった)。
    @Test("起点の途中にシンボリックリンクがあっても、本の数え方は変わらず、パスは起点の綴りのまま")
    func scannerKeepsTheRootSpellingThroughSymlinks() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartScanLink.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let fm = FileManager.default
        for folder in ["real/棚/章の本/章1", "real/棚/章の本/章2"] {
            try fm.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data().write(to: base.appendingPathComponent("real/棚/章の本/章1/001.jpg"))
        try Data().write(to: base.appendingPathComponent("real/棚/章の本/章2/001.jpg"))
        try Data().write(to: base.appendingPathComponent("real/棚/単独.cbz"))
        try fm.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: base.appendingPathComponent("real"))
        let root = base.appendingPathComponent("link/棚").path

        let result = await SmartLibraryScanner.scan(roots: [root], protectedPrefixes: [])
        #expect(Set(result.books.map(\.path)) == [root + "/章の本", root + "/単独.cbz"])
    }

    // MARK: 本の組み立て

    @Test("行のある本は DB の値(メタデータ生成が書いたもの)、行の無い本はメタデータ生成の読みで並び、読書位置と追加日を持つ")
    func assembleUsesMetadataAndReading() {
        var snapshot = SmartLibraryCatalog.Snapshot()
        snapshot.records = [
            "/棚/手で直した本.zip": BookMetadataRecord(
                values: BookMetadataValues(title: "手で直した題", genre: "登録したジャンル"), isLocked: true),
            // ロックしていない行も DB の値(スマートライブラリは読むだけ。値を作って書くのはメタデータ生成。2026-09-22)。
            "/棚/[架空工房] 月の庭 2.zip": BookMetadataRecord(values: BookMetadataValues(title: "DB の題"), isLocked: false),
        ]
        snapshot.readings = ["/棚/[架空工房] 月の庭 1.zip": .init(updatedAt: now, progress: 0.5)]
        var scan = SmartLibraryScanner.Result()
        scan.books = [
            .init(path: "/棚/[架空工房] 月の庭 1.zip", isFolder: false, creationDate: nil, modificationDate: nil, fileSize: 1,
                  addedDate: now),
            .init(path: "/棚/[架空工房] 月の庭 2.zip", isFolder: false, creationDate: now, modificationDate: nil, fileSize: 1),
            .init(path: "/棚/手で直した本.zip", isFolder: false, creationDate: nil, modificationDate: nil, fileSize: 1),
        ]

        let books = SmartLibraryCatalog.assemble(snapshot: snapshot, scan: scan, rules: .builtin)
        #expect(books.count == 3)
        let first = books.first { $0.id == "/棚/[架空工房] 月の庭 1.zip" }
        #expect(first?.metadata.series == "月の庭")
        #expect(first?.readState == .reading)
        #expect(first?.dateAdded == now)
        // 追加日が取れないボリュームでは作成日。
        #expect(books.first { $0.id == "/棚/[架空工房] 月の庭 2.zip" }?.dateAdded == now)
        #expect(books.first { $0.id == "/棚/[架空工房] 月の庭 2.zip" }?.metadata.title == "DB の題")
        #expect(books.first { $0.id == "/棚/[架空工房] 月の庭 2.zip" }?.isRegistered == false)
        let registered = books.first { $0.id == "/棚/手で直した本.zip" }
        #expect(registered?.isRegistered == true)
        #expect(registered?.metadata.genre == "登録したジャンル")
    }

    // MARK: 速さ(前回の一覧・変わった本だけ読む)

    @Test("選んでいたルールセットを自動に戻した本は、前の入力を使い回さずに自動の選択を選び直す(2026-09-22 の監査)")
    func resettingARuleSetToAutomaticRechoosesIt() {
        let rules = CompiledRules.builtin
        let id = "/棚/[架空工房] 月の庭 1.zip"
        let automatic = MetadataGenerator.inputs(for: [id], records: [:], reusing: [:], rules: rules)
        let chosen = MetadataGenerator.inputs(
            for: [id], records: [id: BookMetadataRecord(values: BookMetadataValues(), isLocked: false, ruleSet: "選んだ規則")],
            reusing: automatic.byID, rules: rules)
        #expect(chosen.byID[id]?.preset == "選んだ規則")
        let reset = MetadataGenerator.inputs(for: [id], records: [:], reusing: chosen.byID,
                                               previouslyOverridden: [id], rules: rules)
        #expect(reset.byID[id]?.preset == automatic.byID[id]?.preset)
    }

    @Test("qooMeta へ渡す本の差: 足した・登録を変えた本は upsert、無くなった本は remove、同じ本は渡さない")
    func changesOnlyCarryWhatChanged() {
        let rules = CompiledRules.builtin
        let before = MetadataGenerator.inputs(for: ["/棚/a.zip", "/棚/b.zip", "/棚/c.zip"], records: [:],
                                                reusing: [:], rules: rules)
        let after = MetadataGenerator.inputs(
            for: ["/棚/a.zip", "/棚/b.zip", "/棚/d.zip"],
            records: ["/棚/b.zip": BookMetadataRecord(values: BookMetadataValues(title: "登録した題"), isLocked: true)],
            reusing: before.byID, rules: rules)
        let changes = MetadataGenerator.changes(from: before.byID, to: after)
        let upserted = changes.compactMap { if case .upsert(let input) = $0 { input.id } else { nil } }
        let removed = changes.compactMap { if case .remove(let id) = $0 { id } else { nil } }
        #expect(upserted == ["/棚/b.zip", "/棚/d.zip"])
        #expect(removed == ["/棚/c.zip"])
        #expect(MetadataGenerator.changes(from: after.byID, to: after).isEmpty)
    }

    @Test("索引に変わった本だけ渡した結果は、全冊を読み直した結果と同じ")
    func incrementalProposalsMatchAFullRead() async throws {
        let rules = CompiledRules.builtin
        let first = MetadataGenerator.inputs(
            for: ["/棚/[架空工房] 月の庭 1.zip", "/棚/[架空工房] 月の庭 2.zip", "/棚/星の本.zip"],
            records: [:], reusing: [:], rules: rules)
        let index = ProposalIndex(rules: rules, dictionaries: MetadataRulesStore.dictionaries)
        try await index.load(first.ordered)
        var proposals = Dictionary(await index.snapshot().proposals.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        let second = MetadataGenerator.inputs(
            for: ["/棚/[架空工房] 月の庭 1.zip", "/棚/[架空工房] 月の庭 2.zip", "/棚/[架空工房] 月の庭 3.zip"],
            records: [:], reusing: first.byID, rules: rules)
        let delta = try await index.apply(MetadataGenerator.changes(from: first.byID, to: second))
        for proposal in delta.changed { proposals[proposal.id] = proposal }
        for id in delta.removedBooks { proposals[id] = nil }
        let full = proposeSync(second.ordered, rules: rules, dictionaries: MetadataRulesStore.dictionaries)
        #expect(Set(proposals.keys) == Set(full.proposals.map(\.id)))
        for proposal in full.proposals {
            #expect(proposals[proposal.id]?.metadata == proposal.metadata)
        }
    }

    @Test("保存した前回の一覧は JSON を往復する")
    func cachedCatalogRoundTrips() throws {
        var sample = book("/棚/本.zip", title: "題", authors: ["著者"], series: "月の庭", volume: "1", read: 1, progress: 0.5)
        sample.isAtLastPage = true
        sample.thumbnailKey = FileBrowserThumbnailKey(volume: "vol", inode: 42, modified: 1_000_000_123, size: 99)
        let cached = SmartLibraryCatalog.CachedCatalog(roots: ["/棚"], books: [sample], isTruncated: false)
        let decoded = try JSONDecoder().decode(SmartLibraryCatalog.CachedCatalog.self, from: JSONEncoder().encode(cached))
        #expect(decoded.books == [sample])
        #expect(decoded.roots == ["/棚"])
    }

    // MARK: 環境設定で OFF にしたとき

    /// 条件が満たされるまで待つ(本当の集め直しは FileSystem と qooMeta を通るので、回数ではなく状態で待つ)。
    /// 上限を長めにしてあるのは、全体を流すと同じテストホストで並列に走るほかのテストに押されて、単独では 1 秒の集め直しが
    /// 12 秒ほどかかったため(止まってはいない。2026-09-22 に実測)。
    private func wait(_ timeout: Duration = .seconds(60), until condition: () -> Bool) async -> Bool {
        await eventuallyHere(timeout: timeout, condition)
    }

    @Test("OFF にすると集めた一覧・索引を手放し、入り口は何もしない。ON へ戻して画面を出せば集め直す")
    func featureSwitchStopsAndRestarts() async throws {
        let library = try InMemoryLibrary(label: "smart-switch")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartSwitch.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["[架空工房] 月の庭 1.zip", "[架空工房] 月の庭 2.zip", "星の本.pdf"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          records: library.records,
                                          volumeChanges: Empty().eraseToAnyPublisher())

        catalog.activate()
        #expect(await wait { catalog.hasLoaded })
        #expect(catalog.books.count == 3)

        catalog.setFeatureEnabled(false)
        #expect(catalog.books.isEmpty)
        #expect(!catalog.hasLoaded && !catalog.isLoading)
        // 画面が消える(deactivate)・出ようとしても(activate)、何も始まらない。
        catalog.deactivate()
        catalog.activate()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        #expect(catalog.books.isEmpty && !catalog.isLoading)

        catalog.setFeatureEnabled(true)
        catalog.activate()
        #expect(await wait { catalog.hasLoaded })
        #expect(catalog.books.count == 3)
        catalog.deactivate()
    }

    @Test("集め直しを頼んだ直後に画面が消えたら集めず、また出たら集める")
    func aRebuildAskedBeforeTheListDisappearsIsNotRun() async throws {
        let library = try InMemoryLibrary(label: "smart-leave")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: SmartLibraryStore(defaults: suite.defaults),
                                          rulesStore: library.metadataRules, records: library.records,
                                          volumeChanges: Empty().eraseToAnyPublisher())
        catalog.activate()
        catalog.deactivate()
        // 頼んだ分の番が過ぎるまで(同じ順番待ちの後ろに並ぶ)。
        await Task.after(.zero) {}.value
        #expect(!catalog.hasLoaded && !catalog.isLoading)
        catalog.activate()
        #expect(await wait { catalog.hasLoaded })
        catalog.deactivate()
    }

    @Test("対象フォルダのボリュームが繋がっていない回は、保存した一覧を空で上書きしない(2026-09-22 の監査)")
    func anUnmountedRootDoesNotOverwriteTheSavedList() async throws {
        let library = try InMemoryLibrary(label: "smart-unmounted")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let temporary = try TemporaryDirectory("smart-unmounted")
        let cacheURL = temporary.file("catalog.json")
        try Data("saved".utf8).write(to: cacheURL)
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(URL(fileURLWithPath: "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)", isDirectory: true))
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          records: library.records, catalogDocument: .testFile(cacheURL),
                                          volumeChanges: Empty().eraseToAnyPublisher())

        catalog.activate()
        #expect(await wait { catalog.hasLoaded })
        await catalog.waitForPendingSaves()
        #expect(try Data(contentsOf: cacheURL) == Data("saved".utf8))
        catalog.deactivate()
    }

    /// 3 冊の対象フォルダを 1 度集めて `catalog.json` を書かせる(次の 2 つのテスト)。
    private func writeSavedCatalog(root: URL, store: SmartLibraryStore, library: InMemoryLibrary, cacheURL: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["架空の本 甲.zip", "架空の本 乙.zip", "架空の本 丙.pdf"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let first = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                        records: library.records, catalogDocument: .testFile(cacheURL),
                                        volumeChanges: Empty().eraseToAnyPublisher())
        first.activate()
        #expect(await wait { first.hasLoaded && first.books.count == 3 })
        #expect(await wait { FileManager.default.fileExists(atPath: cacheURL.path) })
        await first.waitForPendingSaves()
        first.deactivate()
    }

    @Test("シークレットウインドウだけで出している間は、前回の一覧も本の記録も書かない。読むのは許し、通常の窓が来たら書く(2026-11-03)")
    func aPrivateWindowAloneLeavesNoRecord() async throws {
        let library = try InMemoryLibrary(label: "smart-private")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let temporary = try TemporaryDirectory("smart-private")
        let cacheURL = temporary.file("catalog.json")
        let root = temporary.url.appendingPathComponent("対象", isDirectory: true)
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        try await writeSavedCatalog(root: root, store: store, library: library, cacheURL: cacheURL)
        let saved = try Data(contentsOf: cacheURL)
        func savedBookCount() throws -> Int {
            try JSONDecoder().decode(SmartLibraryCatalog.CachedCatalog.self, from: Data(contentsOf: cacheURL)).books.count
        }

        try Data().write(to: root.appendingPathComponent("架空の本 丁.zip"))
        let corpus = MetadataCorpusStore(records: library.records)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          records: library.records, catalogDocument: .testFile(cacheURL), corpusStore: corpus,
                                          volumeChanges: Empty().eraseToAnyPublisher())
        let privateWindow = NSObject()
        let normalWindow = NSObject()

        // シークレットウインドウだけ: 探して並べるが、どちらにも書かない。
        catalog.activate(client: privateWindow, persistsMetadata: false)
        #expect(await wait { !catalog.isLoading && catalog.books.count == 4 })
        await catalog.waitForPendingSaves()
        #expect(try Data(contentsOf: cacheURL) == saved)
        #expect(corpus.smartLibraryBookIDs.isEmpty)

        // 通常の窓が来た: シークレットウインドウが出たままでも、次の変化を待たずに書く。
        catalog.activate(client: normalWindow, persistsMetadata: true)
        #expect(await wait { corpus.smartLibraryBookIDs.count == 4 })
        #expect(await wait { !catalog.isLoading })
        await catalog.waitForPendingSaves()
        #expect(try savedBookCount() == 4)

        // 通常の窓が消えてシークレットウインドウだけに戻れば、探し直しても書かない。
        catalog.deactivate(client: normalWindow)
        try Data().write(to: root.appendingPathComponent("架空の本 戊.zip"))
        catalog.reload()
        #expect(await wait { !catalog.isLoading && catalog.books.count == 5 })
        await catalog.waitForPendingSaves()
        #expect(try savedBookCount() == 4)
        #expect(corpus.smartLibraryBookIDs.count == 4)
        catalog.deactivate(client: privateWindow)
    }

    @Test("保存した前回の一覧を、集め直しが終わる前に出す(2026-09-26。集め直しの世代と比べていて、毎回捨てていた)")
    func theSavedListIsShownBeforeTheRebuild() async throws {
        let library = try InMemoryLibrary(label: "smart-restore")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let temporary = try TemporaryDirectory("smart-restore")
        let cacheURL = temporary.file("catalog.json")
        let root = temporary.url.appendingPathComponent("対象", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        try await writeSavedCatalog(root: root, store: store, library: library, cacheURL: cacheURL)

        // 集め直しが読み込みより確実に遅くなるよう、本を増やしてから開き直す。
        for index in 0..<1500 { try Data().write(to: root.appendingPathComponent("架空の本 \(index).zip")) }
        let second = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                         records: library.records, catalogDocument: .testFile(cacheURL),
                                         volumeChanges: Empty().eraseToAnyPublisher())
        let publishedCounts = Box<[Int]>([])
        let subscription = second.$books.sink { if !$0.isEmpty { publishedCounts.value.append($0.count) } }
        defer { subscription.cancel() }
        second.activate()
        #expect(await wait { second.hasLoaded && second.books.count == 1503 })
        #expect(publishedCounts.value.first == 3)
        second.deactivate()
    }

    @Test("中身が変わっていなければ、開き直しても catalog.json を書き直さない(2026-09-26)")
    func anUnchangedListIsNotRewritten() async throws {
        let library = try InMemoryLibrary(label: "smart-no-rewrite")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let temporary = try TemporaryDirectory("smart-no-rewrite")
        let cacheURL = temporary.file("catalog.json")
        let root = temporary.url.appendingPathComponent("対象", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        try await writeSavedCatalog(root: root, store: store, library: library, cacheURL: cacheURL)
        let written = try FileManager.default.attributesOfItem(atPath: cacheURL.path)[.modificationDate] as? Date

        let second = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                         records: library.records, catalogDocument: .testFile(cacheURL),
                                         volumeChanges: Empty().eraseToAnyPublisher())
        second.activate()
        #expect(await wait { second.hasLoaded && second.books.count == 3 })
        await second.waitForPendingSaves()
        let after = try FileManager.default.attributesOfItem(atPath: cacheURL.path)[.modificationDate] as? Date
        #expect(written != nil && after == written)
        second.deactivate()
    }

    @Test("集め直しの最中に OFF にすると、その集め直しは一覧を出さない")
    func switchingOffMidRebuildPublishesNothing() async throws {
        let library = try InMemoryLibrary(label: "smart-switch-mid")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartSwitchMid.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0..<200 { try Data().write(to: root.appendingPathComponent("架空の本 \(index).zip")) }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          records: library.records,
                                          volumeChanges: Empty().eraseToAnyPublisher())
        catalog.activate()
        #expect(catalog.isLoading)
        catalog.setFeatureEnabled(false)
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .seconds(1))
        #expect(catalog.books.isEmpty)
        #expect(!catalog.hasLoaded)
    }

    /// 2026-10-25 の機能の ON/OFF の監査。以前はペインを出していないウインドウでは誰も空にせず、全冊の写しをウインドウを閉じるまで
    /// 持ち続けた。
    @Test("機能を OFF にしたら本の写しを手放す。選んだ棚・絞り込み・並べ方は残り、本が届き直せば元の絞り込みで並ぶ")
    func releaseBooksKeepsTheChoices() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let state = SmartLibraryViewState(defaults: suite.defaults)
        let shelf = SmartShelf(name: "架空の棚", conditions: SmartShelfConditions(rules: [
            SmartShelfRule(field: .genre, op: .equals, text: "架空ジャンル"),
        ]))
        let books = [book("/b/1.zip", genre: "架空ジャンル"), book("/b/2.zip", genre: "架空ジャンル"), book("/b/3.zip")]
        state.update(books: books, shelves: [shelf])
        state.selectedShelfID = shelf.id
        state.sortAscending = false
        state.recompute(now: now)
        #expect(state.visibleBooks.map(\.id) == ["/b/2.zip", "/b/1.zip"])

        state.releaseBooks()
        #expect(state.visibleBooks.isEmpty)
        #expect(state.gridItems.isEmpty)
        #expect(state.shelfCounts[nil] == 0)
        #expect(state.selectedShelfID == shelf.id)
        #expect(!state.sortAscending)

        state.update(books: books, shelves: [shelf])
        #expect(state.visibleBooks.map(\.id) == ["/b/2.zip", "/b/1.zip"])
    }

    /// 2026-10-04 の監査 O-5。以前は在るかどうかだけを見て、外したボリュームも消えた本も同じ「本が見つかりません」だった。
    @Test("開く前の確かめ: 在る・無い・繋がっていないボリュームを見分ける(繋がっていないボリュームは触らずに綴りで)")
    func openProbeTellsWhyABookIsMissing() async throws {
        let temporary = try TemporaryDirectory("smart-open-probe")
        let present = temporary.file("present.cbz")
        try Data().write(to: present)
        let gone = temporary.file("gone.cbz")
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/book.cbz"

        let checked = await StoredBookLocator.check(
            [present.path, gone.path, offline].map { .init(bookID: $0) }).map(\.status)
        #expect(checked.map { BookOpenFailure($0) } == [nil, .missing, .volumeNotConnected])
    }

    @Test("ゴミ箱の中の本は開かず、ゴミ箱にあると言う(要求 Q43)")
    func aSmartBookInTheTrashIsNotOpened() async throws {
        let temporary = try TemporaryDirectory("smart-open-trash")
        let book = try temporary.directory(".Trash").appendingPathComponent("book.cbz")
        try Data().write(to: book)
        let status = await StoredBookLocator.check([.init(bookID: book.path)])[0].status
        #expect(BookOpenFailure(status) == .inTrash)
    }
}

/// 閉包から書き換える値の箱(`$books` の購読で出た冊数を控える)。
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
