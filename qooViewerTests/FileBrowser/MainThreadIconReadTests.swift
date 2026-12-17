import AppKit
import Foundation
import Testing

@testable import qooViewer

/// メインの上でアプリ・システムの絵のファイルを読まない(ファイルシステムの共通部品化の計画の表 2 の 18。2026-12-17、依頼者の判断)。
/// 「このアプリで開く」のアプリの絵と、リンク・エイリアスのバッジは FileSystem の上で読み、読み終えるまでは代わりの絵を出す。
@MainActor
struct MainThreadIconReadTests {

    @Test("「このアプリで開く」のアプリの絵は、最初は種類の絵で、メインの外で読み終えるとアプリの絵になる")
    func openWithIconsLoadOffMain() async throws {
        let applications = OpenWithApplications()
        let app = OpenWithApplications.Application(
            url: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), name: "TextEdit", bundleIdentifier: nil, isDefault: false
        )
        let first = applications.icon(for: app)
        #expect(first.size == NSSize(width: 16, height: 16))
        // 読み終えたら、描画の閉包ではなく描き終えた画素の絵(NSImage(cgImage:))が返る。
        let loaded = await eventuallyHere {
            !(applications.icon(for: app).representations.first is NSCustomImageRep)
        }
        #expect(loaded)
        #expect(applications.icon(for: app).size == NSSize(width: 16, height: 16))
    }

    @Test("リンク・エイリアスのバッジは、メインの外で読み終えると出る")
    func aliasBadgeLoadsOffMain() async {
        _ = FileBrowserIconProvider.aliasBadgeImage
        let loaded = await eventuallyHere { FileBrowserIconProvider.aliasBadgeImage != nil }
        #expect(loaded)
    }
}
