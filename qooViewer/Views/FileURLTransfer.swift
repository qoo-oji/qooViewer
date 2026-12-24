import AppKit

/// ドロップ・ペーストボードからファイルの URL を取り出す(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の
/// B22)。本を開くドロップ(BookFileDropTarget)・ファイルブラウザのドロップとペーストが、同じ取り出しをそれぞれ写していたものを
/// まとめた。
enum FileURLTransfer {
    /// ファイルの URL だけを読む(Web の URL は読まない)。
    private static let fileURLsOnly: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    /// ペーストボードのファイルの URL。
    static func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLsOnly) as? [URL]) ?? []
    }

    /// ペーストボードにファイルの URL があるか(読まずに)。
    static func hasFileURLs(in pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLsOnly)
    }

    /// NSItemProvider.loadObject のコールバックを async で待てるようにした薄いラッパー。
    /// コールバックは仕様上ちょうど1回だけ呼ばれるため、continuation の二重再開は起こらない。
    static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }
}
