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

    @Test("「このアプリで開く」のアプリの名前と bundle id は、最初はファイル名からで、メインの外で読み終えると読んだものになる")
    func openWithNamesLoadOffMain() async throws {
        let applications = OpenWithApplications()
        let file = URL(fileURLWithPath: "/nonexistent/note.txt")
        let first = applications.applications(for: file, isDirectory: false, isPackage: false)
        try #require(!first.isEmpty)
        // 手元のアプリでも、読み終えるまでは bundle id を持たない(アプリの中をメインで読んでいない)。
        #expect(first.allSatisfy { $0.bundleIdentifier == nil })
        #expect(first.allSatisfy { $0.name == OpenWithApplications.nameFromFileName($0.url) })
        let loaded = await eventuallyHere {
            applications.applications(for: file, isDirectory: false, isPackage: false).contains { $0.bundleIdentifier != nil }
        }
        #expect(loaded)
        let textEdit = applications.applications(for: file, isDirectory: false, isPackage: false)
            .first { $0.bundleIdentifier == "com.apple.TextEdit" }
        // 名前は Finder に見えている名前(以前メインで読んでいた displayName(atPath:) と同じ)。
        #expect(textEdit?.name == FileManager.default.displayName(atPath: "/System/Applications/TextEdit.app"))
    }

    @Test("リンク・エイリアスのバッジは、メインの外で読み終えると出る")
    func aliasBadgeLoadsOffMain() async {
        _ = FileBrowserIconProvider.aliasBadgeImage
        let loaded = await eventuallyHere { FileBrowserIconProvider.aliasBadgeImage != nil }
        #expect(loaded)
    }
}
