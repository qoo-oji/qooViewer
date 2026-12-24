import AppKit
import UniformTypeIdentifiers

/// ファイル・フォルダを選ばせるパネルの組み立て。開くパネル 17 か所・保存パネル 4 か所が、選べるもの・複数選択・ボタンの文言・
/// 説明・始める場所をそれぞれ写していたものをまとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の E2)。
/// 出し方(`WindowSheet.beginChoosing` / `chooseURLs`)と選んだ後の扱いは呼ぶ側のまま。
enum ChoosingPanel {
    /// 選ばせるもの。
    enum Target {
        /// フォルダ。
        case folders
        /// `types` のファイル(空ならどのファイルでも)。
        case files([UTType])
        /// フォルダとファイル(本を開く・コレクションへ足す)。
        case filesAndFolders
    }

    /// 開くパネル。
    /// - Parameters:
    ///   - allowsMultiple: 複数選べるか。
    ///   - canCreateFolders: 「新規フォルダ」ボタンを出すか。nil なら AppKit の既定のまま。
    static func open(
        _ target: Target,
        allowsMultiple: Bool = false,
        canCreateFolders: Bool? = nil,
        prompt: String? = nil,
        message: String? = nil,
        startingAt directory: URL? = nil
    ) -> NSOpenPanel {
        let panel = NSOpenPanel()
        switch target {
        case .folders:
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        case .files(let types):
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            if !types.isEmpty { panel.allowedContentTypes = types }
        case .filesAndFolders:
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
        }
        panel.allowsMultipleSelection = allowsMultiple
        if let canCreateFolders { panel.canCreateDirectories = canCreateFolders }
        configure(panel, prompt: prompt, message: message, startingAt: directory)
        return panel
    }

    /// 保存パネル。
    static func save(
        _ types: [UTType],
        name: String,
        message: String? = nil,
        startingAt directory: URL? = nil
    ) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = name
        configure(panel, prompt: nil, message: message, startingAt: directory)
        return panel
    }

    private static func configure(_ panel: NSSavePanel, prompt: String?, message: String?, startingAt directory: URL?) {
        if let prompt { panel.prompt = prompt }
        if let message { panel.message = message }
        if let directory { panel.directoryURL = directory }
    }
}
