import Foundation
import Testing

@testable import qooViewer

/// テスト用の設定の置き場(`TestDefaultsPool`)そのものの決まり。
struct TestDefaultsPoolTests {
    @Test("返した後も前の借り手の部品が設定を持っている間は、その領域をほかへ貸さない(遅れた書き込みが別のテストに混ざらない)")
    func aRegionStillHeldIsNotLentAgain() {
        func borrowAndReturn() -> (name: String, held: SavedSettings) {
            let lease = TestDefaultsPool.checkout()
            defer { lease.release() }
            return (lease.name, lease.defaults)
        }
        let previous = borrowAndReturn()
        let others = (0..<4).map { _ in TestDefaultsPool.checkout() }
        #expect(!others.map(\.name).contains(previous.name))

        previous.held.set(true, forKey: "late")
        #expect(others.allSatisfy { ($0.defaults.value(forKey: "late") as Bool?) == nil })
        previous.held.removeAll(keeping: [])
    }
}
