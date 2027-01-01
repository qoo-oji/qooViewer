import Foundation
import Testing

@testable import qooViewer

/// 本を開く前の確かめ(StoredBookLocator.check)・開けない理由(BookOpenFailure)・待つ流れ(BookOpening.waitToOpen)。2026-12-20。
/// 待ちは手で開ける門で書く。時間では待たない。
@MainActor
struct BookOpeningCheckTests {
    // MARK: - 確かめ

    @Test("材料は、記録したパス・ブックマーク・ボリュームの UUID を項目の記録から持つ(並びは渡した順)")
    func theMaterialCarriesTheRecordedAnchors() async throws {
        let records = try TestItemRecords.make()
        let bookmark = Data([1, 2, 3])
        records.records.insert(
            RecentBookRow(bookID: "/books/a.cbz", openedAt: Date(), isDirectory: false),
            anchors: BookRowAnchors(
                fileNodeIdentifier: FileNodeIdentifier(inodeNumber: 7, volumeDeviceNumber: 1, volumeUUID: "VOLUME"),
                bookmarkData: bookmark))

        let materials = await StoredBookLocator.materials(forBookIDs: ["/books/unknown.cbz", "/books/a.cbz"], records: records)
        #expect(materials.map(\.bookID) == ["/books/unknown.cbz", "/books/a.cbz"])
        #expect(materials.map(\.bookmarks) == [[], [bookmark]])
        #expect(materials.map { $0.identifier?.volumeUUID } == [nil, "VOLUME"])
    }

