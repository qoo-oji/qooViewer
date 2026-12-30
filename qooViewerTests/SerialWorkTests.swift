import Testing

@testable import qooViewer

/// 頼まれた順に 1 つずつする列(`SerialWork`)。
@MainActor
struct SerialWorkTests {
    @Test("前の仕事が済むまで次を始めず、すべて済むと空になる。待つ間に足したものも待つ")
    func runsInTheOrderAsked() async {
        let queue = SerialWork()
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
        let queue = SerialWork()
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
}
