import AppKit
import Quartz

/// ファイルブラウザの右の一覧(リスト表示の表・アイコン表示の格子)の、キーと編集メニューとクイックルックの共通部分(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B12)。2 つのビューが同じ `keyDown` の頭・`validateMenuItem`・
/// クイックルックのパネルの受け渡しを写していたのを、ここ 1 つにした。ビューは `@objc`・`override` の入口だけを持ち、ここへ渡す。
@MainActor
final class FileBrowserPaneKeys {
    /// 選択の持ち主(コピー・カット・ペーストとクイックルックの相手)。
    weak var editResponder: (any FileBrowserEditResponding)?

    /// スペースキーのクイックルック(FileBrowserQuickLook の型コメント)。選択の持ち主は `editResponder` と同じもの。
    private let quickLook = FileBrowserQuickLook()

    init(keyTarget: NSView) {
        quickLook.keyTarget = keyTarget
    }

    var currentQuickLook: FileBrowserQuickLook {
        quickLook.actions = editResponder as? FileBrowserActions
        return quickLook
    }

    func endQuickLookControl(_ panel: QLPreviewPanel) {
        quickLook.endControl(panel)
    }

    /// 両方の一覧が同じに読むキー。受けたら true。
    /// - スペースでクイックルック(頭文字での選択より先に受ける)。
    /// - Return / Enter、⌘↓(Finder の「開く」)。
    /// - Tab / ⇧Tab(左のツリーへ焦点を移す。`isFileBrowserPaneSwitchKey`)。
    /// - 編集のキー(`FileBrowserEditCommand.forKey`)。
    func handleKey(_ event: NSEvent, open: () -> Void, switchPane: () -> Void) -> Bool {
        // スペースキー(修飾キー無し)か、⌘Y か。
        //
        // ⌘Y はメニューバーの「クイックルック」のキー(2026-10-01)で、ふつうはメニューが先に受ける。メニューの項目が受けなかった
        // とき(パネルがキーウインドウでメニューバーがこのウインドウの選択を読めないなど)は、キーがパネルから一覧へ回ってくる
        // (`previewPanel(_:handle:)`)ので、ここでも開け閉めする(Finder と同じく ⌘Y で閉じる)。
        let isToggleKey: Bool
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 49 && flags.isEmpty {
            isToggleKey = true
        } else {
            isToggleKey = flags == .command && event.charactersIgnoringModifiers?.lowercased() == "y"
        }
        if isToggleKey {
            currentQuickLook.toggle()
            return true
        }
        if event.isOpenSelectionKey {
            open()
            return true
        }
        if isFileBrowserPaneSwitchKey(event) {
            switchPane()
            return true
        }
        if let command = FileBrowserEditCommand.forKey(event), let editResponder {
            if editResponder.canPerform(command) { editResponder.perform(command) }
            return true
        }
        return false
    }

    func performEdit(_ command: FileBrowserEditCommand) {
        editResponder?.perform(command)
    }

    /// 編集メニューの可否。`hasItems` は「すべてを選択」(項目があるか)。
    func validate(_ action: Selector?, hasItems: Bool) -> Bool {
        switch action {
        case #selector(NSText.copy(_:)): editResponder?.canPerform(.copy) ?? false
        case #selector(NSText.cut(_:)): editResponder?.canPerform(.cut) ?? false
        case #selector(NSText.paste(_:)): editResponder?.canPerform(.paste) ?? false
        case #selector(NSResponder.selectAll(_:)): hasItems
        default: true
        }
    }
}
