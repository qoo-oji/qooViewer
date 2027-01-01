import AppKit
import Combine

/// ⌘X で覚えた項目(カットの記憶)。**アプリで 1 つ**(`shared`。2026-09-19 の監査の M2・L2。.claude/plans/fs-ui-consistency-audit.md)。
///
/// 以前は `FileBrowserState`(ウインドウごと)が持っていたので、ウインドウ A でカットして B でペーストすると、B の記憶は空で
/// **移動のつもりがコピーになり**、A の一覧はカットの淡色のまま残った。ペーストボードはアプリで 1 つなので、記憶も 1 つにする。
/// 各ウインドウの状態はここを写して淡く描く(`FileBrowserState.cutPaths`)。
///
/// 記憶は、**カットしたときのペーストボードの中身がそのまま残っている間だけ**有効(`changeCount`)。ほかのアプリやこのアプリの
/// ⌘C でペーストボードが替わったら、`validate` で記憶ごと下ろす(以前は淡色だけが残った)。移動かコピーかの判定そのものは、
/// 今までどおりペーストの時点の中身との一致で決める(`FileBrowserOperations.paste`)。
@MainActor
final class FileCutClipboard: ObservableObject {
    static let shared = FileCutClipboard()

    /// カットした項目のパス(`FileBrowserOperations.paths(of:)` の規則)。
    @Published private(set) var paths: Set<String> = []
    /// カットを書いた直後のペーストボードの `changeCount`。
    private var changeCount: Int?

    init() {}

    /// ペーストボードの中身を `objects` に替え、カットの記憶を合わせる(⌘X なら `paths`。⌘C・文字のコピーなら記憶を下ろす)。
    func write(_ objects: [any NSPasteboardWriting], to pasteboard: NSPasteboard, cutting paths: Set<String> = []) {
        pasteboard.replaceContents(with: objects)
        changeCount = paths.isEmpty ? nil : pasteboard.changeCount
        if self.paths != paths { self.paths = paths }
    }

    func clear() {
        changeCount = nil
        if !paths.isEmpty { paths = [] }
    }

    /// ペーストボードがカットの後で書き換えられていたら、記憶を下ろす(アクティブ化・ペーストの前に呼ぶ)。
    func validate(against pasteboard: NSPasteboard) {
        guard let changeCount, pasteboard.changeCount != changeCount else { return }
        clear()
    }

    /// アプリ自身が動かした・消した項目があれば、記憶ごと下ろす(`FileSystemChange`)。
    ///
    /// **一部だけでも外れたら全体を下ろす**(2026-10-04 の監査 FBA-4)。以前は外れた項目だけを記憶から除き、残りを淡色(カット済み)の
    /// ままにしていた。ところがペーストボードには外れた項目の古いパスも残っているので、⌘V の「移動か」の判定(ペーストボードの中身と
    /// 記憶の一致。`FileBrowserOperations.paste`)は外れてコピーになり、そのうえ古いパスが無いことで事前の検査が全体を断った ――
    /// 淡色は「移動する」と言うのに、残りも運ばれず「見つかりません」になった。下ろせば淡色も消え、⌘V は「ペーストボードの中身の
    /// コピー」として古いパスで断る(Finder と同じ)。ペーストボードを書き直す案は、アプリが勝手に利用者のペーストボードを変えるので採らない。
    ///
    /// 記憶のパスは `standardizedFileURL` の書き方(カットした時点で実在するので、頭の `/private` が外れて `/var/…`)、知らせのパスは
    /// 一覧が返す実体の書き方(`/private/var/…`)なので、場所の鍵(`PlaceKey`)で比べる(サンドボックス無しの CI で、一時フォルダの
    /// 中のリネームが記憶を下ろさなかった。2026-10-04。2026-12-13 までは `/private` を付けた綴りの一覧を自前で作っていた)。
    func forget(displacedBy change: FileSystemChange) {
        guard !paths.isEmpty else { return }
        // `displaces` は呼ぶたびに組を全部なめるので、移った元・消えた項目の集合を 1 度だけ作って祖先を引く(結果は同じ。2026-10-05 の
        // 効率の監査 A3)。
        let displaced = change.displacedPathSet
        guard paths.contains(where: { FileSystemChange.mayAffect($0, displaced: displaced) }) else { return }
        clear()
    }}

extension NSPasteboard {
    /// 中身を `objects` に替える。一般のペーストボードは `FileCutClipboard.write` から(カットの記憶を一緒に直す)。
    /// - Returns: 書けたか。
    @discardableResult
    func replaceContents(with objects: [any NSPasteboardWriting]) -> Bool {
        clearContents()
        return writeObjects(objects)
    }
}