    @Test("確かめは 1 冊ごとに答え(在る・無い・繋がっていないボリューム)、覆う許可の解決が返らなければ、ブックマークの無いその本だけが「応答しない」")
    func theCheckAnswersEachBookAndTimesOut() async throws {
        let temporary = try TemporaryDirectory("opening-check")
        let present = temporary.file("present.cbz")
        try Data().write(to: present)
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/book.cbz"
        let materials = [present.path, temporary.file("gone.cbz").path, offline].map {
            StoredBookLocator.Material(bookID: $0)
        }
        for purpose in [BookmarkPurpose.background, .userOpen] {
            let answer = await StoredBookLocator.check(materials, purpose: purpose).map(\.status)
            #expect(answer.map { $0.usableURL?.lastPathComponent } == ["present.cbz", nil, nil])
            #expect(answer.map { BookOpenFailure($0) } == [nil, .missing, .volumeNotConnected])
        }

        // 覆う許可の解決が返らない(応答しない共有の上の許可)。同じ期限で戻り、巻き込むのはその許可の下の、ブックマークの無い本だけ。
        let suite = PreferencesSuite(label: "opening-check")
        let granted = try temporary.directory("granted")
        let covered = granted.appendingPathComponent("book.cbz")
        try Data().write(to: covered)
        #expect(await FolderAccessStore(defaults: suite.defaults).add(url: granted))
        let bookmark = try present.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let stall = StallTesting(holding: granted)
        defer { stall.release() }
        let mixed = [covered.path, present.path].map { StoredBookLocator.Material(bookID: $0) }
        let check = FileSystem.$stalling.withValue(stall) {
            let access = FolderAccessStore(defaults: suite.defaults)
            return Task { await StoredBookLocator.check([mixed[0], mixed[1]], grants: access).map(\.status) }
        }
        var answer: [ItemStatus]?
        Task { answer = await check.value }
        // 待ちに入っても、見切りの時計はまだ預けられていないことがある(仕事のほうが先に走る)ので、答えが出るまで進める。
        #expect(await eventuallyHere {
            stall.passStallLimit()
            return answer != nil
        })
        #expect(answer?.map { BookOpenFailure($0) } == [.timedOut, nil])

        // ブックマークのある本は、その許可を待たない(時計を進めなくても答える)。上で見切った場所は裏の解決が読み直さずに終わる
        // (`FileSystem.each`)ので、まだ見切っていない別の場所を止める。
        let other = try temporary.directory("other")
        let otherBook = other.appendingPathComponent("book.cbz")
        let otherSuite = PreferencesSuite(label: "opening-check-other")
        #expect(await FolderAccessStore(defaults: otherSuite.defaults).add(url: other))
        let otherStall = StallTesting(holding: other)
        defer { otherStall.release() }
        let waiting = FileSystem.$stalling.withValue(otherStall) { FolderAccessStore(defaults: otherSuite.defaults) }
        #expect(await eventuallyHere { otherStall.waitingCount == 1 })
        let marked = await StoredBookLocator.check([.init(bookID: otherBook.path, bookmarks: [bookmark])], grants: waiting)[0].status
        #expect(marked.usableURL?.lastPathComponent == "present.cbz")
        #expect(waiting.isResolving(covering: otherBook))
    }

    // MARK: - 理由

    @Test("どの答えも理由は 1 つ。履歴の行を取り除くのは、無い・ゴミ箱の中のときだけ")
    func everyStatusHasOneReason() throws {
        let url = URL(filePath: "/books/a.cbz")
        #expect(BookOpenFailure(.present(url)) == nil)
        #expect(BookOpenFailure(.undetermined(somethingAtRecordedPath: url)) == nil)
        #expect(BookOpenFailure(.inTrash(url)) == .inTrash)
        #expect(BookOpenFailure(.absent) == .missing)
        #expect(BookOpenFailure(.volumeNotConnected) == .volumeNotConnected)
        #expect(BookOpenFailure(.notResponding) == .timedOut)
        #expect(BookOpenFailure(.noPermission) == .unreadable)
        #expect(BookOpenFailure(.undetermined(somethingAtRecordedPath: nil)) == .unreadable)

        let all: [BookOpenFailure] = [.volumeNotConnected, .inTrash, .missing, .unreadable, .timedOut]
        #expect(all.filter(\.removesEntry) == [.inTrash, .missing])
        // 文は履歴の知らせと同じ。ダイアログの題だけが違うのは「無い」(Finder のエイリアスの文)。
        let english = Locale(identifier: "en")
        let messages = all.map { $0.message(name: "Sample", locale: english) }
        #expect(messages == [
            "The volume for “Sample” can’t be found.",
            "“Sample” can’t be opened because it’s in the Trash.",
            "“Sample” can’t be found.",
            "“Sample” can’t be opened because its location can’t be read.",
            "The location of “Sample” isn’t responding.",
        ])
        #expect(all.filter { $0.dialogTitle(name: "Sample", locale: english) != $0.message(name: "Sample", locale: english) } == [.missing])
    }

    // MARK: - 待つ流れ

    @Test("確かめの間は窓の札が立ち、中止・機能の OFF で答えを捨てる。中止は確かめも取り消す")
    func aWaitShowsTheCardAndCanBeCancelled() async {
        let window = AppState(usesPageListCache: false)
        let opening = window.opening

        let answered = Gate()
        let first = Task { await BookOpening.waitToOpen(in: opening, .locating) { await answered.wait(); return 1 } }
        _ = await eventuallyHere { opening.isWaitingToOpen }
        #expect(opening.openWaitPurpose == .locating)
        answered.open()
        #expect(await first.value == 1)
        #expect(await eventuallyHere { !opening.isWaitingToOpen })

        let cancelled = Gate()
        var sawCancellation: [Bool] = []
        func check() async -> Int { await cancelled.wait(); sawCancellation.append(Task.isCancelled); return 2 }
        let second = Task { await BookOpening.waitToOpen(in: opening) { await check() } }
        _ = await eventuallyHere { opening.isWaitingToOpen }
        opening.cancelOpen()
        #expect(!opening.isWaitingToOpen)
        // 呼び出し側の取り消しも確かめに伝わる(窓が無くても)。
        let third = Task { await BookOpening.waitToOpen(in: nil) { await check() } }
        third.cancel()
        cancelled.open()
        #expect(await second.value == nil)
        _ = await third.value
        #expect(sawCancellation == [true, true], "確かめが取り消されていない")

        #expect(await BookOpening.waitToOpen(in: opening, isEnabled: { false }) { 3 } == nil)
        // 本のウインドウが 1 つも無くても確かめは行う(札は無い)。
        #expect(await BookOpening.waitToOpen(in: nil) { 4 } == 4)
    }

    @Test("新しいタブ・ウインドウへの頼みは続けて 2 つでも両方残り、置き換える頼みは後のものだけが残る")
    func twoNewTabRequestsBothSurvive() async {
        let window = AppState(usesPageListCache: false)
        let opening = window.opening
        let gate = Gate()
        let tabs = (1...2).map { number in
            Task { await BookOpening.waitToOpen(in: opening) { await gate.wait(); return number } }
        }
        let replacing = (3...4).map { number in
            let intent = opening.beginOpenIntent()
            return Task { await BookOpening.waitToOpen(in: opening, intent: intent) { await gate.wait(); return number } }
        }
        _ = await eventuallyHere { opening.activeOpenWaits.count == 3 }
        gate.open()
        var answers: [Int?] = []
        for task in tabs + replacing { answers.append(await task.value) }
        #expect(answers == [1, 2, nil, 4])
    }

    @Test("頼んだ窓が閉じても新しいタブ・ウインドウへの頼みは残り、その窓の本を置き換える頼みは捨てる。待つ間も閉じた窓は残さない")
    func aNewTabRequestSurvivesItsWindowClosing() async {
        var window: AppState? = AppState(usesPageListCache: false)
        weak let closing = window
        weak let opening = window?.opening
        let gate = Gate()
        let intent = opening?.beginOpenIntent()
        let newTab = Task { await BookOpening.waitToOpen(in: closing?.opening) { await gate.wait(); return 1 } }
        let replacing = Task { await BookOpening.waitToOpen(in: closing?.opening, intent: intent) { await gate.wait(); return 2 } }
        #expect(await eventuallyHere { opening?.activeOpenWaits.count == 2 })
        window = nil
        #expect(await eventuallyHere { opening == nil })
        gate.open()
        #expect(await newTab.value == 1)
        #expect(await replacing.value == nil)
    }
}
