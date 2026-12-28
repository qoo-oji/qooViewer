import Foundation
@testable import qooViewer

extension FavoriteLocationStore {
    /// そのフォルダが登録済みか(`add` と同じ規則でパスをそろえて比べる)。
    func contains(_ folder: URL) -> Bool { items.folder(at: folder.path(percentEncoded: false)) != nil }
}
