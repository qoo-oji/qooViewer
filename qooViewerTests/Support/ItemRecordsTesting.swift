import Foundation
@testable import qooViewer

/// 本を開いたときの追従(`AppState.open` が窓口 C の記録から候補を引いて 4 つのストアへ渡す)を、テストから 1 つのストアで回すための口。
@MainActor
extension ItemRecords {
    /// この本と同じファイルノードを指す記録の鍵(開いたときの識別子 → 無ければいまのファイルから)。
    func candidates(for book: MangaBook) -> [String] {
        guard let identifier = book.sourceFacts?.fileNodeIdentifier ?? FileNodeIdentifier.current(for: book.sourceURL)
        else { return [] }
        return keysNow(sharing: identifier)
    }
}

@MainActor
extension LayoutStore {
    @discardableResult
    func reconcileBookIDIfMoved(book: MangaBook) -> String? {
        reconcileBookIDIfMoved(book: book, candidates: records.candidates(for: book))
    }
}

@MainActor
extension BookmarkStore {
    @discardableResult
    func reconcileBookIDIfMoved(book: MangaBook) -> String? {
        reconcileBookIDIfMoved(book: book, candidates: itemRecords.candidates(for: book))
    }
}

@MainActor
extension BookMetadataStore {
    @discardableResult
    func reconcileBookIDIfMoved(book: MangaBook) -> String? {
        reconcileBookIDIfMoved(book: book, candidates: records.candidates(for: book))
    }
}

@MainActor
extension CollectionStore {
    @discardableResult
    func reconcileBookIDIfMoved(book: MangaBook, isDirectory: Bool = false) -> String? {
        reconcileBookIDIfMoved(book: book, candidates: records.candidates(for: book), isDirectory: isDirectory)
    }
}
