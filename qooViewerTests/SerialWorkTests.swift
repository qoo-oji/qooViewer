import Combine
import Foundation
import Testing

@testable import qooViewer

/// 頼まれた順に 1 つずつする列(`SerialWork`)。
@MainActor
struct SerialWorkTests {
    @Test("前の仕事が済むまで次を始めず、すべて済むと空になる。待つ間に足したものも待つ")
    func runsInTheOrderAsked() async {
        let queue = SerialWork(counting: nil)
        let gate = Gate()
        var log: [String] = []
        queue.add { log.append("1 始"); await gate.wait(); log.append("1 終") }
        queue.add { log.append("2"); queue.add { log.append("3") } }
        #expect(await eventuallyHere { !log.isEmpty })
        #expect(log == ["1 始"] && queue.tasks.count == 2)
        gate.open()
        await queue.settle()
        #expect(log == ["1 始", "1 終", "2", "3"])
        #expect(queue.isEmpty)
    }

    @Test("すべて取り消すと、次の仕事は取り消したものを待たずに始まり、遅れて終わったものが次の仕事を列から外さない")
    func cancelAllStartsAfresh() async {
        let queue = SerialWork(counting: nil)
        let (old, new) = (Gate(), Gate())
        var sawCancellation: [Bool] = []
        for _ in 0..<2 { queue.add { await old.wait(); sawCancellation.append(Task.isCancelled) } }
        let cancelled = queue.tasks
        queue.cancelAll()
        #expect(queue.isEmpty)
        var started = false
        queue.add { started = true; await new.wait() }
        #expect(await eventuallyHere { started })
        old.open()
        for task in cancelled { await task.value }
        #expect(sawCancellation == [true, true])
        #expect(queue.tasks.count == 1)
        new.open()
        await queue.settle()
        #expect(queue.isEmpty)
    }

    @Test("終了の前に終える列だけが、並んだ仕事が済むまで保存の数に入る")
    func countsOnlyWorkThatFinishesBeforeQuit() async {
        let saves = RunningWorkRegistry()
        await RunningWorkRegistry.$current.withValue(saves) {
            let gate = Gate()
            let other = SerialWork(counting: nil)
            other.add { await gate.wait() }
            #expect(!saves.isRunning(.save))
            let queue = SerialWork(counting: .save)
            for _ in 0..<2 { queue.add { await gate.wait() } }
            #expect(saves.isRunning(.save))
            gate.open()
            await saves.waitUntilIdle(.save)
            #expect(queue.isEmpty && !saves.isRunning(.save))
            await other.settle()
        }
    }
}

/// 終了の前に待つ仕事を数える、ただ 1 つの口(`RunningWorkRegistry.start`)。
@MainActor
struct RunningWorkRegistryTests {
    @Test("始めた時点から終わるまで、種類ごとに数える。片方の種類が残っていても、もう片方は待たせない")
    func countsByKindFromTheStart() async {
        let registry = RunningWorkRegistry()
        let (save, operation) = (Gate(), Gate())
        let (saving, operating) = RunningWorkRegistry.$current.withValue(registry) {
            (RunningWorkRegistry.start(.save) { await save.wait(); return 1 }, RunningWorkRegistry.start(.operation) { await operation.wait() })
        }
        #expect(registry.isRunning(.save) && registry.isRunning(.operation))
        save.open()
        await registry.waitUntilIdle(.save)
        #expect(await saving.value == 1)
        #expect(!registry.isRunning(.save) && registry.isRunning(.operation) && registry.isRunning())
        operation.open()
        await operating.value
        #expect(!registry.isRunning())
    }

    @Test("まとめ待ちをしている仕事は、終了の前に今すぐ始めさせられる。数える先が無くても仕事はする")
    func sendsBatchedWorkNow() async {
        let registry = RunningWorkRegistry()
        let batching = Gate()
        RunningWorkRegistry.$current.withValue(registry) {
            _ = RunningWorkRegistry.start(.save) { await batching.wait() }
        }
        let listening = registry.sendsNow.sink { batching.open() }
        defer { listening.cancel() }
        #expect(registry.isRunning(.save))
        registry.sendsNow.send()
        await registry.waitUntilIdle()
        #expect(!registry.isRunning())
        #expect(await RunningWorkRegistry.start(.save) { 2 }.value == 2)
    }

    @Test("書く前に待つ処理は、画面の側が何もしなくても、書くまで数えられている(開いていない本のブックマーク)")
    func writesAreCountedByTheWriter() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let registry = RunningWorkRegistry()
        await RunningWorkRegistry.$current.withValue(registry) {
            var wasCounted = false
            _ = await library.bookmarks.addBookmark(
                toUnopenedBook: "/nowhere/Sample.cbz", pageIndex: 0, pageKey: nil, name: "Page 1", records: library.layouts.records,
                recording: { _ in
                    wasCounted = registry.isRunning(.save)
                    return .kept
                })
            #expect(wasCounted && !registry.isRunning())
        }
        #expect(library.bookmarks.bookmarks(forBookID: "/nowhere/Sample.cbz").count == 1)
    }
}

/// メインの外で計算して待つ口(`Task.offMain`)。
@MainActor
struct OffMainTests {
    private enum Failure: Error { case broken }

    @Test("メインの外で計算し、答えも失敗もそのまま返す")
    func returnsTheAnswerAndTheFailure() async {
        #expect(await Task.offMain(priority: .userInitiated) { pthread_main_np() } == 0)
        await #expect(throws: Failure.broken) {
            try await Task.offMain(priority: .userInitiated) { () throws(Failure) -> Int in throw .broken }
        }
    }

    @Test("待つ側を取り消すと、中の計算にも届く")
    func passesTheCancellationOn() async {
        let waiting = Task {
            await Task.offMain(priority: .userInitiated) { () -> Bool in
                // 何も流れて来ない列は、取り消されたときだけ終わる。
                let (stream, continuation) = AsyncStream<Void>.makeStream()
                for await _ in stream {}
                continuation.finish()
                return Task.isCancelled
            }
        }
        waiting.cancel()
        #expect(await waiting.value)
    }
}
