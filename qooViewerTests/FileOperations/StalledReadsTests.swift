import Foundation
import Synchronization
import Testing

@testable import qooViewer

/// 応答しないかもしれない場所の読み取り(`Services/FileSystem/StalledReads.swift`)。止まる場所は `StallTesting` で作り、時計も進める。
@Suite("応答しない場所の読み取り", .timeLimit(.minutes(2)))
nonisolated struct StalledReadsTests {
    /// 止まる共有(とみなすフォルダ)と、応答する手元のフォルダ。
    private final class Places {
        let temporary: TemporaryDirectory
        let share: URL
        let local: URL
        let stall: StallTesting

        init(isNetwork: Bool = true, failing failure: Int32? = nil) throws {
            temporary = try TemporaryDirectory()
            share = temporary.file("share")
            local = temporary.file("local")
            for folder in [share, local] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for index in 0..<20 { try Data().write(to: folder.appendingPathComponent("\(index).cbz")) }
            }
            if isNetwork { NetworkVolumeReading.treatAsRemoteForTesting(share) }
            stall = StallTesting(holding: share, fails: failure != nil, with: failure ?? ETIMEDOUT)
        }

        func paths(in folder: URL) -> [String] { (0..<20).map { folder.appendingPathComponent("\($0).cbz").path } }

        deinit {
            stall.release()
            NetworkVolumeReading.endTreatingAsRemoteForTesting(share)
        }
    }

    private static func exists(_ path: String, _ access: borrowing FileAccess) -> Bool {
        access.exists(URL(filePath: path), followingLinks: true)
    }

    @Test("止まった共有があっても、ほかの場所は全部答える。止まった側は nil")
    func aStalledPlaceLeavesTheOthersAnswered() async throws {
        let places = try Places()
        let paths = zip(places.paths(in: places.share), places.paths(in: places.local)).flatMap { [$0, $1] }
        let stall = places.stall
        let reading = Task { await FileSystem.$stalling.withValue(stall) {
            await FileSystem.each(paths, at: { $0 }, Self.exists)
        } }
        #expect(await eventually { stall.waitingCount == 8 })
        stall.passStallLimit()
        let answers = await reading.value
        #expect(answers.enumerated().allSatisfy { $1 == ($0 % 2 == 0 ? nil : true) })
        #expect(stall.waitingCount == 8, "止まった共有の残りは読みに行かない")
    }

    @Test("この Mac のボリュームでは、止まった 1 件だけが nil になる")
    func aStalledLocalItemLeavesTheRestOfItsVolume() async throws {
        let places = try Places(isNetwork: false)
        let stalled = places.share.appendingPathComponent("0.cbz").path
        let paths = [stalled] + places.paths(in: places.local)
        let stall = places.stall
        let reading = Task { await FileSystem.$stalling.withValue(stall) {
            await FileSystem.each(paths, at: { $0 }, Self.exists)
        } }
        #expect(await eventually { stall.waitingCount == 1 })
        stall.passStallLimit()
        let answers = await reading.value
        #expect(answers.first == .some(nil))
        #expect(answers.dropFirst().allSatisfy { $0 == true })
    }

    @Test("止まった読み取りが残っている間、裏の頼みは読み直さない。戻れば読む")
    func aStalledPlaceIsNotReadAgainInTheBackground() async throws {
        let places = try Places()
        let book = places.share.appendingPathComponent("0.cbz")
        let stall = places.stall
        await FileSystem.$stalling.withValue(stall) {
            async let first = FileSystem.read(at: book, urgency: .soon) { Self.exists(book.path, $0) }
            #expect(await eventually { stall.waitingCount == 1 })
            stall.passStallLimit()
            #expect(await first == nil)
            for _ in 0..<10 {
                #expect(await FileSystem.read(at: book, urgency: .soon) { Self.exists(book.path, $0) } == nil)
            }
            #expect(stall.waitingCount == 1)
            stall.release()
            #expect(await eventually { await FileSystem.read(at: book, urgency: .soon) { Self.exists(book.path, $0) } == true })
        }
    }

    @Test("見切った後に戻ったとき: 答えが戻れば 1 回だけ知らせ、失敗で戻れば知らせない", arguments: [nil, ETIMEDOUT, EIO])
    func onlyAnAnswerIsAnnouncedAsRecovery(failure: Int32?) async throws {
        let places = try Places()
        let paths = places.paths(in: places.share)
        let stall = places.stall
        await FileSystem.$stalling.withValue(stall) {
            async let answers = FileSystem.each(paths, at: { $0 }, Self.exists)
            #expect(await eventually { stall.waitingCount == 8 })
            stall.passStallLimit()
            #expect(await answers.allSatisfy { $0 == nil })
            stall.release(with: failure)
            // 8 本とも戻って控えが下りると、裏の頼みもまた読む。
            #expect(await eventually {
                let before = stall.askedCount
                _ = await FileSystem.read(at: places.share, urgency: .soon) { Self.exists(paths[0], $0) }
                return stall.askedCount > before
            })
        }
        #expect(await eventually { stall.noticeCount == (failure == nil ? 1 : 0) })
    }

    @Test("共有が失敗を返したとき: 接続が切れた失敗なら残りを読まず、1 件の失敗なら残りも読む", arguments: [ETIMEDOUT, ENOTCONN, EIO])
    func aBrokenConnectionSkipsTheRestOfItsShare(failure: Int32) async throws {
        let places = try Places(failing: failure)
        let paths = places.paths(in: places.share) + places.paths(in: places.local)
        let stall = places.stall
        let answers = await FileSystem.$stalling.withValue(stall) { await FileSystem.each(paths, at: { $0 }, Self.exists) }
        #expect(answers.prefix(20).allSatisfy { $0 == nil })
        #expect(answers.suffix(20).allSatisfy { $0 == true })
        #expect(failure == EIO ? stall.askedCount == 20 : stall.askedCount <= 8)
    }

    @Test("フォルダの中の 1 件の失敗では、読めた答えを捨てない。フォルダ自身の失敗・同じ共有の接続切れは nil",
          arguments: [EIO, ESTALE, ETIMEDOUT])
    func aFailureInsideAFolderKeepsItsAnswer(failure: Int32) async throws {
        let places = try Places()
        let folder = places.share
        func answer(failingAt path: String?) async -> Int? {
            await FileSystem.read(at: folder) { access in
                let listed = (try? access.list(folder))?.count
                // 列挙器の失敗と同じ形(パスと中の番号)。
                _ = ItemProblem(foundationError: CocoaError(.fileReadUnknown, userInfo: [
                    NSFilePathErrorKey: path ?? folder.path, NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(failure)),
                ]))
                return listed ?? 0
            }
        }
        #expect(await answer(failingAt: folder.appendingPathComponent("0.cbz").path) == (failure == ETIMEDOUT ? nil : 20))
        #expect(await answer(failingAt: nil) == nil)
    }

    @Test("この Mac のフォルダの中にある、切れた共有のマウント先では、フォルダの答えを捨てない")
    func aBrokenMountInsideALocalFolderKeepsItsAnswer() {
        let mounted = VolumeTable(mounts: [("/", true), ("/Users/架空/mnt", false)].map {
            .init(mountPoint: $0, mountedFrom: "", fileSystemType: $1 ? "apfs" : "smbfs", isLocal: $1, isHiddenFromBrowsing: false)
        })
        let progress = ReadProgress()
        progress.reading.withLock { $0 = ("/Users/架空", mounted, .none) }
        progress.note(.connection, at: "/Users/架空/mnt")
        #expect(progress.reading.withLock { $0?.failure } == ReadProgress.PlaceFailure.none)
        progress.reading.withLock { $0 = ("/Users/架空/mnt", mounted, .none) }
        progress.note(.connection, at: "/Users/架空/mnt/a")
        #expect(progress.reading.withLock { $0?.failure } == ReadProgress.PlaceFailure.connection)
    }

    @Test("この Mac にあるリンクの先の共有が切れていたら、「無い」ではなく nil。リンクでない項目は答える")
    func aBrokenConnectionBehindALocalLinkIsNotAnAnswer() async throws {
        let places = try Places(isNetwork: false, failing: ENOTCONN)
        let failing = places.share.appendingPathComponent("0.cbz").path
        let stall = places.stall
        let answers = await FileSystem.$stalling.withValue(stall) {
            await FileSystem.each([failing] + places.paths(in: places.local), at: { $0 }, Self.exists)
        }
        #expect(answers.first == .some(nil))
        #expect(answers.dropFirst().allSatisfy { $0 == true })
    }

    @Test("遅くても 1 件ずつ進んでいる間は、合計がいくら長くても切らない")
    func slowButMovingWorkIsNeverCutOff() async throws {
        let places = try Places()
        let stall = places.stall
        let folder = places.local
        let steps = DispatchSemaphore(value: 0)
        let taken = Mutex(0)
        try await FileSystem.$stalling.withValue(stall) {
            let reading = Task {
                try await FileSystem.withDeadline {
                    await FileSystem.run { access in
                        for _ in 0..<30 {
                            steps.wait()
                            _ = access.exists(folder, followingLinks: true)
                            taken.withLock { $0 += 1 }
                        }
                        return true
                    }
                }
            }
            for step in 1...30 {
                steps.signal()
                #expect(await eventually { taken.withLock { $0 } == step })
                stall.passMostOfStallLimit()
            }
            let finished = try await reading.value
            #expect(finished)
        }
    }

    @Test("`FileSystem.run` の外で読む仕事(`PageLoader` が書庫のページを読む)も、進んでいる間は切らない。待つ合計を決めた期限なら切る",
          arguments: [true, false])
    func movingWorkOutsideTheWindowIsNotCutOff(countsProgress: Bool) async throws {
        let places = try Places()
        let file = places.local.appendingPathComponent("moving.bin")
        try Data([1]).write(to: file)
        let descriptor = open(file.path, O_RDONLY)
        defer { close(descriptor) }
        let (steps, step) = AsyncStream.makeStream(of: Void.self)
        let taken = Mutex(0)
        try await FileSystem.$stalling.withValue(places.stall) {
            let reading = Task {
                try await FileSystem.withDeadline(countsProgress: countsProgress) {
                    for await _ in steps {
                        _ = try preadFully(fd: descriptor, offset: 0, count: 1, size: 1)
                        taken.withLock { $0 += 1 }
                    }
                    return true
                }
            }
            for count in 1...(countsProgress ? 3 : 2) {
                step.yield()
                #expect(await eventually { taken.withLock { $0 } == count })
                places.stall.passMostOfStallLimit()
            }
            step.finish()
            if countsProgress {
                let finished = try await reading.value
                #expect(finished)
            } else {
                await #expect(throws: ItemProblem.self) { try await reading.value }
            }
        }
    }

    @Test("同じ鍵の読み取りは 1 本だけ。戻ったら、いちばん新しい頼みだけを読む", .timeLimit(.minutes(2)))
    @MainActor func oneReadPerKeyWhileItRuns() async {
        let turns = ReadTurns<String>()
        let gate = OneShotSignal()
        var started: [Int] = []
        let first = Task { await turns.read("a", whenBusy: .latestWins) { started.append(0); _ = await gate.wait(); return 0 } }
        #expect(await eventuallyHere { started == [0] })
        var asked = 0
        let later = (1...10).map { index in
            Task { asked += 1; return await turns.read("a", whenBusy: .latestWins) { started.append(index); return index } }
        }
        let joined = Task { asked += 1; return await turns.read("a", whenBusy: .join) { started.append(99); return 99 } }
        #expect(await eventuallyHere { asked == 11 })
        #expect(await turns.read("b", whenBusy: .join) { 7 } == 7, "ほかの鍵は待たない")
        #expect(started == [0])
        gate.fire()
        #expect(await first.value == 0)
        #expect(await joined.value == 0)
        var answers: [Int?] = []
        for task in later { answers.append(await task.value) }
        #expect(answers.compactMap { $0 }.count == 1)
        #expect(started.count == 2)
    }
}
