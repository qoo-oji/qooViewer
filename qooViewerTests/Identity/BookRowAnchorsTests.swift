import Foundation
import Testing

@testable import qooViewer

/// 記録へ置く手がかり(ブックマーク・ファイル番号)を作る共通の手順(`BookRowAnchors.probe` / `probeRequiringBookmark`)。
/// 2026-12-13 まで各機能(履歴・最後の本・保存先・外部の表紙・コレクション・メタデータ・フォルダの設定・自動リネーム)が
/// 自分でブックマークを作っていたのを、ここ 1 か所にまとめた。
struct BookRowAnchorsTests {
    @Test("在る項目: ブックマークとファイル番号の両方を作り、ブックマークは同じ場所を指す")
    func anchorsOfAnExistingItem() throws {
        let temporary = try TemporaryDirectory("anchors-existing")
        let file = temporary.file("book.cbz")
        try Data("a".utf8).write(to: file)
        let folder = try temporary.directory("folder")

        for url in [file, folder] {
            let required = try BookRowAnchors.probeRequiringBookmark(url)
            let probed = BookRowAnchors.probe(url)
            #expect(required.fileNodeIdentifier != nil)
            #expect(required.fileNodeIdentifier?.inodeNumber == probed.fileNodeIdentifier?.inodeNumber)
            let data = try #require(required.bookmarkData)
            #expect(probed.bookmarkData != nil)
            var isStale = false
            let resolved = try URL(
                resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            #expect(resolved.path == url.path)
            // 載っているボリュームはこの手順では読まない(同期フォルダ・自動リネームの対象だけが別に渡す)。
            #expect(required.mountVolume == nil)
        }
    }

    @Test("無い項目: probe は空の手がかりを返し、probeRequiringBookmark は投げる(記録を作らない入口が使う)")
    func anchorsOfAMissingItem() throws {
        let temporary = try TemporaryDirectory("anchors-missing")
        let missing = temporary.file("gone.cbz")
        let probed = BookRowAnchors.probe(missing)
        #expect(probed.bookmarkData == nil)
        #expect(probed.fileNodeIdentifier == nil)
        #expect(throws: (any Error).self) { try BookRowAnchors.probeRequiringBookmark(missing) }
    }
}
