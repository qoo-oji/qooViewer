import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 保存データの読み書きの共通化の段 0 で足したテストの口(計画 docs/plans/db-access-plan-2026-12-07.md §3・§4 の段 0)。
/// 待ちの口(`WaitGate`)・知らせの記録の口(`FeedbackRecorder.notices`)・失敗する保存先の作り物(`InMemoryLibrary(allowsSave: false)`)が
/// 働くこと、待ちの口で点検表の欠けを 1 つ起こせること(段 0 の完了の条件)。
@MainActor
struct PersistenceTestPortsTests {
    // MARK: - 待ちの口

    @Test("待ちの口: 差し込んだときだけ、FileIO の待ちの終わりで止まり、release で進む。止める番号の外は記録して通す")
    func waitGateHoldsOnlyTheChosenArrival() async throws {
        let gate = WaitGate(holding: [1])
        let finished = OneShotSignal()
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                let first = await FileIO.perform { 1 }
                let second = await FileIO.perform { 2 }
                finished.fire()
                return first + second
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        #expect(gate.arrivedKinds == [.fileIO, .fileIO])
        #expect(!finished.hasFired)
        gate.release()
        #expect(await task.value == 3)
        #expect(finished.hasFired)
    }

    @Test("待ちの口: 差し込まなければ素通り(アプリの経路は変わらない)。投げる版も止めた後に投げる")
    func waitGateIsTransparentWhenAbsentAndKeepsErrors() async throws {
        #expect(await FileIO.perform { 7 } == 7)
        struct Boom: Error {}
        let gate = WaitGate()
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                do {
                    _ = try await FileIO.perform { () throws -> Int in throw Boom() }
                    return false
                } catch {
                    return error is Boom
                }
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        gate.release()
        #expect(await task.value)
    }

    /// 段 0 の完了の条件: 待ちの口で、点検表の欠けを 1 つテストで起こせる。点検表 D11(`FileRecordStore.prepareFolderSettings`)の K4 ――
    /// 確かめの I/O の間にフォルダが動き、付け替えが届いても、待つ前のパスを返す。直すのは段 6 の F3(点検表 §4.1)。
    /// `withKnownIssue` なので、直った時点で「既知の問題が起きなかった」として落ち、このテストを直った形へ書き換えさせる。
    @Test("待ちの口で点検表 D11 の K4 を起こす: 確かめの間にフォルダが動いても、待つ前のパスを返す(欠け。段 6 の F3 で直す)")
    func folderSettingPreparationMissesRelocationDuringTheWait() async throws {
        let temporary = try TemporaryDirectory("wait-gate-d11")
        let before = try temporary.directory("before")
        let after = temporary.file("after")
        let library = try InMemoryLibrary(label: "wait-gate-d11")
        defer { library.close() }
        let records = library.fileRecords

        let gate = WaitGate()
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                await FileRecordStore.prepareFolderSettings([before], registeringIn: records)
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        // 待つ間に、アプリの中の操作でフォルダが動いた(記録の窓口へ付け替えが届く ―― AppStores.handleFileSystemChange と同じ当て方)。
        try FileManager.default.moveItem(at: before, to: after)
        records.relocate(FileSystemChange(relocations: [.init(from: before, to: after)]))
        gate.release()
        let prepared = await task.value

        let movedTo = FileIdentityChecks.canonicalPath(of: after) ?? after.path
        withKnownIssue("点検表 D11 の K4: 待つ間の付け替えを結果に当てない(段 6 の F3 で直す)") {
            #expect(prepared.accepted.map(\.path) == [movedTo])
        }
    }

    // MARK: - 知らせの記録の口

    @Test("知らせの記録の口: トーストの知らせを作ると、テストの記録先に残る(記録先が無ければ何もしない)")
    func noticesAreRecorded() {
        _ = ViewerNotice(message: "unrecorded")
        let recorder = FeedbackRecorder()
        UserFeedback.$recorder.withValue(recorder) {
            _ = ViewerNotice(message: "first")
            UserFeedback.beep()
            _ = ViewerNotice(message: "second")
        }
        #expect(recorder.notices == ["first", "second"])
        #expect(recorder.beeps.count == 1)
    }

    // MARK: - 失敗する保存先の作り物

    @Test("失敗する保存先の作り物: allowsSave: false のライブラリでは、変更のある保存がいつも失敗する")
    func failingStoreRejectsSaves() throws {
        let library = try InMemoryLibrary(label: "failing-store", allowsSave: false)
        defer { library.close() }
        library.fileRecords.register(
            FileRegistration.Facts(path: "/nonexistent/failing-store/book.zip", isDirectory: false, bookmark: nil, node: nil),
            saving: false)
        #expect(library.context.hasChanges)
        #expect(throws: (any Error).self) { try library.context.save() }
    }
}
