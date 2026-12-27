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

        init(isNetwork: Bool = true) throws {
            temporary = try TemporaryDirectory()
            share = temporary.file("share")
            local = temporary.file("local")
            for folder in [share, local] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for index in 0..<20 { try Data().write(to: folder.appendingPathComponent("\(index).cbz")) }
            }
            if isNetwork { NetworkVolumeReading.treatAsRemoteForTesting(share) }
            stall = StallTesting(holding: share)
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
