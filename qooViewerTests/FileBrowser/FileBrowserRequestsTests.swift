import CoreGraphics
import Testing

@testable import qooViewer

/// 一覧・ツリーへの頼み(`FileBrowserRequests`)。一覧は前に済ませた頼みと違う値になったときだけ動く。
@MainActor
struct FileBrowserRequestsTests {
    @Test("同じ中身の頼みも、毎回別の値になる")
    func everyRequestIsANewValue() {
        func differs<Request: Equatable>(_ make: () -> Request) -> Bool { make() != make() }
        #expect(differs { FileBrowserRequests.Scroll(id: "/a") })
        #expect(differs { FileBrowserRequests.ScrollRestore(mode: .list, origin: .zero, width: 10) })
        #expect(differs { FileBrowserRequests.Focus(pane: .tree) })
        #expect(differs { FileBrowserRequests.QuickLook(toggles: true) })
        #expect(differs { FileBrowserRequests.TreeReload(folderIDs: ["/a"]) })
    }
}
